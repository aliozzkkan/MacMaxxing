<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="112" alt="Icono de la app MacMaxxing" />

# MacMaxxing

**Tu Mac. En su mejor versión.**

Un centro de control nativo que vive en el notch. Widgets, estantes, historial del portapapeles,<br />
uso de IA, energía y estado del sistema — a un vistazo, en la parte superior de tu pantalla.

[![Versión](https://img.shields.io/badge/versi%C3%B3n-2.0.3-2ea44f?style=flat-square&labelColor=0d1117)](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)
[![macOS](https://img.shields.io/badge/macOS-14%2B-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#compatibilidad)
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#compatibilidad)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=0d1117)](../../Package.swift)
[![Licencia: GPLv3](https://img.shields.io/badge/licencia-GPLv3-1f2937?style=flat-square&labelColor=0d1117)](../../LICENSE)

**[Descargar para Mac](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)** &nbsp;·&nbsp; **[Sitio web](https://macmaxxing.appnor.io/)** &nbsp;·&nbsp; **[Documentación](#documentación)**

[English](../../README.md) · [Türkçe](README.tr.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · **Español**

<br />

<img src="images/2.0/01-island-home.png" width="860" alt="La isla del notch de MacMaxxing 2.0 con aspecto Liquid Glass y los widgets Energía, Mantener activo y System Health" />

<sub>La imagen superior es MacMaxxing 2.0 capturado en un Mac real con un perfil nuevo; los valores son mediciones en vivo. Las imágenes de funciones de abajo muestran la interfaz 1.1.x como renders nativos de SwiftUI con datos de ejemplo inventados. La interfaz está en inglés.</sub>

</div>

<br />

En un MacBook con notch, MacMaxxing convierte la zona que lo rodea en un espacio compacto para tus herramientas. En pantallas sin notch, aparece como una cápsula en la parte superior central. Elige tus widgets, ordénalos a tu manera y abre los detalles solo cuando los necesites. Creado con Swift, SwiftUI y AppKit.

## Instalación

**Homebrew**

```bash
brew install --cask aliozzkkan/tap/macmaxxing
```

**DMG** — descarga la [última versión](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3), ábrela y arrastra **MacMaxxing.app** a **Aplicaciones**. Las versiones están firmadas con Developer ID y notarizadas por Apple; la app se actualiza con Sparkle.

> **Versión estable y `main`:** la versión estable es la **2.0.3** (etiqueta [`v2.0.3`](https://github.com/aliozzkkan/MacMaxxing/tree/v2.0.3)). `main` es la rama de desarrollo: ya incluye cambios que aún no se han publicado y que no se han probado todos en hardware real. Para compilar la app publicada desde el código fuente, usa `v2.0.3`.

<details>
<summary>Actualizar una instalación existente de Homebrew</summary>

```bash
brew update
brew upgrade --cask --greedy aliozzkkan/tap/macmaxxing
```

</details>

## Por qué MacMaxxing

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/02-ai-usage-center.png" width="100%" alt="AI Usage Center" />
      <p><b>AI Usage Center</b><br />Cuota restante y horas de reinicio de proveedores como Codex, Claude, Windsurf y Cursor, con una línea de tiempo que muestra qué límite se reinicia primero.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/03-media-capsule.png" width="100%" alt="Cápsula multimedia, compacta y expandida" />
      <p><b>Cápsula multimedia</b><br />Controla Apple Music, Spotify y los medios de navegadores compatibles desde el notch — compacta o expandida con lo que suena a continuación.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/04-clipboard-history.png" width="100%" alt="Historial del portapapeles" />
      <p><b>Historial del portapapeles</b><br />Historial con búsqueda de textos, archivos e imágenes, con elementos fijados, exclusión de apps y opciones de conservación.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/05-secure-shelf.png" width="100%" alt="Secure Shelf" />
      <p><b>Secure Shelf</b><br />Una bóveda cifrada para archivos y notas en este Mac. Desbloquéala con Touch ID o tu contraseña de Mac.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/06-file-shelf.png" width="100%" alt="Estante de archivos" />
      <p><b>Estante de archivos</b><br />Suelta archivos, enlaces y textos en el tirador y ten tu siguiente paso siempre a mano.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/07-keep-awake.png" width="100%" alt="Keep Awake" />
      <p><b>Keep Awake</b><br />Mantén el Mac despierto durante un tiempo, hasta una hora concreta o indefinidamente — con modo de tapa cerrada y protección de batería baja.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/08-system-health.png" width="100%" alt="System Health" />
      <p><b>System Health</b><br />CPU, memoria, GPU, disco, red y estado térmico en una misma escala.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/09-power.png" width="100%" alt="Potencia actual" />
      <p><b>Flujo de energía</b><br />Entrada del adaptador, consumo del sistema, carga de la batería y consumo estimado por app, uno junto a otro.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/10-internet-health.png" width="100%" alt="Internet Health" />
      <p><b>Internet Health</b><br />Velocidad de descarga, ping y pérdida de paquetes, con prueba de velocidad bajo demanda.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/11-widget-library.png" width="100%" alt="Biblioteca de widgets" />
      <p><b>Biblioteca de widgets</b><br />Explora los widgets por categoría, previsualízalos en vivo y añade solo lo que necesitas.</p>
    </td>
  </tr>
</table>

**También incluye:** Quick Notes con vista previa Markdown, lectura de texto y códigos QR en el dispositivo, un teleprompter, el buscador de comandos (**Control + Option + Espacio**), audio por aplicación (macOS 14.4+), Calendario y Recordatorios, fragmentos de texto, vista previa y anotación de capturas, descarga de vídeo/MP3, cambio de salida de audio, inspección de servidores locales, estado de Time Machine, baterías de dispositivos y controles Sony WH-1000XM6. Algunos widgets necesitan permisos, configurar un proveedor o hardware compatible.

<sub>Las capturas son renders nativos de SwiftUI de la interfaz 1.1.x con datos de ejemplo inventados; la 2.0 usa por defecto el nuevo aspecto Liquid Glass. Los nombres de apps, cuotas y valores son ilustrativos, no mediciones.</sub>

## Novedades de la 2.0

<table>
  <tr>
    <td width="33%" valign="top"><img src="images/2.0/02-island-media.png" width="100%" alt="Pestaña Multimedia con el reproductor y el audio por app" /><p align="center"><b>Multimedia</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/03-island-widgets.png" width="100%" alt="Pestaña Widgets con Multimedia, System Health, Temporizador de enfoque, Historial del portapapeles, Energía y Mantener activo" /><p align="center"><b>Widgets</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/04-command-palette.png" width="100%" alt="Paleta de comandos (Control + Opción + Espacio)" /><p align="center"><b>Paleta de comandos</b></p></td>
  </tr>
</table>

<sub>Capturas reales de la 2.0 en un Mac con un perfil nuevo, sobre un fondo de prueba. La canción y las entradas del portapapeles son ejemplos inventados; los valores de energía y sistema son mediciones en vivo.</sub>

- **Aspecto Liquid Glass, activado por defecto.** El panel crece desde el notch con un movimiento elástico y usa el cristal de macOS. El notch se abre como una isla compacta con las pestañas Inicio, Multimedia, Estante y Widgets, y una pantalla de inicio personalizable.
- **Actividades en vivo en el notch.** Reproducción actual, carga, batería Bluetooth, próximas reuniones, límites de IA, descargas y temporizadores aparecen en una pequeña franja a ambos lados del notch; los cambios de volumen y brillo se muestran con un indicador que crece desde él.
- **Paquetes de widgets.** Cada widget es ahora un paquete propio que instalas desde la biblioteca, actualizas con tu aprobación, revierte o eliminas. Tu panel 1.x se conserva tal cual; los archivos `.mxwidget` se instalan arrastrándolos o con doble clic.
- **Widget Tráfico de apps.** Muestra qué app descarga y sube cuánto; con la extensión opcional Network Guard también puedes cortar el internet de una app o limitar su velocidad.
- **Paleta de comandos mejorada (2.0.2).** Selector de emojis, lanzador de apps, búsqueda tolerante a erratas que prioriza lo que más usas y lista de «Recientes».
- **Correcciones importantes.** Hide Notch funciona también con fondos de pantalla claros, «Conectar con Claude Code» ya no bloquea la app y el panel se cierra al hacer clic fuera. Las actualizaciones integradas vuelven a funcionar desde la 2.0.1; si usas la 2.0.0, instala la 2.0.2 a mano una vez (`brew upgrade --cask macmaxxing` o el botón Descargar).

Notas completas: [docs/releases/2.0.3.md](../../docs/releases/2.0.3.md) y [docs/releases/2.0.0.md](../../docs/releases/2.0.0.md) (en turco).

## Primeros pasos

1. Abre MacMaxxing y muestra el panel con el tirador de la parte superior de la pantalla.
2. Abre la **biblioteca de widgets** y añade las herramientas que quieras.
3. Haz clic derecho en un widget para cambiar su tamaño, apariencia y contenido (también en **Ajustes → Widgets**).
4. Haz clic en el título de un widget para abrir su vista de detalle.
5. Pulsa **Control + Option + Espacio** para los comandos: busca, elige con ↑/↓, ejecuta con Enter y cierra con Escape.

## Compatibilidad

| | |
| :--- | :--- |
| **Sistema** | macOS 14.0 o posterior |
| **Mac** | Apple Silicon (serie M). Intel no está verificado; el cask de Homebrew requiere arm64. |
| **Notch** | Opcional — las pantallas sin notch muestran una cápsula superior central |
| **Audio por aplicación** | macOS 14.4+, formatos de audio compatibles y permiso de audio del sistema |

Las funciones que dependen de un proveedor o dispositivo solo muestran lo que su fuente puede ofrecer. Las cuotas de IA varían según el plan, y los valores de energía por app son estimaciones, no lecturas exactas de macOS.

<details>
<summary><b>Permisos y privacidad</b></summary>
<br />

MacMaxxing solo lee datos locales para las funciones que usas; las funciones de red opcionales contactan con sus propios proveedores. «Local» no significa que todo lo almacenado esté cifrado.

| | |
| :--- | :--- |
| **Historial del portapapeles** | Lee textos, referencias de archivos e imágenes copiados. El historial se guarda en `~/Library/Application Support/MacMaxxing/history.json` y **no** está cifrado. Capacidad, fijados, exclusiones y conservación son configurables. |
| **Secure Shelf** | Cifra archivos, nombres y notas con AES-GCM; se desbloquea con Touch ID o la contraseña de inicio de sesión del Mac. Las copias exportadas no están cifradas. Sin sincronización en la nube ni clave de recuperación portátil. |
| **Capturas y OCR** | Usa acceso a carpetas; capturar una zona requiere el permiso de grabación de pantalla. El reconocimiento de texto y QR se ejecuta en tu Mac. |
| **Calendario y Recordatorios** | Requiere el permiso de macOS correspondiente para mostrar tus entradas. |
| **Cámara y micrófono** | Se usan para la vista previa/grabación de cámara y funciones relacionadas del teleprompter. |
| **Multimedia y Bluetooth** | Apple Events controla reproductores y navegadores compatibles. La integración con Sony requiere Bluetooth y unos auriculares compatibles. |
| **Audio por aplicación** | Requiere el permiso de grabación de audio del sistema. El audio se enruta durante la sesión y nunca se guarda en un archivo. |
| **AI Usage Center** | Puede reutilizar sesiones de herramientas locales y solo envía una credencial de sesión al endpoint de cuota de su propio proveedor. Los resultados de uso se guardan en caché; las claves de sesión, no. |
| **Internet, descargas y actualizaciones** | Las pruebas de velocidad descargan datos de servicios de medición. Los enlaces de vídeo van a su sitio de origen; se descargan copias verificadas de yt-dlp/FFmpeg cuando hace falta. Sparkle consulta el canal de actualizaciones configurado. |

Más detalles en [PRIVACY.md](../../PRIVACY.md) y en la [guía de Secure Shelf](../../docs/SECURE_SHELF.md).

</details>

<details>
<summary><b>Compilar desde el código fuente</b></summary>
<br />

**Requisitos:** macOS 14 o posterior y Xcode completo con la cadena de herramientas de Swift 6 (la CI usa Xcode 26.3 / Swift 6.2). Ajusta `DEVELOPER_DIR` si Xcode está en otra ubicación. La primera compilación descarga Sparkle.

```bash
git clone https://github.com/aliozzkkan/MacMaxxing.git
cd MacMaxxing
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
swift build                      # compilar todos los módulos
swift test                       # ejecutar la batería de pruebas
./scripts/build_debug_app.sh     # ensamblar y firmar dist/MacMaxxing.app (debug)
open dist/MacMaxxing.app
```

`scripts/build_debug_app.sh` compila un paquete de depuración, incorpora Sparkle y el adaptador MediaRemote, y lo firma con la identidad que elige `scripts/select_signing_identity.sh`. `scripts/relaunch_debug_app.sh` cierra con limpieza una copia de depuración en ejecución, recompila con ese script y vuelve a abrir la app.

**Lo que no puede hacer una compilación autofirmada o ad hoc.** Una compilación local no necesita un certificado Developer ID de pago, pero las funciones que dependen de perfiles de aprovisionamiento emitidos por Apple están limitadas:

- **Network Guard** (la extensión del sistema detrás del corte de internet y del límite de velocidad de Tráfico de apps) solo se incorpora si existen perfiles Developer ID válidos. Si no, la compilación lo avisa y Tráfico de apps funciona solo en modo de monitorización. Consulta [docs/NETWORK_GUARD.md](../../docs/NETWORK_GUARD.md).
- **Secure Shelf** guarda la clave de la bóveda en un grupo de acceso del llavero firmado. Sin una identidad de firma adecuada y un perfil de aprovisionamiento de Mac, la bóveda no está disponible (el script de depuración sigue generando una app funcional). Consulta [docs/SECURE_SHELF.md](../../docs/SECURE_SHELF.md).

**API privadas de macOS.** Algunas funciones multimedia y de pantalla de bloqueo usan frameworks privados: la información de reproducción llega por MediaRemote mediante el [mediaremote-adapter](../../Vendor/mediaremote-adapter/README.md) incluido, y el reproductor opcional de la pantalla de bloqueo usa SkyLight. No son API públicas (el reproductor de la pantalla de bloqueo está desactivado por defecto) y pueden dejar de funcionar con una actualización de macOS.

Más comprobaciones para empaquetado y versiones:

```bash
python3 -m unittest discover -s scripts/tests
python3 scripts/extract_localizations.py --check
python3 scripts/check_localization_coverage.py
python3 scripts/check_localizations.py --strict
./scripts/build_app.sh
./scripts/build_dmg.sh
./scripts/release_check.sh
```

`release_check.sh` ejecuta las pruebas y las comprobaciones de localización, compila la app y el DMG, y valida el empaquetado y las firmas. No notariza por sí solo; los permisos y el comportamiento en hardware real siguen requiriendo aceptación manual.

</details>

<details>
<summary><b>Por dentro</b></summary>
<br />

| Módulo | Función |
| :--- | :--- |
| **MacMaxxingApp** | Estructura de la app, ventanas, panel y servicios de plataforma |
| **MacMaxxingCore** | Ajustes, modelos, diseño, catálogo, localización y validación de paquetes |
| **MacMaxxingWidgetFoundation** | Superficies de tarjeta, tipografía y reglas de interacción compartidas |
| **MacMaxxingWidgets + módulos** | Widgets de energía, multimedia, historial, sistema, oficiales, comandos y datos adaptativos |
| **SonyHeadphonesKit** | Integración Bluetooth/protocolo para auriculares Sony compatibles |

Los paquetes `.mxwidget` opcionales declaran identidad, tamaños, fuentes y capacidades. La app valida el manifiesto y genera la presentación por sí misma — un manifiesto nunca ejecuta código Swift arbitrario ni código dinámico. Consulta el [Widget SDK](../../docs/WIDGET_SDK.md), las [reglas de producto](../../docs/PRODUCT_RULES.md) y el [estándar de diseño de widgets](../../docs/WIDGET_DESIGN_STANDARD.md).

```text
Sources/     Swift modules
Tests/       Core, widget, app and Sony tests
Resources/   App metadata, icons and permissions
scripts/     Build, package, signing and QA helpers
docs/        Product, SDK, localization and QA guides
```

</details>

<details>
<summary><b>Ayuda y solución de problemas</b></summary>
<br />

- **¿Un widget aparece vacío?** Revisa **Ajustes → Permisos**, la configuración del proveedor y la compatibilidad del hardware.
- **¿El atajo no funciona?** Puede que otra app use **Control + Option + Espacio**; abre los comandos desde el menú.
- **¿Vas a informar de un error?** Incluye las versiones de la app y de macOS, el modelo de Mac, la configuración de pantalla/notch, los pasos para reproducirlo y una captura sin contenido privado.

[Informar de un error](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=bug_report.md) · [Proponer una función](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=feature_request.md) · [Política de seguridad](../../SECURITY.md)

Nunca publiques contraseñas, tokens de sesión, historial privado del portapapeles ni archivos sensibles en una issue. Informa de los problemas de seguridad de forma privada, como se indica en [SECURITY.md](../../SECURITY.md).

</details>

## Contribuir

Abre una issue o pull request concreta que describa el problema desde el punto de vista del usuario. Las contribuciones a la app se aceptan bajo la licencia del proyecto, GPLv3; los paquetes de widgets de `Catalog/` ([Catalog/LICENSE](../../Catalog/LICENSE)) tienen licencia MIT. Mantén los cambios pequeños, añade pruebas de regresión para cambios de comportamiento y renderiza todos los tamaños de widget compatibles (incluidos 2×3 y 2×4) cuando cambies su aspecto. Ejecuta las pruebas y comprobaciones de localización pertinentes antes de abrir una PR.

Consulta [CONTRIBUTING.md](../../CONTRIBUTING.md), los [estándares de ingeniería](../../docs/ENGINEERING_STANDARDS.md), la [lista de QA](../../docs/QA_CHECKLIST.md) y la [plantilla de PR](../../.github/PULL_REQUEST_TEMPLATE.md).

## Documentación

[Notas de versión](../../docs/releases/2.0.3.md) · [Privacidad](../../PRIVACY.md) · [Secure Shelf](../../docs/SECURE_SHELF.md) · [Widget SDK](../../docs/WIDGET_SDK.md) · [Herramientas de productividad](../../docs/PRODUCTIVITY_TOOLS.md) · [Localización](../../docs/LOCALIZATION.md) · [Hoja de ruta](../../ROADMAP.md)

## Licencia

MacMaxxing se publica bajo la [Licencia Pública General de GNU v3.0](../../LICENSE) (GPL-3.0-only). Puedes usarlo, estudiarlo, compartirlo y modificarlo; si distribuyes versiones modificadas, también deben publicarse bajo GPLv3 con su código fuente. Los componentes de terceros conservan sus propias condiciones; Sparkle, MediaRemote Adapter, la integración con OpenUsage y las herramientas opcionales yt-dlp/FFmpeg figuran en [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md). Los paquetes de widgets del catálogo tienen licencia MIT para que los autores de widgets puedan elegir libremente. Los nombres de productos y logotipos de proveedores pertenecen a sus propietarios; no se implica ninguna afiliación.

<br />

<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="40" alt="" />

<sub>Para las pequeñas acciones que hacen mejor tu día en el Mac.<br /><a href="https://macmaxxing.appnor.io/">macmaxxing.appnor.io</a></sub>

</div>
