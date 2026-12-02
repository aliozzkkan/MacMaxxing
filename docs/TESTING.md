# Testing

How MacMaxxing is tested, and in particular how UI is verified without pixel-perfect snapshots.

## Running tests

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer   # if xcode-select points to the CLT
swift test --filter MacMaxxingCoreTests                             # one target
swift test --filter AtomicFileWriterTests                           # one class
swift test --filter AtomicFileWriterTests/testReplaceFileSwapsContentsAndLeavesNoTemporary
python3 -m unittest discover -s scripts/tests                       # Python helper tests
python3 scripts/cleanup_swift_generated_sources.py                  # after any direct swift build/test
```

Run only the tests related to your change locally; CI runs everything. The full suite is slow.

## Test layers

| Layer | Where | What it protects |
| --- | --- | --- |
| Pure logic | `MacMaxxingCoreTests` | Settings sanitising, layout math, parsers, package validation, migrations, file helpers. Prefer this layer: no AppKit, fast. |
| Widget components | `MacMaxxingWidgetsTests` | `MacMaxxingWidgetFoundation` components and view recipes, including render tests. |
| Runtime and tooling | `MacMaxxingWidgetRuntimeTests`, `MacMaxxingWidgetToolingTests` | JavaScript sandbox limits, permissions, packaging and validation. |
| App | `MacMaxxingAppTests` | Controllers, stores, readers with injected fakes, and render tests of real panels. |
| Scripts | `scripts/tests` | Release helpers, localization checks, public export rules, the quality ratchet. |

Test hygiene:

- Preferences: use `InMemoryTestDefaults(suiteName: UUID().uuidString)`, never `UserDefaults.standard` or a real suite. If a test must touch disk, use an isolated temporary directory and remove it in `tearDown`; verify no `.plist` is left behind.
- Inject clocks, runners and file locations instead of reading the real system.
- Do not depend on the user's Calendar, Reminders, clipboard or network.

## Render tests (non-pixel UI tests)

UI regressions are caught by rendering the real SwiftUI view into an `NSBitmapImageRep` at the **real size** and asserting on *properties of the pixels*, not on a stored reference image. There are no golden screenshots to update, no per-OS anti-aliasing diffs, and no binary files in the repository.

The pipeline (see `Tests/MacMaxxingWidgetsTests/RenderTestSupport.swift`):

1. Build the view and host it in an `NSHostingView` with the exact frame. For widgets use `renderTestDashboardFrameSize(for:)`, which derives the tile size from `NotchPanelLayout` for each `AppWidgetSize`; never substitute a larger "representative" square, because that hides overflow.
2. `renderTestBitmap(_:size:scale:)` lays the view out and draws it with `cacheDisplay`.
3. Assert on the bitmap with helpers such as `renderTestForegroundPixelCount` (is anything drawn in a region?) and the safe-inset band check (is any foreground pixel closer to the edge than `WidgetSurfaceMetrics.safeContentInset(for:)`?).

Typical assertions:

- **No overflow or clipping**: no foreground pixels in the outer band; content ends inside the card.
- **Balanced use of space**: both halves or all quadrants contain content; no large empty corner.
- **Legibility**: text exists in the expected area at every supported size (including `2x3` and `2x4`), in empty, loading, unavailable and long-text states.
- **Surface rules**: the card background comes only from the shared widget colour; alpha at the centre is opaque/transparent as configured.
- **Window chrome**: shared window shells render the same rounded border, close button and drag regions.

When you add or change a widget or window:

1. Render every size the widget supports at its real `NotchPanelLayout` size, plus the detail popup at the real popup height and narrowest width.
2. Cover filled, loading, unavailable and long-text states.
3. Add or extend a render test so the guarantee survives future edits.
4. Still look at the real app once: a render test proves geometry rules, not taste.

Set `MACMAXXING_TELEPROMPTER_QA_PATH` (see `scripts/release_check.sh`) or similar `*_QA_PATH` variables to dump the rendered PNG of a test for human review. Such images are local artefacts (`.qa/`), not committed.

## Platform notes

- Render tests need a window server session (a normal macOS CI runner or a logged-in desktop).
- Glass and refraction effects depend on real window capture, so they are verified manually against a real window; render tests assert only the geometry and opacity contracts around them.
