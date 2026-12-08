<div align="center">

<img src="Resources/MacMaxxingIcon.png" width="112" alt="MacMaxxing app icon" />

# MacMaxxing

**Your Mac. At its best.**

A native control center that lives in the notch. Widgets, shelves, clipboard history,<br />
AI usage, power and system health — one glance away at the top of your screen.

[![Version](https://img.shields.io/badge/version-2.0.3-2ea44f?style=flat-square&labelColor=0d1117)](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)
[![macOS](https://img.shields.io/badge/macOS-14%2B-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#compatibility)
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-native-1f2937?style=flat-square&logo=apple&logoColor=white&labelColor=0d1117)](#compatibility)
[![Swift](https://img.shields.io/badge/Swift-6-F05138?style=flat-square&logo=swift&logoColor=white&labelColor=0d1117)](Package.swift)
[![License: GPLv3](https://img.shields.io/badge/license-GPLv3-1f2937?style=flat-square&labelColor=0d1117)](LICENSE)

**[Download for Mac](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3)** &nbsp;·&nbsp; **[Website](https://macmaxxing.appnor.io/)** &nbsp;·&nbsp; **[Docs](#documentation)**

**English** · [Türkçe](docs/readme/README.tr.md) · [Deutsch](docs/readme/README.de.md) · [Français](docs/readme/README.fr.md) · [Español](docs/readme/README.es.md)

<br />

<img src="docs/readme/images/2.0/01-island-home.png" width="860" alt="The MacMaxxing 2.0 notch island in Liquid Glass, showing the Power Center, Keep Awake and System Health widgets" />

<sub>The top image is MacMaxxing 2.0 captured on a real Mac with a fresh profile; readings are live system values. The feature images below show the 1.1.x interface as native SwiftUI renders with invented sample data.</sub>

</div>

<br />

On a MacBook with a notch, MacMaxxing turns the area around it into a compact home for your tools. On a display without a notch, it becomes a top-center capsule. Pick the widgets you want, arrange them your way, and open the details only when you need them. Built with Swift, SwiftUI and AppKit.

## Install

**Homebrew**

```bash
brew install --cask aliozzkkan/tap/macmaxxing
```

**DMG** — download the [latest release](https://github.com/aliozzkkan/homebrew-tap/releases/tag/v2.0.3), open it and drag **MacMaxxing.app** into **Applications**. Releases are Developer ID signed and notarized by Apple, and the app updates itself through Sparkle.

> **Stable release vs. `main`:** the stable release is **2.0.3** (tag [`v2.0.3`](https://github.com/aliozzkkan/MacMaxxing/tree/v2.0.3)). `main` is the development branch: it already carries changes that have not shipped yet and have not all been tried on real hardware. To build the released app from source, check out `v2.0.3`.

<details>
<summary>Updating an existing Homebrew install</summary>

```bash
brew update
brew upgrade --cask --greedy aliozzkkan/tap/macmaxxing
```

</details>

## Why MacMaxxing

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/02-ai-usage-center.png" width="100%" alt="AI Usage Center" />
      <p><b>AI Usage Center</b><br />Remaining quota and reset times for providers such as Codex, Claude, Windsurf and Cursor, with a timeline of which limit resets first.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/03-media-capsule.png" width="100%" alt="Media capsule, compact and expanded" />
      <p><b>Media capsule</b><br />Control Apple Music, Spotify and supported browser media from the notch — compact, or expanded with what's up next.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/04-clipboard-history.png" width="100%" alt="Clipboard History" />
      <p><b>Clipboard History</b><br />Searchable text, file and image history with pinning, app exclusions and retention settings.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/05-secure-shelf.png" width="100%" alt="Secure Shelf" />
      <p><b>Secure Shelf</b><br />An encrypted vault for files and notes on this Mac. Unlock with Touch ID or your Mac password.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/06-file-shelf.png" width="100%" alt="File Shelf" />
      <p><b>File Shelf</b><br />Drop files, links and text onto the handle and keep your next step within reach.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/07-keep-awake.png" width="100%" alt="Keep Awake" />
      <p><b>Keep Awake</b><br />Stay awake for a duration, until a set time or indefinitely — with lid-closed mode and low-battery protection.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/08-system-health.png" width="100%" alt="System Health" />
      <p><b>System Health</b><br />CPU, memory, GPU, disk, network and thermal state on one common scale.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/09-power.png" width="100%" alt="Current Power" />
      <p><b>Power flow</b><br />Adapter input, system draw, battery charge and estimated per-app power share, side by side.</p>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/10-internet-health.png" width="100%" alt="Internet Health" />
      <p><b>Internet Health</b><br />Download speed, ping and packet loss, with an on-demand speed test.</p>
    </td>
    <td width="50%" valign="top">
      <img src="docs/readme/images/1.1.7/11-widget-library.png" width="100%" alt="Widget Library" />
      <p><b>Widget Library</b><br />Browse widgets by category, preview them live and add only what you need.</p>
    </td>
  </tr>
</table>

**Also included:** Quick Notes with Markdown preview, on-device text and QR reading, a teleprompter, the command center (**Control + Option + Space**), per-app audio (macOS 14.4+), Calendar and Reminders, snippets, screenshot preview and annotation, video/MP3 downloads, audio output switching, local server inspection, Time Machine status, device batteries and Sony WH-1000XM6 controls. Some widgets need permissions, provider setup or compatible hardware.

<sub>Screenshots are native SwiftUI renders of the 1.1.x interface with invented sample data; 2.0 uses the new Liquid Glass look by default. App names, quotas and readings in them are illustrative, not measurements.</sub>

## What's new in 2.0

<table>
  <tr>
    <td width="33%" valign="top"><img src="docs/readme/images/2.0/02-island-media.png" width="100%" alt="Media tab with the player and per-app audio" /><p align="center"><b>Media</b></p></td>
    <td width="33%" valign="top"><img src="docs/readme/images/2.0/03-island-widgets.png" width="100%" alt="Widgets tab with Media, System Health, Focus Timer, Clipboard History, Power Center and Keep Awake" /><p align="center"><b>Widgets</b></p></td>
    <td width="33%" valign="top"><img src="docs/readme/images/2.0/04-command-palette.png" width="100%" alt="Command palette (Control + Option + Space)" /><p align="center"><b>Command palette</b></p></td>
  </tr>
</table>

<sub>Real captures of 2.0 on a Mac with a fresh profile, over a test backdrop. The song and clipboard entries are invented samples; power and system values are live readings.</sub>

- **Liquid Glass look, on by default.** The panel grows out of the notch with a springy motion and uses macOS glass. The notch opens as a compact island with Home, Media, Shelf and Widgets tabs and a Home screen you can customize.
- **Live activities at the notch.** Now playing, charging, Bluetooth battery, upcoming meetings, AI limits, downloads and timers show up in a small strip on both sides of the notch, and volume and brightness changes appear as an indicator that grows from it.
- **Widget packages.** Every widget is now its own package you install from the library, update with your approval, roll back or remove. Your 1.x dashboard carries over unchanged, and `.mxwidget` files can be installed by dragging or double-clicking.
- **App Traffic widget.** See which app is downloading and uploading how much; with the optional Network Guard extension you can also cut an app's internet or limit its speed.
- **Command palette upgrades (2.0.2).** An emoji picker, an app launcher, typo-tolerant search that favors what you use most, and a "Recents" list.
- **Fixes that matter.** Hide Notch now works on light wallpapers, "Connect to Claude Code" no longer locks the app up, and the panel closes when you click outside it. In-app updates work again from 2.0.1 on; if you are on 2.0.0, install 2.0.2 once by hand (`brew upgrade --cask macmaxxing` or the Download button).

Full notes: [docs/releases/2.0.3.md](docs/releases/2.0.3.md) and [docs/releases/2.0.0.md](docs/releases/2.0.0.md) (Turkish).

## Get started

1. Open MacMaxxing and use the handle at the top of the screen to reveal the dashboard.
2. Open the **Widget Library** and add the tools you want.
3. Right-click a widget for its settings (also in **Settings → Widgets**) to change size, appearance and content.
4. Click a widget title to open its detail view.
5. Press **Control + Option + Space** for commands: search, pick with ↑/↓, run with Enter, close with Escape.

## Compatibility

| | |
| :--- | :--- |
| **System** | macOS 14.0 or later |
| **Mac** | Apple Silicon (M-series). Intel is not verified; the Homebrew cask requires arm64. |
| **Notch** | Optional — displays without a notch get a top-center capsule |
| **Per-app audio** | macOS 14.4+, supported audio formats and the system audio permission |

Provider- and device-based features show only what their source can supply. AI quotas differ between plans, and per-app power values are estimates rather than exact readings from macOS.

<details>
<summary><b>Permissions & privacy</b></summary>
<br />

MacMaxxing reads local data only for the features you use; optional network features contact their own providers. "Local" does not mean every stored item is encrypted.

| | |
| :--- | :--- |
| **Clipboard history** | Reads copied text, file references and images. History is stored in `~/Library/Application Support/MacMaxxing/history.json` and is **not** encrypted. Capacity, pinning, exclusions and retention are configurable. |
| **Secure Shelf** | Encrypts files, names and notes with AES-GCM; unlocks with Touch ID or your Mac login password. Exported copies are unencrypted. No cloud sync or portable recovery key. |
| **Screenshots & OCR** | Uses folder access; area capture needs Screen Recording permission. Text and QR recognition run on your Mac. |
| **Calendar & Reminders** | Needs the matching macOS permission to show your entries. |
| **Camera & microphone** | Used for camera preview/recording and related teleprompter features. |
| **Media & Bluetooth** | Apple Events control supported players and browsers. Sony integration needs Bluetooth and a supported headset. |
| **Per-app audio** | Needs the system audio recording permission. Audio is routed for the session and never saved to a file. |
| **AI Usage Center** | May reuse local tool sessions and sends a session credential only to that provider's own quota endpoint. Usage results are cached; session keys are not. |
| **Internet, downloads & updates** | Speed tests download data from measurement services. Video links go to their source site; verified yt-dlp/FFmpeg copies are downloaded when needed. Sparkle checks the configured update feed. |

More detail in [PRIVACY.md](PRIVACY.md) and the [Secure Shelf guide](docs/SECURE_SHELF.md).

</details>

<details>
<summary><b>Build from source</b></summary>
<br />

**Requirements:** macOS 14 or later and full Xcode with a Swift 6 toolchain (CI uses Xcode 26.3 / Swift 6.2). Adjust `DEVELOPER_DIR` if Xcode lives elsewhere. The first build downloads Sparkle.

```bash
git clone https://github.com/aliozzkkan/MacMaxxing.git
cd MacMaxxing
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
swift build                      # compile all modules
swift test                       # run the test suite
./scripts/build_debug_app.sh     # assemble and sign dist/MacMaxxing.app (debug)
open dist/MacMaxxing.app
```

`scripts/build_debug_app.sh` builds a debug bundle, embeds Sparkle and the MediaRemote adapter, and signs it with the identity chosen by `scripts/select_signing_identity.sh`. `scripts/relaunch_debug_app.sh` quits a running debug copy cleanly, rebuilds with that script and starts the app again.

**What a self-signed or ad-hoc build can't do.** A local build does not need a paid Developer ID certificate, but features that rely on Apple-issued provisioning profiles are limited:

- **Network Guard** (the system extension behind App Traffic's internet cut-off and speed limit) is only embedded when valid Developer ID profiles exist. Otherwise the build says so and App Traffic runs in monitoring-only mode. See [docs/NETWORK_GUARD.md](docs/NETWORK_GUARD.md).
- **Secure Shelf** keeps its vault key in a signed keychain access group. Without a suitable signing identity and Mac provisioning profile the vault is unavailable (the debug script still produces a working app). See [docs/SECURE_SHELF.md](docs/SECURE_SHELF.md).

**Private macOS APIs.** Some media and lock-screen features use private frameworks: now-playing information comes through MediaRemote via the vendored [mediaremote-adapter](Vendor/mediaremote-adapter/README.md), and the optional lock-screen player uses SkyLight. These are not public APIs, are off or optional where noted, and may break with a macOS update.

More checks for packaging and releases:

```bash
python3 -m unittest discover -s scripts/tests
python3 scripts/extract_localizations.py --check
python3 scripts/check_localization_coverage.py
python3 scripts/check_localizations.py --strict
./scripts/build_app.sh
./scripts/build_dmg.sh
./scripts/release_check.sh
```

`release_check.sh` runs the tests and localization checks, builds the app and DMG, and validates packaging and signatures. It does not notarize a package on its own, and permissions and real-hardware behavior still need manual acceptance.

</details>

<details>
<summary><b>Under the hood</b></summary>
<br />

| Module | Responsibility |
| :--- | :--- |
| **MacMaxxingApp** | App shell, windows, dashboard and platform services |
| **MacMaxxingCore** | Settings, models, layout, catalog, localization and package validation |
| **MacMaxxingWidgetFoundation** | Shared card surfaces, typography and interaction contracts |
| **MacMaxxingWidgets + feature modules** | Power, media, history, system, official, command and adaptive data widgets |
| **SonyHeadphonesKit** | Bluetooth/protocol integration for supported Sony headphones |

Optional `.mxwidget` packages declare identity, sizes, sources and capabilities. The host validates the manifest and renders the presentation itself — a manifest never runs arbitrary Swift or dynamic code. See the [Widget SDK](docs/WIDGET_SDK.md), [product rules](docs/PRODUCT_RULES.md) and [widget design standard](docs/WIDGET_DESIGN_STANDARD.md).

```text
Sources/     Swift modules
Tests/       Core, widget, app and Sony tests
Resources/   App metadata, icons and permissions
scripts/     Build, package, signing and QA helpers
docs/        Product, SDK, localization and QA guides
```

</details>

<details>
<summary><b>Troubleshooting & support</b></summary>
<br />

- **A widget is empty?** Check **Settings → Permissions**, the provider setup and hardware compatibility.
- **Shortcut doesn't work?** Another app may own **Control + Option + Space** — open Commands from the menu instead.
- **Reporting a bug?** Include app and macOS versions, Mac model, display/notch setup, steps to reproduce and a screenshot with private content removed.

[Bug report](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=bug_report.md) · [Feature request](https://github.com/aliozzkkan/MacMaxxing/issues/new?template=feature_request.md) · [Security policy](SECURITY.md)

Never post passwords, session tokens, private clipboard history or sensitive files in an issue. Report security problems privately as described in [SECURITY.md](SECURITY.md).

</details>

## Contributing

Open a focused issue or pull request that describes the user-facing problem. Contributions to the app are accepted under the project license, GPLv3; widget packages in `Catalog/` are MIT licensed ([Catalog/LICENSE](Catalog/LICENSE)). Keep changes small, add regression coverage for behavior changes, and render every supported widget size (including 2×3 and 2×4) when you touch widget visuals. Run the relevant tests and localization checks before opening a PR.

See [CONTRIBUTING.md](CONTRIBUTING.md), the [engineering standards](docs/ENGINEERING_STANDARDS.md), the [QA checklist](docs/QA_CHECKLIST.md) and the [PR template](.github/PULL_REQUEST_TEMPLATE.md).

## Documentation

[Release notes](docs/releases/2.0.3.md) · [Privacy](PRIVACY.md) · [Secure Shelf](docs/SECURE_SHELF.md) · [Widget SDK](docs/WIDGET_SDK.md) · [Productivity tools](docs/PRODUCTIVITY_TOOLS.md) · [Localization](docs/LOCALIZATION.md) · [Roadmap](ROADMAP.md)

## License

MacMaxxing is licensed under the [GNU General Public License v3.0](LICENSE) (GPL-3.0-only). You may use, study, share and modify it; if you distribute modified versions, they must also be released under GPLv3 with their source. Third-party components keep their own terms; Sparkle, MediaRemote Adapter, the OpenUsage integration and the optional yt-dlp/FFmpeg tools are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Widget packages in the catalog are MIT licensed so widget authors can choose freely. Product names and provider logos belong to their owners; no affiliation is implied.

<br />

<div align="center">

<img src="Resources/MacMaxxingIcon.png" width="40" alt="" />

<sub>Made for the small actions that add up to a better day on your Mac.<br /><a href="https://macmaxxing.appnor.io/">macmaxxing.appnor.io</a></sub>

</div>
