# Engineering standards (English summary)

The authoritative Turkish documents are `AGENTS.md` and `docs/ENGINEERING_STANDARDS.md`. This page summarises the rules contributors need. Where the two differ, the Turkish originals win; please open an issue so this page can be corrected.

## Definition of done

A feature or behaviour change is done only when it:

- delivers clear user value and degrades gracefully (understandable empty and error states, nothing fails silently);
- has a minimal, explicit privacy impact, and `PRIVACY.md` is updated when data or permissions change;
- has XCTest coverage for new pure logic, and sanitises any new setting with a safe default;
- uses short, plain UI text, with tooltips/help for icon-only controls, and treats permission requests as guidance rather than errors;
- passes `./scripts/release_check.sh` (and the `.app`/`.dmg` are verified when packaging changes);
- lists any remaining risk in the PR description. Work needing Apple credentials is prepared for automation but never reported as finished without the real certificate.

Power figures are estimates: macOS gives no per-app wattage, so never present them as exact.

## Tests and generated files

- Preference tests use `InMemoryTestDefaults`. Tests must not leave files in `~/Library/Preferences` or other user directories; verify no empty `.plist` remains.
- After a direct `swift build`/`swift test`/`swiftc`, run `python3 scripts/cleanup_swift_generated_sources.py` and make sure no `swift-generated-sources/@__swiftmacro_*.swift` files remain.
- Building needs full Xcode with Swift 6. If `xcode-select -p` shows only the Command Line Tools, use `DEVELOPER_DIR`.
- User-facing features and meaningful improvements get a short entry in `docs/OZELLIK_TANITIM_NOTLARI.md` (Turkish release/feature notes); unreleased changes are not described as shipped.

## Widgets

- Every widget supports all sizes, including `2x3` (`AppWidgetSize.twoByThree`) and `2x4` (`AppWidgetSize.twoByFour`), in the global Settings > Widgets editor and the right-click widget settings, both backed by the same `WidgetPreferences` values with identical "reset to default" behaviour.
- The root view uses `widgetCardSurface(...)` from `MacMaxxingWidgetFoundation` (at minimum `widgetOuterBoundary()`); do not use a plain `.clipped()` on widget slots.
- The card background comes only from `DashboardAppearance.widgetColor` or the widget's own `WidgetAppearancePreferences.surfaceColor`; accent colours never tint the surface.
- Content, charts, controls, hover layers and hit targets stay at least `WidgetSurfaceMetrics.safeContentInset(for:)` away from every edge. When space is tight, simplify the content; never shrink the safe area. Use the free space well: enlarge primary values rather than leaving an empty corner.
- The widget title is its own clickable target that opens the detail panel, shows `widgetInteractiveHover(...)`, uses `widgetTitleFont(...)` and is not scaled by the user's font-size preference (prefer `WidgetCardHeader`).
- Do not split passive information into decorative cards; group with typography and spacing. Prefer thin low-contrast outlines to filled buttons.
- Detail pages for data widgets combine identity/status, a short derived insight, a dominant metric, a suitable chart and measurement details. Charts show only measured data: without history, show an "instant" bar/ratio chart, never a synthetic time series. State units, series meaning and estimated data.
- Verify every supported size at real `NotchPanelLayout` sizes with automated render tests (see [TESTING.md](TESTING.md)); larger stand-in squares must not hide overflow. Detail pages are checked at the real popup height and narrowest width in filled, loading, unavailable and long-text states.

## Windows, panels and alerts

- Standalone windows, panels, popups and alerts share the widget-detail design language: `AppWindowChrome.configure`, `AppWindowShell` (or an existing detail surface), a 28 pt rounded border, a neutral dark surface, shared typography and an in-app close button. No classic title bar or traffic lights. Alerts use `AppThemedAlert`. System file pickers and permission dialogs are exempt.
- New windows can be dragged from the title, empty space and passive surfaces; with Option held, from anywhere (provided by `AppWindowChrome`). Text selection, editors, sliders and buttons keep their normal behaviour.
- After a window redesign, check the smallest and default sizes with long titles, empty and filled content, and verify closing, dragging and keyboard use. A passing build is not visual verification.

## Code health

- Prefer immutability, actors and `LockedValue`; do not add `nonisolated(unsafe)` mutable state. Blocking waits use `BlockingLatch` and only off the main actor and cooperative pool.
- File persistence goes through `AtomicFileWriter`/`PrivateFileWriter` (exclusive create, `0600`, fsync, atomic rename).
- `scripts/check_swift_quality.py` is a ratchet: counts of `@unchecked Sendable`, `nonisolated(unsafe)` and `DispatchSemaphore`, and the size of Swift files above 800 lines, may only decrease. Add a one-line justification next to every remaining `@unchecked Sendable`.
- Core, WidgetFoundation and WidgetRuntime build with `-warnings-as-errors`.

## Web, release and secrets

- The public site is `https://macmaxxing.appnor.io/`; improve it in place rather than creating a new site.
- Releases are built, notarized and published locally by the maintainer. Signing keys, catalog keys, Sparkle private keys and release environment files are never committed.
