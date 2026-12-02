# Architecture

MacMaxxing is a single Swift package (`Package.swift`, tools 6.0, macOS 14+) producing a menu-bar/notch app, a command line widget tool and a network extension. This document is the map; the Turkish guides in `docs/` hold the detailed rules.

## Targets

| Target | Kind | Depends on | Responsibility |
| --- | --- | --- | --- |
| `MacMaxxingCore` | library | none | Pure logic and models: settings (`AppSettings`), layout math (`NotchPanelLayout`, `WidgetGridLayout`), localization (`L10n`), power/metrics parsing, widget package model (`WidgetPlatform/`: v2 manifest, validator, view recipes, bindings, migrations), shared utilities (`AtomicFileWriter`, `BlockingLatch`, `LockedValue`, `ProcessCommandRunner`). No AppKit UI. Resources hold the Turkish string catalog. |
| `MacMaxxingWidgetFoundation` | library | Core | SwiftUI building blocks for widgets: card surface, typography, foreground styles and `ComponentKit` (the components that widget view recipes map to). |
| `MacMaxxingWidgetRuntime` | library | Core | Sandboxed JavaScriptCore runtime for widget scripts: capability protocol, permission store, execution limiter, memory watchdog, dry-run. |
| `MacMaxxingWidgetTooling` | library | Core, Runtime, Foundation | Packaging, validation pipeline, preview rendering, key tool and catalog site builder for widget packages. |
| `MacMaxxingWidgetCLI` | executable `mxwidget` | Tooling, Core | Command line front end: validate, package, sign and preview widgets. |
| `SonyHeadphonesKit` | library | Core | IOBluetooth/RFCOMM protocol and controller for Sony headphones, run on a dedicated run-loop thread. |
| `MacMaxxingNetworkGuardShared` | library | none | Rules, token bucket, app identity and XPC protocol shared by the app and the extension. |
| `MacMaxxingNetworkGuard` | executable | NetworkGuardShared | NetworkExtension provider that enforces the rules; see [docs/NETWORK_GUARD.md](docs/NETWORK_GUARD.md). |
| `MacMaxxingApp` | executable `MacMaxxing` | Core, Foundation, Runtime, Tooling, SonyHeadphonesKit, NetworkGuardShared, Sparkle | The application itself. |

Test targets mirror the libraries (`MacMaxxingCoreTests`, `MacMaxxingWidgetsTests`, `MacMaxxingWidgetRuntimeTests`, `MacMaxxingWidgetToolingTests`, `MacMaxxingAppTests`, `SonyHeadphonesKitTests`, `MacMaxxingNetworkGuardSharedTests`). The only external dependency is [Sparkle](https://sparkle-project.org) for updates.

Dependency direction is strictly downward: `App` -> `Tooling/Runtime/Foundation/Sony` -> `Core`. Put new logic in `Core` whenever it does not need AppKit.

## Layers of the app (`Sources/MacMaxxingApp`)

```
 Settings window  ──────────────┐
                                ▼
 Island (notch panel, tabs, home grid, shelf, media)  ◄── Live activities (transient capsules)
        │                                                          ▲
        ▼                                                          │
 Dashboard + widget platform (hosts, tiles, capabilities)    Sources/pollers
        │                                                          │
        ▼                                                          ▼
 Features (command palette, shelf, screen recorder, ...)     System readers (power, media, calendar, ...)
        └──────────────► Core (settings, layout, models) ◄─────────┘
```

- **Island** (`Island/`, `NotchPanelWindowController`, `MacMaxxingNotchPanelView`): the notch/top-center panel, its layout metrics, tab bar, home grid, shelf and media pages. `IslandTheme` and the glass surfaces (`LiquidGlassSurface`, `AppSurfaceStyle`) provide the shared look.
- **Dashboard and widget platform** (`Dashboard/`, `DashboardWidgetCanvas`, `WidgetPlatform/`): the widget grid and its editor, plus the package host. Widgets are data packages (manifest + JavaScript + view recipes). `PackageWidgetHost` runs the script through `MacMaxxingWidgetRuntime`, gives it only the capabilities the user granted (`WidgetPlatform/Capabilities/`) and renders the returned view recipe with `MacMaxxingWidgetFoundation`. Official widgets ship in the bundle; additional ones come from the signed catalog (`Catalog/`, `WidgetPlatform/Catalog/`).
- **Live activities** (`LiveActivities/`): short-lived capsules (charging, downloads, meetings, agents, media...). Each `LiveActivity*Source` observes one system signal and publishes to `LiveActivityCenter`, which the island presents.
- **Features** (`Features/`): self-contained tools registered in `FeatureRegistry` and switchable in Settings: command palette, window snapping, screen recorder, selection bar, quick terminal, dictation, local network send, agent approvals, MCP server, and more. They share `FeatureContext` and the global hotkey center.
- **Settings** (`SettingsWindowController`, `SettingsStore`, `AppPreferences`, `Settings*` views): one window; values are modelled by `AppSettings`/`WidgetPreferences` in Core and persisted through `AppPreferences` (UserDefaults).
- **System readers and stores**: `System*Reader`, `*Poller` and `*Store` types read macOS state (power, media, calendar, clipboard, screenshots) or persist user data (`HistoryPersistenceStore`, `ClipboardHistoryStore`, `FileShelfStore`, `SecureShelfStore`) using the shared hardened file helpers.

## Data flow

1. A reader or poller samples the system (or a widget script asks a capability) on a background task, never on the main actor.
2. The result becomes an immutable snapshot (`WidgetSnapshots`, `OfficialWidgetSnapshots`) or a package state value.
3. Snapshots flow to the island/dashboard through observable models (`IslandModel`, `LiveActivityCenter`, host state); SwiftUI views render them.
4. User input (clicks, hotkeys, drag and drop) goes through view models or feature controllers, which mutate settings/stores; stores persist via `AtomicFileWriter`/`PrivateFileWriter` with `0600` permissions.
5. Updates are delivered by Sparkle; releases are produced locally (`scripts/release_local.sh`), and the widget catalog is signed with a key that is never in the repository.

## Concurrency conventions

- UI types are `@MainActor`. Blocking work runs on detached tasks or dedicated threads.
- Shared mutable state uses `LockedValue`/locks or actors, not `nonisolated(unsafe)`. A synchronous wait uses `BlockingLatch` and is only allowed off the main actor and cooperative pool. These constructs are tracked by `scripts/check_swift_quality.py`.
- Files above 800 lines are frozen at their current size and should shrink over time (`scripts/quality_baseline.json`).
