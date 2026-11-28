#!/usr/bin/env python3
"""Bucle de la noche electoral: consulta resultados y envía por APNs
actualizaciones de la Actividad en directo y notificaciones resumen.

Solo hace falta si la app se firmó con una cuenta de Apple Developer de pago
(los tokens push no existen en apps instaladas con un Apple ID gratuito).

Variables de entorno:
  GEN29N_API_KEY   clave de api.generales29n.com (sin ella usa una simulación)
  SIMULACRO        "true" para usar congreso-simulacro / senado-simulacro
  CHAMBER          congreso | senado
  SCOPE_PATH       es.json, prov/28.json, ccaa/13.json…
  SCOPE_NAME       texto que verá la notificación ("España")
  APNS_KEY_P8      contenido de la clave .p8
  APNS_KEY_ID, APNS_TEAM_ID, APP_BUNDLE_ID
  APNS_ENV         sandbox (IPA de desarrollo) | production (ad-hoc)
  LA_PUSH_TOKEN    token de la Actividad en directo (Ajustes de la app)
  DEVICE_TOKEN     token del dispositivo (para notificaciones)
  INTERVAL         segundos entre consultas (por defecto 60)
  NOTIFY_MIN       minutos entre notificaciones resumen (por defecto 10)
  DURATION_MIN     duración total del bucle (por defecto 340)
"""
import json
import math
import os
import sys
import time

import httpx
import jwt

API_ROOT = "https://api.generales29n.com/v1/"


def env(name, default=""):
    v = os.environ.get(name, "")
    return v.strip() if v.strip() else default


def norm(k):
    return k.lower().replace("_", "").replace("-", "").replace(" ", "")


def val(d, keys):
    if not isinstance(d, dict):
        return None
    idx = {norm(k): v for k, v in d.items() if v is not None}
    for k in keys:
        if norm(k) in idx:
            return idx[norm(k)]
    return None


def num(x):
    if isinstance(x, bool):
        return float(x)
    if isinstance(x, (int, float)):
        return float(x)
    if isinstance(x, str):
        t = x.replace("%", "").strip()
        if "," in t:
            t = t.replace(".", "").replace(",", ".")
        try:
            return float(t)
        except ValueError:
            return None
    if isinstance(x, dict):
        return num(val(x, ["pct", "percentage", "porcentaje", "value"]))
    return None


def parse(root):
    """Versión resumida del lector tolerante de la app."""
    lst = val(root, ["results", "resultados", "parties", "partidos", "candidaturas", "candidacies", "candidatos"]) or []
    if isinstance(lst, dict):
        lst = [dict(v, siglas=k) for k, v in lst.items() if isinstance(v, dict)]
    parties = []
    for e in lst:
        if not isinstance(e, dict):
            continue
        e = dict(e)
        for k in ("candidacy", "candidatura", "party", "partido"):
            inner = e.get(k)
            if isinstance(inner, dict):
                e.pop(k)
                for ik, iv in inner.items():
                    e.setdefault(ik, iv)
        name = val(e, ["name", "nombre", "denominacion"]) or val(e, ["acronym", "siglas"]) or "?"
        acr = val(e, ["acronym", "siglas", "short", "shortname", "abbr"]) or name
        seats = val(e, ["seats", "escanos", "electos", "diputados", "senadores", "elected"])
        seats = len(seats) if isinstance(seats, list) else int(round(num(seats) or 0))
        parties.append({
            "a": str(acr)[:12],
            "s": max(0, seats),
            "p": round(num(val(e, ["pct", "percentage", "porcentaje", "percent"])) or 0, 2),
            "v": int(num(val(e, ["votes", "votos"])) or 0),
            "c": val(e, ["color", "colour", "hex"]) or "#8C959F",
        })
    if parties and all(p["p"] == 0 for p in parties):
        tot = sum(p["v"] for p in parties) or 1
        for p in parties:
            p["p"] = round(p["v"] / tot * 100, 2)
    parties.sort(key=lambda p: (p["s"], p["v"], p["p"]), reverse=True)

    counted = val(root, ["counted", "escrutinio", "escrutado"])
    if isinstance(counted, dict):
        cpct = num(val(counted, ["pct", "percentage", "porcentaje", "counted_pct"]))
    else:
        cpct = num(counted)
    if cpct is None:
        cpct = num(val(root, ["counted_pct", "pct_escrutado"])) or 0
    turnout = val(root, ["turnout", "participacion"])
    tpct = num(val(turnout, ["pct", "percentage", "porcentaje"])) if isinstance(turnout, dict) else num(turnout)
    seats_total = num(val(root, ["seats_total", "total_seats", "escanos_totales"]))
    return {
        "counted": min(100.0, max(0.0, cpct)),
        "turnout": tpct,
        "parties": parties,
        "seats_total": int(seats_total) if seats_total else None,
    }


class Source:
    def __init__(self):
        self.key = env("GEN29N_API_KEY")
        self.chamber = env("CHAMBER", "congreso")
        self.election = f"{self.chamber}-{'simulacro' if env('SIMULACRO') == 'true' else '2026-11'}"
        self.scope_path = env("SCOPE_PATH", "es.json")
        self.http = httpx.Client(timeout=20, headers={"X-Api-Key": self.key})
        self.start = time.time()

    def fetch(self):
        if not self.key:
            return self.simulate()
        r = self.http.get(API_ROOT + f"{self.election}/manifest.json")
        if r.status_code == 429:
            time.sleep(int(r.headers.get("Retry-After", "30")))
            return None
        r.raise_for_status()
        m = r.json()
        if m.get("embargo"):
            return {"seq": str(m.get("seq")), "counted": 0, "turnout": None, "parties": [], "seats_total": None}
        base = (m.get("base") or f"{self.election}/")
        if not base.endswith("/"):
            base += "/"
        url = str(httpx.URL(API_ROOT).join(base).join(self.scope_path))
        r = self.http.get(url)
        if r.status_code == 404:
            url = str(httpx.URL(API_ROOT + f"{self.election}/manifest.json").join(base).join(self.scope_path))
            r = self.http.get(url)
        r.raise_for_status()
        data = parse(r.json())
        data["seq"] = str(m.get("seq"))
        if not data["counted"] and m.get("counted_pct") is not None and self.scope_path == "es.json":
            data["counted"] = float(m["counted_pct"])
        return data

    def simulate(self):
        progress = min(1.0, (time.time() - self.start) / (25 * 60))
        base = [("AZUL", "#1F6FD1", 32), ("ROJO", "#E0312E", 29), ("VERDE", "#2DA44E", 13),
                ("MORADO", "#8250DF", 11), ("NARANJA", "#F08A24", 5), ("AMARILLO", "#D4A72C", 4)]
        shares = [s + math.sin(i * 1.7) * 3 * (1 - progress) for i, (_, _, s) in enumerate(base)]
        seats = [0] * len(base)
        for _ in range(350):
            i = max(range(len(base)), key=lambda j: shares[j] / (seats[j] + 1))
            seats[i] += 1
        parties = [{"a": a, "s": seats[i] if progress > 0 else 0, "p": round(shares[i], 2), "v": 0, "c": c}
                   for i, (a, c, _) in enumerate(base)]
        parties.sort(key=lambda p: p["s"], reverse=True)
        return {"seq": str(int(progress * 10000)), "counted": progress * 100, "turnout": 69.2,
                "parties": parties, "seats_total": 350, "sim": True}


class APNs:
    def __init__(self):
        self.key = env("APNS_KEY_P8")
        self.key_id = env("APNS_KEY_ID")
        self.team = env("APNS_TEAM_ID")
        self.bundle = env("APP_BUNDLE_ID", "es.elecciones.live")
        host = "api.sandbox.push.apple.com" if env("APNS_ENV", "sandbox") == "sandbox" else "api.push.apple.com"
        self.base = f"https://{host}/3/device/"
        self.http = httpx.Client(http2=True, timeout=20)
        self._jwt = None
        self._jwt_at = 0
        self.enabled = bool(self.key and self.key_id and self.team)

    def token(self):
        if not self._jwt or time.time() - self._jwt_at > 40 * 60:
            self._jwt = jwt.encode({"iss": self.team, "iat": int(time.time())}, self.key,
                                   algorithm="ES256", headers={"kid": self.key_id})
            self._jwt_at = time.time()
        return self._jwt

    def send(self, device, payload, push_type, topic, priority=10):
        r = self.http.post(self.base + device, content=json.dumps(payload, separators=(",", ":")),
                           headers={"authorization": f"bearer {self.token()}", "apns-push-type": push_type,
                                    "apns-topic": topic, "apns-priority": str(priority),
                                    "apns-expiration": "0"})
        if r.status_code != 200:
            print(f"APNs {push_type} → {r.status_code} {r.text}", flush=True)
        return r.status_code


def pct(v, d=2):
    return f"{v:.{d}f}".replace(".", ",") + " %"


def summary(data):
    top = data["parties"][:6]
    seats = any(p["s"] for p in top)
    parts = [f"Escrutado {pct(data['counted'])}"]
    parts += [f"{p['a']} {p['s']}" if seats else f"{p['a']} {pct(p['p'], 1)}" for p in top]
    return " · ".join(parts)


def main():
    src = Source()
    apns = APNs()
    la_token = env("LA_PUSH_TOKEN")
    device = env("DEVICE_TOKEN")
    interval = int(env("INTERVAL", "60"))
    notify_every = int(env("NOTIFY_MIN", "10")) * 60
    deadline = time.time() + int(env("DURATION_MIN", "340")) * 60
    title = f"{src.chamber.capitalize()} · {env('SCOPE_NAME', 'España')}"

    if not apns.enabled:
        print("Sin credenciales APNs: solo se mostrarán los datos en el log.", flush=True)

    last_seq, last_notify, last_counted = None, 0.0, -1.0
    while time.time() < deadline:
        try:
            data = src.fetch()
        except Exception as e:  # noqa: BLE001
            print(f"Error consultando datos: {e}", flush=True)
            data = None
        if data and data["seq"] != last_seq:
            last_seq = data["seq"]
            line = summary(data)
            print(time.strftime("%H:%M:%S"), line, flush=True)
            seats_total = data["seats_total"] or (350 if src.chamber == "congreso" else 208)
            state = {
                "counted": round(data["counted"], 2),
                "updated": time.time(),
                "seats": seats_total,
                "parties": [{k: p[k] for k in ("a", "s", "p", "c")} for p in data["parties"][:6]],
                "sim": bool(data.get("sim")),
            }
            if data["turnout"] is not None:
                state["turnout"] = round(data["turnout"], 2)

            if apns.enabled and la_token:
                payload = {"aps": {"timestamp": int(time.time()), "event": "update", "content-state": state,
                                   "stale-date": int(time.time()) + 20 * 60}}
                code = apns.send(la_token, payload, "liveactivity", apns.bundle + ".push-type.liveactivity")
                if code == 410:
                    print("La Actividad en directo ya no existe; se dejan de enviar actualizaciones.", flush=True)
                    la_token = ""

            first = last_counted <= 0 and data["parties"]
            final = data["counted"] >= 100 and last_counted < 100
            if apns.enabled and device and data["parties"] and (first or final or time.time() - last_notify >= notify_every):
                apns.send(device, {"aps": {"alert": {"title": title, "body": line}, "sound": "default",
                                           "thread-id": f"resultados-{src.chamber}"}}, "alert", apns.bundle)
                last_notify = time.time()
            last_counted = data["counted"]
            if final and env("STOP_AT_100", "true") == "true":
                print("Escrutinio al 100 %. Fin.", flush=True)
                break
        time.sleep(interval)


if __name__ == "__main__":
    sys.exit(main())
