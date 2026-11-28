<p align="center">
  <img src="docs/icono.png" width="160" alt="Icono de Elecciones 29N">
</p>

<h1 align="center">Elecciones 29N · Resultados en directo</h1>

<p align="center">
  App para iOS que sigue en tiempo real el escrutinio de las elecciones generales del <b>29 de noviembre de 2026</b>
  con los datos oficiales del Ministerio del Interior.<br>
  Actividad en directo, Dynamic Island, notificaciones y diseño Liquid Glass de iOS 26.
</p>

<p align="center">
  <a href="https://github.com/iOSNJBrepo/Generales29N/releases/latest"><b>⬇️ Descargar la última IPA</b></a>
</p>

> Datos provisionales sin validez jurídica. Esta app no es oficial ni está vinculada al Ministerio del Interior.

---

## Capturas

<p align="center">
  <img src="docs/resultados.png" width="19%" alt="Resultados">
  <img src="docs/territorios.png" width="19%" alt="Territorios">
  <img src="docs/pactos.png" width="19%" alt="Pactos">
  <img src="docs/directo.png" width="19%" alt="Directo">
  <img src="docs/ajustes.png" width="19%" alt="Ajustes">
</p>
<p align="center"><sub>Resultados · Territorios · Pactos · Directo · Ajustes (víspera electoral, con el reparto de 2023 como referencia)</sub></p>

## Funciones

| Pestaña | Qué hay |
|---|---|
| **Resultados** | Hemiciclo del Congreso, escaños, votos y porcentaje de cada formación, participación por avances (14:00 y 18:00), % escrutado, abstención, voto en blanco y nulo frente a 2023, comparación con 2023, candidatos del Senado más votados y una **tarjeta para compartir** el resultado como imagen. Antes de que empiece el recuento ya salen todas las formaciones que se presentan. |
| **Territorios** | España, comunidades, provincias (circunscripciones), voto exterior (CERA) y municipios, con el árbol territorial oficial. Incluye el **mapa de España** con el ganador de cada provincia (y el de 2023), **mapa del Senado** (senadores por provincia, con las islas agrupadas), **qué falta por escrutar** (mesas y escaños aún en juego), **escaños que están cambiando** (registro con hora), **proyección de escaños** al 100 % (estimación propia con d'Hondt) y la **batalla por el último escaño** de cada provincia: quién lo tiene, quién lo persigue y cuántos votos le faltan. |
| **Pactos** | Simulador de mayorías (¿llegan a 176?) y **bloques** (izquierda, derecha, nacionalistas y otros) con clasificación editable. |
| **Directo** | Señal en directo de la rueda de prensa oficial (con imagen en imagen) y vídeos publicados. |
| **Ajustes** | Partidos favoritos, frecuencia de refresco y notificaciones, Actividad en directo, alertas de último escaño y explorador de la web oficial. |

### Actividad en directo y notificaciones

- **Pantalla de bloqueo y Dynamic Island:** % escrutado, participación y los escaños de las primeras formaciones (tus favoritas primero).
- **Notificaciones:** cada avance de participación, resumen periódico, hitos del escrutinio (primeros datos, cada X %, 100 %), cambios de escaños de tus partidos favoritos y cambios en la batalla por el último escaño.

## Fuente de datos

La app lee directamente el servicio de difusión de la web oficial de resultados
(`resultados.29neleccionesgenerales.com`): configuración de la noche, nomenclátor territorial, catálogo de partidos
y datos de cada ámbito para el Congreso y el Senado. El mapa de provincias se dibuja con la geometría de [click_that_hood](https://github.com/codeforgermany/click_that_hood) (licencia MIT), simplificada. Para pruebas sin red existe el modo **Simulación**, que va del 0 al
100 % en unos minutos.

La web oficial solo responde desde España, así que la app debe usarse con una conexión española.

## Instalación

1. Descarga `EleccionesLive-sin-firmar.ipa` desde [Releases](https://github.com/iOSNJBrepo/Generales29N/releases/latest).
2. Instálala con **Sideloadly**, **AltStore**, **SideStore** o similar, usando tu Apple ID.
3. Abre la app, permite las notificaciones y elige tus partidos favoritos en **Ajustes**.

Requiere iOS 17 o superior. El aspecto Liquid Glass se activa en iOS 26.

## Compilación

No hace falta un Mac: cada push a `main` compila la app en GitHub Actions (`macos-26`, Xcode 26) con
[XcodeGen](https://github.com/yonaskolb/XcodeGen) y publica la IPA sin firmar en **Releases** (`build-N`).

Para una IPA firmada, añade estos secretos al repositorio:
`BUILD_CERTIFICATE_BASE64`, `P12_PASSWORD`, `APP_PROFILE_BASE64`, `WIDGET_PROFILE_BASE64` y `APP_BUNDLE_ID`
(perfiles para `APP_BUNDLE_ID` y `APP_BUNDLE_ID.widget`).

Compilación local en un Mac:

```bash
brew install xcodegen
xcodegen generate
open EleccionesLive.xcodeproj
```

### Push con la app cerrada (opcional)

Con una cuenta de Apple Developer de pago, el workflow **Noche electoral** consulta los datos cada minuto durante unas
horas y envía la Actividad en directo y las notificaciones por APNs.
Secretos: `APNS_KEY_P8`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_ENV` (`sandbox` o `production`), `APP_BUNDLE_ID`,
`LA_PUSH_TOKEN` y `DEVICE_TOKEN` (cópialos desde **Ajustes › Modo push** en la app).
Con un Apple ID gratuito no hay tokens push; en ese caso la app se actualiza en primer plano y con refrescos en segundo plano.

## Estructura

```
project.yml                 Proyecto XcodeGen (app + extensión de widget)
App/                        SwiftUI: pestañas, proveedor oficial, notificaciones, Actividad en directo, refresco en segundo plano
Shared/                     Modelos y ActivityAttributes compartidos con la extensión
Widget/                     Actividad en directo y Dynamic Island
scripts/noche_electoral.py  Bucle APNs del workflow opcional
.github/workflows/          build.yml · noche-electoral.yml
```

---

<sub>Fuente de los datos: Ministerio del Interior. Resultados provisionales.</sub>
