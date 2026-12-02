# Contributing to MacMaxxing

Thanks for helping! MacMaxxing is a native macOS app (Swift 6, SwiftUI/AppKit) built with Swift Package Manager and licensed under GPL-3.0-only. Widget packages under `Catalog/` are MIT licensed.

Please read the [Code of Conduct](CODE_OF_CONDUCT.md) and [ARCHITECTURE.md](ARCHITECTURE.md) first. Security issues go through [SECURITY.md](SECURITY.md), never through public issues.

> The project's internal working notes (`AGENTS.md`, `docs/ENGINEERING_STANDARDS.md`, parts of `docs/`) are written in Turkish. The rules that matter to contributors are summarised in English in [docs/ENGINEERING_STANDARDS.en.md](docs/ENGINEERING_STANDARDS.en.md).

## Toolchain

- macOS 14 or newer on Apple Silicon.
- **Full Xcode with the Swift 6 toolchain** (Xcode 26 or 27). The Command Line Tools alone are not enough: building needs the macOS SDK frameworks and `xctest`.
- Python 3 (for the helper scripts in `scripts/`).

If `xcode-select -p` points to the Command Line Tools, select Xcode for the shell session:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

## Build and run

```bash
swift build                      # debug build of every target
./scripts/build_debug_app.sh     # assembles dist/MacMaxxing.app for local use
./scripts/build_app.sh           # release bundle (signing needs your own identity)
./scripts/release_check.sh       # what CI's package job runs: tests, bundle, DMG checks
```

Do not run `swift build` against the same `.build` directory from several shells at once. After any direct `swift build`/`swift test`, run `python3 scripts/cleanup_swift_generated_sources.py` to remove leftover macro output.

## Tests

```bash
swift test                                              # everything (slow)
swift test --filter MacMaxxingCoreTests                 # one test target
swift test --filter AtomicFileWriterTests               # one test class
swift test --filter AtomicFileWriterTests/testReplaceFileSwapsContentsAndLeavesNoTemporary   # one test
python3 -m unittest discover -s scripts/tests           # Python helper tests
```

Rules:

- New behaviour needs a test first. Pure logic belongs in `MacMaxxingCore` so it is testable without AppKit.
- Never touch real user settings in tests. Use `InMemoryTestDefaults` for preferences; if a test truly needs disk, use an isolated temporary directory and delete it afterwards.
- UI is covered by **render tests**, not pixel snapshots. See [docs/TESTING.md](docs/TESTING.md).

## Code health checks

CI runs these in the `lint` job; run them before pushing:

```bash
python3 scripts/check_swift_quality.py     # ratchet: counts of risky constructs and file sizes may only go down
python3 -m unittest discover -s scripts/tests
```

`scripts/quality_baseline.json` records the current numbers of `@unchecked Sendable`, `nonisolated(unsafe)` and `DispatchSemaphore`, plus the Swift files above 800 lines. New code must not raise them. Use `LockedValue`, `BlockingLatch`, `AtomicFileWriter` (all in `MacMaxxingCore`) instead of ad-hoc locks, semaphores and file writes. When you shrink a number, lower the baseline with `python3 scripts/check_swift_quality.py --update`.

`MacMaxxingCore`, `MacMaxxingWidgetFoundation` and `MacMaxxingWidgetRuntime` must build without warnings (`swift build -Xswiftc -warnings-as-errors --target MacMaxxingCore`). The `.swift-format` file is deliberately lenient; do not reformat files you are not otherwise changing.

## Localization

The source language is Turkish. User-visible strings go through `L10n.tr("...")`; never edit the generated catalogs by hand.

```bash
python3 scripts/extract_localizations.py          # regenerate the catalog from Swift sources
python3 scripts/extract_localizations.py --check  # what CI runs
python3 scripts/check_localization_coverage.py
python3 scripts/check_localizations.py --strict
```

Details: [docs/LOCALIZATION.md](docs/LOCALIZATION.md) (Turkish). Use `\(count: n)` for plural-sensitive numbers.

## Widgets

Widget packages (manifest, script, views) live in `Catalog/packages/`. Read [docs/WIDGET_SDK.md](docs/WIDGET_SDK.md) and [docs/WIDGET_DESIGN_STANDARD.md](docs/WIDGET_DESIGN_STANDARD.md). Every widget must support all sizes including `2x3` and `2x4`, expose its customizations both in Settings > Widgets and in the right-click widget settings, and be render-tested at the real panel sizes. Validate a package with:

```bash
swift run mxwidget validate Catalog/packages/<name>/ --registry Catalog/registry/packages.json --submitter <your-github-login>
```

## Secrets and signing keys

- **Catalog signing keys, Sparkle private keys, Developer ID certificates, notarization credentials and `scripts/release_env*` must never be committed**, not even in a test or an example. `.gitignore` already covers `*.p12`, `*.p8`, `*.pem`, `.env*` and `release_env`; do not work around it.
- Public keys and key IDs are fine. If you think a secret leaked, rotate it and report it through [SECURITY.md](SECURITY.md).
- Release builds, notarization and catalog publishing are done by the maintainer locally (`scripts/release_local.sh`), not by CI or contributors.
- Never paste clipboard contents, tokens, account data or personal file paths into issues, logs or screenshots.

## Pull request checklist

- [ ] The change is focused and explained (what and why). Large changes were discussed in an issue first.
- [ ] `swift build` and the relevant `swift test --filter ...` pass; new logic has tests.
- [ ] `python3 scripts/check_swift_quality.py` and `python3 -m unittest discover -s scripts/tests` pass.
- [ ] Localization checks pass when strings changed.
- [ ] UI changes were checked at every supported size and in light and dark appearance, with render tests where applicable.
- [ ] Permissions or data collection changed: `PRIVACY.md` is updated.
- [ ] No secrets, personal data or large binaries are committed.
- [ ] You have the right to contribute the code and it is GPL-3.0-only compatible; third-party code keeps its license and copyright notices (update `THIRD_PARTY_NOTICES.md`).

The project is actively maintained but response times and acceptance of every proposal are not guaranteed.
