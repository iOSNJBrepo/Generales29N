#!/usr/bin/env bash
# Enumeración pasiva: certificados (CT), DNS, robots y sitemaps
set -u
OUT=recon/subs; mkdir -p $OUT
for D in 29neleccionesgenerales.es 29neleccionesgenerales.com; do
  for i in 1 2 3; do
    curl -sS -m 90 "https://crt.sh/?q=%25.$D&output=json" -o $OUT/crt_$D.json && python3 -c "import json;json.load(open('$OUT/crt_$D.json'))" && break
    sleep 10
  done
  python3 - "$D" <<'PY' >> $OUT/hosts.txt || true
import json,sys
d=sys.argv[1]
try: rows=json.load(open(f"recon/subs/crt_{d}.json"))
except Exception: rows=[]
names=set()
for r in rows:
  for n in (r.get("name_value","")+"\n"+r.get("common_name","")).split("\n"):
    n=n.strip().lower().lstrip("*.")
    if n.endswith(d): names.add(n)
print("\n".join(sorted(names)))
PY
  # certspotter como segunda fuente
  curl -sS -m 60 "https://api.certspotter.com/v1/issuances?domain=$D&include_subdomains=true&expand=dns_names" -o $OUT/certspotter_$D.json || true
  python3 -c "
import json
try:
  for r in json.load(open('$OUT/certspotter_$D.json')):
    for n in r.get('dns_names',[]): print(n.lstrip('*.').lower())
except Exception: pass" >> $OUT/hosts.txt
  for s in www resultados api apis datos data descargas download downloads ficheros files static assets cdn media medios prensa press app apps movil m simulacro simulacros test pre preprod staging dev demo admin backoffice cms candidaturas mesas participacion escrutinio resultados-api resultadosapi json feed feeds stream streaming video directo live en ca eu gl va mail; do
    echo "$s.$D"
  done >> $OUT/hosts.txt
done
sort -u $OUT/hosts.txt -o $OUT/hosts.txt
echo "host|dns|http_status|server|title" > $OUT/probe.txt
while read -r H; do
  A=$(dig +short "$H" | tr '\n' ' ')
  [ -z "$A" ] && continue
  R=$(curl -sS -m 15 -o /tmp/b -w "%{http_code}|%header{server}" "https://$H/" 2>/dev/null || echo "ERR|")
  T=$(grep -o -i '<title>[^<]*' /tmp/b 2>/dev/null | head -1 | sed 's/<title>//I')
  echo "$H|$A|$R|$T" >> $OUT/probe.txt
  for f in robots.txt sitemap.xml sitemap_index.xml; do
    c=$(curl -sS -m 15 -o "$OUT/${H}_$f" -w "%{http_code}" "https://$H/$f" 2>/dev/null || echo 000)
    [ "$c" = "200" ] || rm -f "$OUT/${H}_$f"
  done
done < $OUT/hosts.txt
# Sitemaps anidados
for sm in $OUT/*sitemap*.xml; do
  [ -f "$sm" ] || continue
  grep -o '<loc>[^<]*</loc>' "$sm" | sed 's/<\/*loc>//g' | grep -i 'sitemap.*\.xml' | while read -r u; do
    n=$(echo "$u" | sed 's#https\?://##; s#[^a-zA-Z0-9._-]#_#g')
    curl -sS -m 20 -o "$OUT/nested_$n" "$u" || true
  done
done
cat $OUT/*sitemap* $OUT/nested_* 2>/dev/null | grep -o '<loc>[^<]*</loc>' | sed 's/<\/*loc>//g' | sort -u > $OUT/urls.txt
wc -l $OUT/hosts.txt $OUT/urls.txt
