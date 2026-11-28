# Elecciones 29N · resultados en directo (iOS)

App SwiftUI para seguir el escrutinio provisional de las elecciones generales del 29 de noviembre de 2026:
Congreso y Senado, España / comunidades / circunscripciones / voto exterior (CERA) / municipios,
hemiciclo, escaños, votos, participación y avances, comparación con 2023, **Actividad en directo**
(pantalla de bloqueo + Dynamic Island) y **notificaciones periódicas**.

> Datos provisionales sin validez jurídica. App no oficial.

## Fuentes de datos (Ajustes › Fuente de datos)

| Fuente | Qué es |
|---|---|
| **Interior · API Generales29N** | Escrutinio provisional del Ministerio del Interior normalizado por `api.generales29n.com` (beta gratuita, clave personal en la cabecera `X-Api-Key`). Activa «Usar datos de simulacro» para probar hoy con datos de prueba. |
| **URL propia (experimental)** | Cualquier JSON de resultados con marcadores `{camara}`, `{ambito}`, `{codigo}`, `{tipo}`. El lector acepta nombres de campo en inglés o español. |
| **Simulación** | Datos inventados que van del 0 al 100 % en 25 min, para probar la Actividad en directo y las notificaciones sin red. |

El repositorio oficial de Interior para medios exige acreditación, y la web pública
`resultados.29neleccionesgenerales.es` no documenta su API; por eso la fuente principal es la API de Generales29N.

## Compilar en GitHub Actions

Cada push a `main` (o «Run workflow» en *Compilar iOS*) genera el proyecto con XcodeGen y compila en `macos-15`.
El artefacto **EleccionesLive-ipa** contiene:

- `EleccionesLive-sin-firmar.ipa` si no hay secretos de firma → instálalo con **Sideloadly**, **AltStore** o similar con tu Apple ID.
- `EleccionesLive-firmado.ipa` si defines estos secretos:
  `BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD`, `APP_PROFILE_BASE64`, `WIDGET_PROFILE_BASE64`, `APP_BUNDLE_ID`
  (perfiles para `APP_BUNDLE_ID` y `APP_BUNDLE_ID.widget`; development o ad-hoc).

## Cómo se actualiza

- **App abierta:** cada 10–300 s (configurable).
- **Segundo plano:** la app pide a iOS refrescos cada *N* minutos (`BGAppRefreshTask`) y, cuando hay datos nuevos,
  actualiza la Actividad en directo y envía la notificación resumen. iOS decide cuándo ejecutarlos: pueden retrasarse,
  sobre todo con poca batería o si la app se usa poco. Con la app abierta en primer plano todo es inmediato.
- **Notificaciones:** resumen como mucho cada *N* minutos, más avisos de hito (primeros datos, cada X % escrutado,
  cambio de escaños, 100 %).
- **Push (opcional, cuenta de Apple Developer de pago):** el workflow *Noche electoral* corre hasta ~6 h en GitHub
  Actions, consulta la API cada minuto y envía por APNs la Actividad en directo y las notificaciones, con la app cerrada.
  Secretos: `APNS_KEY_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_ENV` (`sandbox`/`production`), `APP_BUNDLE_ID`,
  `GEN29N_API_KEY`, `LA_PUSH_TOKEN` y `DEVICE_TOKEN` (cópialos desde Ajustes › Modo push en la app).
  Con un Apple ID gratuito no existen tokens push: usa el modo normal.

## Estructura

```
project.yml              XcodeGen (app + extensión de widget)
App/                     SwiftUI, proveedores de datos, notificaciones, Live Activity, refresco en segundo plano
Shared/                  Modelos y ActivityAttributes (compartidos con la extensión)
Widget/                  Actividad en directo y Dynamic Island
scripts/noche_electoral.py   Bucle APNs para el workflow opcional
.github/workflows/       build.yml · noche-electoral.yml
```

Atribución exigida por la API: «Fuente: Ministerio del Interior · Datos: Generales29N.com (Color Vivo)».
