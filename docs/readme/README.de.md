<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="112" alt="MacMaxxing App-Symbol" />

# MacMaxxing

**Dein Mac. In Bestform.**

Eine native Steuerzentrale direkt in der Notch. Widgets, Ablagen, Zwischenablageverlauf,<br />
KI-Nutzung, Energie und Systemzustand — nur einen Blick entfernt am oberen Bildschirmrand.

[![Version](https://img.shields.io/badge/version-2.0.3-2ea44f?style=flat-square&labelColor=0d1117)](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)
[![macOS](https://img.shields.io/badge/macOS-14%2B-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#kompatibilität)
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#kompatibilität)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=0d1117)](../../Package.swift)
[![Lizenz: GPLv3](https://img.shields.io/badge/Lizenz-GPLv3-1f2937?style=flat-square&labelColor=0d1117)](../../LICENSE)

**[Für Mac laden](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)** &nbsp;·&nbsp; **[Website](https://macmaxxing.appnor.io/)** &nbsp;·&nbsp; **[Dokumentation](#dokumentation)**

[English](../../README.md) · [Türkçe](README.tr.md) · **Deutsch** · [Français](README.fr.md) · [Español](README.es.md)

<br />

<img src="images/2.0/01-island-home.png" width="860" alt="Die Notch-Insel von MacMaxxing 2.0 im Liquid-Glass-Look mit den Widgets Energie, Wach bleiben und System Health" />

<sub>Das obere Bild zeigt MacMaxxing 2.0, aufgenommen auf einem echten Mac mit frischem Profil; die Werte sind live gemessen. Die Funktionsbilder darunter zeigen die Oberfläche von 1.1.x als native SwiftUI-Renderings mit erfundenen Beispieldaten. Die Oberfläche ist auf Englisch.</sub>

</div>

<br />

Auf einem MacBook mit Notch macht MacMaxxing den Bereich um die Notch zu einem kompakten Zuhause für deine Werkzeuge. Auf Displays ohne Notch erscheint es als Kapsel oben in der Mitte. Wähle deine Widgets, ordne sie nach deinem Workflow und öffne Details nur, wenn du sie brauchst. Entwickelt mit Swift, SwiftUI und AppKit.

## Installation

**Homebrew**

```bash
brew install --cask aliozzkkan/tap/macmaxxing
```

**DMG** — lade das [aktuelle Release](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3), öffne es und ziehe **MacMaxxing.app** in **Programme**. Releases sind mit Developer ID signiert und von Apple notarisiert; die App aktualisiert sich über Sparkle.

> **Stabile Version und `main`:** Die stabile Version ist **2.0.3** (Tag [`v2.0.3`](https://github.com/aliozzkkan/MacMaxxing/tree/v2.0.3)). `main` ist der Entwicklungszweig: Er enthält bereits Änderungen, die noch nicht veröffentlicht und nicht alle auf echter Hardware getestet sind. Um die veröffentlichte App aus dem Quellcode zu bauen, checke `v2.0.3` aus.

<details>
<summary>Bestehende Homebrew-Installation aktualisieren</summary>

```bash
brew update
brew upgrade --cask --greedy aliozzkkan/tap/macmaxxing
```

</details>

## Warum MacMaxxing

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/02-ai-usage-center.png" width="100%" alt="AI Usage Center" />
      <p><b>AI Usage Center</b><br />Verbleibendes Kontingent und Rücksetzzeiten von Anbietern wie Codex, Claude, Windsurf und Cursor — mit Zeitleiste, welches Limit zuerst zurückgesetzt wird.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/03-media-capsule.png" width="100%" alt="Medienkapsel, kompakt und erweitert" />
      <p><b>Medienkapsel</b><br />Steuere Apple Music, Spotify und unterstützte Browsermedien aus der Notch — kompakt oder erweitert mit den nächsten Titeln.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/04-clipboard-history.png" width="100%" alt="Zwischenablageverlauf" />
      <p><b>Zwischenablageverlauf</b><br />Durchsuchbarer Verlauf für Texte, Dateien und Bilder mit Anheften, App-Ausnahmen und Aufbewahrungsregeln.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/05-secure-shelf.png" width="100%" alt="Secure Shelf" />
      <p><b>Secure Shelf</b><br />Ein verschlüsselter Tresor für Dateien und Notizen auf diesem Mac. Entsperren per Touch ID oder Mac-Passwort.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/06-file-shelf.png" width="100%" alt="Dateiablage" />
      <p><b>Dateiablage</b><br />Lege Dateien, Links und Texte auf dem Griff ab und halte deinen nächsten Schritt griffbereit.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/07-keep-awake.png" width="100%" alt="Keep Awake" />
      <p><b>Keep Awake</b><br />Wach bleiben für eine Dauer, bis zu einer Uhrzeit oder unbegrenzt — mit Modus für geschlossenen Deckel und Schutz bei niedrigem Akkustand.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/08-system-health.png" width="100%" alt="System Health" />
      <p><b>System Health</b><br />CPU, Arbeitsspeicher, GPU, Speicherplatz, Netzwerk und thermischer Zustand auf einer gemeinsamen Skala.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/09-power.png" width="100%" alt="Aktuelle Leistung" />
      <p><b>Energiefluss</b><br />Netzteil-Eingang, Systemverbrauch, Akkuladung und geschätzter Energieanteil pro App nebeneinander.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="images/1.1.7/10-internet-health.png" width="100%" alt="Internet Health" />
      <p><b>Internet Health</b><br />Downloadgeschwindigkeit, Ping und Paketverlust, mit Speedtest auf Abruf.</p>
    </td>
    <td width="50%" valign="top">
      <img src="images/1.1.7/11-widget-library.png" width="100%" alt="Widget-Bibliothek" />
      <p><b>Widget-Bibliothek</b><br />Stöbere nach Kategorien, sieh dir Live-Vorschauen an und füge nur hinzu, was du brauchst.</p>
    </td>
  </tr>
</table>

**Außerdem:** Quick Notes mit Markdown-Vorschau, Text- und QR-Erkennung auf dem Gerät, ein Teleprompter, die Kommandosuche (**Control + Option + Leertaste**), Lautstärke pro App (macOS 14.4+), Kalender und Erinnerungen, Textbausteine, Screenshot-Vorschau und Markierungen, Video-/MP3-Downloads, Audioausgabe-Wechsel, lokale Server, Time-Machine-Status, Geräteakkus und Sony-WH-1000XM6-Steuerung. Manche Widgets brauchen Berechtigungen, eingerichtete Anbieter oder passende Hardware.

<sub>Die Screenshots sind native SwiftUI-Renderings der Oberfläche von 1.1.x mit erfundenen Beispieldaten; 2.0 verwendet standardmäßig den neuen Liquid-Glass-Look. App-Namen, Kontingente und Werte sind illustrativ, keine Messungen.</sub>

## Neu in 2.0

<table>
  <tr>
    <td width="33%" valign="top"><img src="images/2.0/02-island-media.png" width="100%" alt="Medien-Tab mit Player und Lautstärke pro App" /><p align="center"><b>Medien</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/03-island-widgets.png" width="100%" alt="Widgets-Tab mit Medien, System Health, Fokus-Timer, Zwischenablageverlauf, Energie und Wach bleiben" /><p align="center"><b>Widgets</b></p></td>
    <td width="33%" valign="top"><img src="images/2.0/04-command-palette.png" width="100%" alt="Befehlspalette (Control + Option + Leertaste)" /><p align="center"><b>Befehlspalette</b></p></td>
  </tr>
</table>

<sub>Echte Aufnahmen von 2.0 auf einem Mac mit frischem Profil vor einem Testhintergrund. Song und Zwischenablage-Einträge sind erfundene Beispiele; Energie- und Systemwerte sind live gemessen.</sub>

- **Liquid-Glass-Look, standardmäßig aktiv.** Das Panel wächst federnd aus der Notch und nutzt das macOS-Glas. Die Notch öffnet sich als kompakte Insel mit den Tabs Home, Medien, Ablage und Widgets sowie einem anpassbaren Home-Bildschirm.
- **Live-Aktivitäten an der Notch.** Aktuelle Wiedergabe, Laden, Bluetooth-Akku, anstehende Termine, KI-Limits, Downloads und Timer erscheinen in einem kleinen Streifen links und rechts der Notch; Lautstärke- und Helligkeitsänderungen zeigt eine Anzeige, die aus der Notch wächst.
- **Widget-Pakete.** Jedes Widget ist jetzt ein eigenes Paket, das du aus der Bibliothek installierst, mit deiner Zustimmung aktualisierst, zurückrollst oder entfernst. Dein 1.x-Dashboard bleibt unverändert erhalten; `.mxwidget`-Dateien installierst du per Ziehen oder Doppelklick.
- **Widget App-Datenverkehr.** Zeigt, welche App wie viel herunter- und hochlädt; mit der optionalen Network-Guard-Erweiterung kannst du einer App außerdem das Internet sperren oder ihre Geschwindigkeit begrenzen.
- **Neues in der Befehlspalette (2.0.2).** Emoji-Auswahl, App-Starter, fehlertolerante Suche, die Häufiges bevorzugt, und eine Liste „Zuletzt verwendet“.
- **Wichtige Korrekturen.** Hide Notch funktioniert auch auf hellen Hintergrundbildern, „Mit Claude Code verbinden“ blockiert die App nicht mehr, und das Panel schließt sich beim Klick außerhalb. Automatische Updates funktionieren ab 2.0.1 wieder; wenn du 2.0.0 nutzt, installiere 2.0.2 einmal manuell (`brew upgrade --cask macmaxxing` oder die Schaltfläche „Laden“).

Vollständige Notizen: [docs/releases/2.0.3.md](../../docs/releases/2.0.3.md) und [docs/releases/2.0.0.md](../../docs/releases/2.0.0.md) (Türkisch).

## Erste Schritte

1. Öffne MacMaxxing und zeige das Dashboard über den Griff am oberen Bildschirmrand an.
2. Öffne die **Widget-Bibliothek** und füge die gewünschten Werkzeuge hinzu.
3. Klicke ein Widget mit rechts an, um Größe, Aussehen und Inhalt zu ändern (auch unter **Einstellungen → Widgets**).
4. Klicke auf einen Widget-Titel, um die Detailansicht zu öffnen.
5. Drücke **Control + Option + Leertaste** für Befehle: suchen, mit ↑/↓ wählen, mit Enter ausführen, mit Escape schließen.

## Kompatibilität

| | |
| :--- | :--- |
| **System** | macOS 14.0 oder neuer |
| **Mac** | Apple Silicon (M-Serie). Intel ist nicht verifiziert; der Homebrew-Cask erfordert arm64. |
| **Notch** | Optional — Displays ohne Notch erhalten eine Kapsel oben in der Mitte |
| **Lautstärke pro App** | macOS 14.4+, unterstützte Audioformate und die Berechtigung für Systemaudio |

Anbieter- und gerätebasierte Funktionen zeigen nur, was ihre Quelle liefern kann. KI-Kontingente unterscheiden sich je nach Tarif, und Energiewerte pro App sind Schätzungen, keine exakten Messwerte von macOS.

<details>
<summary><b>Berechtigungen und Datenschutz</b></summary>
<br />

MacMaxxing liest lokale Daten nur für die Funktionen, die du nutzt; optionale Netzwerkfunktionen kontaktieren ihre jeweiligen Anbieter. „Lokal“ bedeutet nicht, dass jeder gespeicherte Eintrag verschlüsselt ist.

| | |
| :--- | :--- |
| **Zwischenablageverlauf** | Liest kopierte Texte, Dateiverweise und Bilder. Der Verlauf liegt in `~/Library/Application Support/MacMaxxing/history.json` und ist **nicht** verschlüsselt. Kapazität, Anheften, Ausnahmen und Aufbewahrung sind einstellbar. |
| **Secure Shelf** | Verschlüsselt Dateien, Namen und Notizen mit AES-GCM; entsperrt per Touch ID oder Mac-Anmeldepasswort. Exportierte Kopien sind unverschlüsselt. Keine Cloud-Synchronisierung, kein portabler Wiederherstellungsschlüssel. |
| **Screenshots und OCR** | Nutzt Ordnerzugriff; Bereichsaufnahmen erfordern die Berechtigung zur Bildschirmaufnahme. Text- und QR-Erkennung laufen auf deinem Mac. |
| **Kalender und Erinnerungen** | Benötigt die entsprechende macOS-Berechtigung, um deine Einträge anzuzeigen. |
| **Kamera und Mikrofon** | Für Kameravorschau/-aufnahme und zugehörige Teleprompter-Funktionen. |
| **Medien und Bluetooth** | Apple Events steuern unterstützte Player und Browser. Die Sony-Integration benötigt Bluetooth und ein unterstütztes Headset. |
| **Lautstärke pro App** | Benötigt die Berechtigung zur Systemaudioaufnahme. Audio wird für die Sitzung umgeleitet und nie in einer Datei gespeichert. |
| **AI Usage Center** | Kann lokale Tool-Sitzungen nutzen und sendet Sitzungsdaten nur an den Kontingent-Endpunkt des jeweiligen Anbieters. Nutzungsergebnisse werden zwischengespeichert, Sitzungsschlüssel nicht. |
| **Internet, Downloads und Updates** | Speedtests laden Daten von Messdiensten. Videolinks gehen an ihre Quellseite; geprüfte yt-dlp-/FFmpeg-Kopien werden bei Bedarf geladen. Sparkle prüft den konfigurierten Update-Feed. |

Mehr dazu in [PRIVACY.md](../../PRIVACY.md) und im [Secure-Shelf-Leitfaden](../../docs/SECURE_SHELF.md).

</details>

<details>
<summary><b>Aus dem Quellcode bauen</b></summary>
<br />

**Voraussetzungen:** macOS 14 oder neuer und ein vollständiges Xcode mit Swift-6-Toolchain (CI nutzt Xcode 26.3 / Swift 6.2). Passe `DEVELOPER_DIR` an, falls Xcode woanders liegt. Der erste Build lädt Sparkle.

```bash
git clone https://github.com/aliozzkkan/MacMaxxing.git
cd MacMaxxing
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
swift build                      # alle Module kompilieren
swift test                       # Testsuite ausführen
./scripts/build_debug_app.sh     # dist/MacMaxxing.app (Debug) bauen und signieren
open dist/MacMaxxing.app
```

`scripts/build_debug_app.sh` baut ein Debug-Bundle, bettet Sparkle und den MediaRemote-Adapter ein und signiert es mit der Identität, die `scripts/select_signing_identity.sh` auswählt. `scripts/relaunch_debug_app.sh` beendet eine laufende Debug-Kopie sauber, baut mit diesem Skript neu und startet die App wieder.

**Was ein selbstsignierter oder Ad-hoc-Build nicht kann.** Ein lokaler Build braucht kein kostenpflichtiges Developer-ID-Zertifikat, doch Funktionen, die von Apple ausgestellte Provisioning-Profile voraussetzen, sind eingeschränkt:

- **Network Guard** (die Systemerweiterung hinter Internetsperre und Geschwindigkeitslimit von App-Datenverkehr) wird nur eingebettet, wenn gültige Developer-ID-Profile vorhanden sind. Sonst weist der Build darauf hin, und App-Datenverkehr läuft nur im Überwachungsmodus. Siehe [docs/NETWORK_GUARD.md](../../docs/NETWORK_GUARD.md).
- **Secure Shelf** legt den Tresorschlüssel in einer signierten Schlüsselbund-Zugriffsgruppe ab. Ohne passende Signaturidentität und Mac-Provisioning-Profil ist der Tresor nicht verfügbar (das Debug-Skript erzeugt trotzdem eine lauffähige App). Siehe [docs/SECURE_SHELF.md](../../docs/SECURE_SHELF.md).

**Private macOS-APIs.** Einige Medien- und Sperrbildschirm-Funktionen nutzen private Frameworks: Wiedergabeinformationen kommen über MediaRemote mit dem mitgelieferten [mediaremote-adapter](../../Vendor/mediaremote-adapter/README.md), der optionale Sperrbildschirm-Player nutzt SkyLight. Das sind keine öffentlichen APIs (der Sperrbildschirm-Player ist standardmäßig aus) und sie können durch ein macOS-Update ausfallen.

Weitere Prüfungen für Paketierung und Releases:

```bash
python3 -m unittest discover -s scripts/tests
python3 scripts/extract_localizations.py --check
python3 scripts/check_localization_coverage.py
python3 scripts/check_localizations.py --strict
./scripts/build_app.sh
./scripts/build_dmg.sh
./scripts/release_check.sh
```

`release_check.sh` führt die Tests und Lokalisierungsprüfungen aus, baut App und DMG und validiert Paketierung und Signaturen. Es notarisiert nicht von allein; Berechtigungen und das Verhalten auf echter Hardware müssen weiterhin manuell abgenommen werden.

</details>

<details>
<summary><b>Projektaufbau</b></summary>
<br />

| Modul | Aufgabe |
| :--- | :--- |
| **MacMaxxingApp** | App-Hülle, Fenster, Dashboard und Plattformdienste |
| **MacMaxxingCore** | Einstellungen, Modelle, Layout, Katalog, Lokalisierung und Paketprüfung |
| **MacMaxxingWidgetFoundation** | Gemeinsame Kartenflächen, Typografie und Interaktionsregeln |
| **MacMaxxingWidgets + Funktionsmodule** | Energie-, Medien-, Verlaufs-, System-, offizielle, Befehls- und adaptive Daten-Widgets |
| **SonyHeadphonesKit** | Bluetooth-/Protokollintegration für unterstützte Sony-Kopfhörer |

Optionale `.mxwidget`-Pakete deklarieren Identität, Größen, Quellen und Fähigkeiten. Die App prüft das Manifest und rendert die Darstellung selbst — ein Manifest führt niemals beliebigen Swift- oder dynamischen Code aus. Siehe [Widget SDK](../../docs/WIDGET_SDK.md), [Produktregeln](../../docs/PRODUCT_RULES.md) und [Widget-Designstandard](../../docs/WIDGET_DESIGN_STANDARD.md).

```text
Sources/     Swift modules
Tests/       Core, widget, app and Sony tests
Resources/   App metadata, icons and permissions
scripts/     Build, package, signing and QA helpers
docs/        Product, SDK, localization and QA guides
```

</details>

<details>
<summary><b>Hilfe und Fehlerbehebung</b></summary>
<br />

- **Ein Widget ist leer?** Prüfe **Einstellungen → Berechtigungen**, die Anbietereinrichtung und die Hardwarekompatibilität.
- **Kurzbefehl funktioniert nicht?** Eine andere App belegt vielleicht **Control + Option + Leertaste** — öffne die Befehle stattdessen über das Menü.
- **Fehler melden?** Nenne App- und macOS-Version, Mac-Modell, Display-/Notch-Setup, Schritte zur Reproduktion und einen Screenshot ohne private Inhalte.

[Fehler melden](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=bug_report.md) · [Funktion vorschlagen](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=feature_request.md) · [Sicherheitsrichtlinie](../../SECURITY.md)

Poste niemals Passwörter, Sitzungstoken, private Zwischenablageinhalte oder sensible Dateien in einem Issue. Melde Sicherheitsprobleme vertraulich wie in [SECURITY.md](../../SECURITY.md) beschrieben.

</details>

## Mitwirken

Eröffne ein fokussiertes Issue oder einen Pull Request, der das Problem aus Sicht der Nutzer beschreibt. Beiträge zur App werden unter der Projektlizenz GPLv3 angenommen; Widget-Pakete in `Catalog/` stehen unter der MIT-Lizenz ([Catalog/LICENSE](../../Catalog/LICENSE)). Halte Änderungen klein, ergänze Regressionstests für Verhaltensänderungen und rendere bei Widget-Änderungen alle unterstützten Größen (einschließlich 2×3 und 2×4). Führe vor dem PR die relevanten Tests und Lokalisierungsprüfungen aus.

Siehe [CONTRIBUTING.md](../../CONTRIBUTING.md), [Engineering-Standards](../../docs/ENGINEERING_STANDARDS.md), [QA-Checkliste](../../docs/QA_CHECKLIST.md) und [PR-Vorlage](../../.github/PULL_REQUEST_TEMPLATE.md).

## Dokumentation

[Versionshinweise](../../docs/releases/2.0.3.md) · [Datenschutz](../../PRIVACY.md) · [Secure Shelf](../../docs/SECURE_SHELF.md) · [Widget SDK](../../docs/WIDGET_SDK.md) · [Produktivitätswerkzeuge](../../docs/PRODUCTIVITY_TOOLS.md) · [Lokalisierung](../../docs/LOCALIZATION.md) · [Roadmap](../../ROADMAP.md)

## Lizenz

MacMaxxing steht unter der [GNU General Public License v3.0](../../LICENSE) (GPL-3.0-only). Du darfst es nutzen, untersuchen, weitergeben und verändern; wenn du veränderte Versionen verbreitest, müssen auch sie samt Quellcode unter der GPLv3 veröffentlicht werden. Drittanbieter-Komponenten behalten ihre eigenen Bedingungen; Sparkle, MediaRemote Adapter, die OpenUsage-Integration und die optionalen Werkzeuge yt-dlp/FFmpeg sind in [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) aufgeführt. Widget-Pakete im Katalog stehen unter der MIT-Lizenz, damit Widget-Autoren frei wählen können. Produktnamen und Anbieterlogos gehören ihren Inhabern; eine Verbindung wird nicht behauptet.

<br />

<div align="center">

<img src="../../Resources/MacMaxxingIcon.png" width="40" alt="" />

<sub>Für die kleinen Handgriffe, die deinen Tag am Mac besser machen.<br /><a href="https://macmaxxing.appnor.io/">macmaxxing.appnor.io</a></sub>

</div>
