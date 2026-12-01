# Productivity tools

The implementation is independent MacMaxxing code. No Vorssaint source code or assets were copied. The reference repository was used to discuss feature requirements; the audio implementation uses Apple's Core Audio process-tap API and local SDK declarations.

## Entry points

- Control–Option–Space opens Commands. The status-item context menu also has Search commands. If another app owns that shortcut, the menu remains available.
- Commands searches current dashboard widgets, actions, and clipboard history. Up/Down selects a result, Return runs it, Escape closes it. Widget results open their existing detail panel.
- Screenshot context menus (dashboard detail and floating shelf) offer text/QR reading. Commands additionally offers area capture and a native color sampler that copies HEX.
- Clipboard history offers Copy clean link. Commands also cleans the current clipboard link. Known tracking query parameters are removed; recognized signed URLs are preserved.
- General widget settings and the right-click widget settings use the same ProductivityPreferenceFields and WidgetPreferences keys for Awake rules and clipboard privacy/retention. Reset uses the existing widget defaults.
- Application audio opens from Commands. Volume, mute and per-app output selection apply to the current session. Restore all audio removes all taps.

## Behavior and compatibility

- Text/QR recognition uses Vision on device. Interactive screen selection requires Screen Recording permission. Temporary captures are removed after recognition or cancellation. QR links are never opened automatically.
- Awake rules match AC power, an external display, or selected running apps. Any enabled matching condition is sufficient. Manual sessions are not ended when automatic conditions disappear. A manual stop suppresses restarting until conditions clear. Low battery protection remains in effect. No automation timer is installed without enabled rules.
- Clipboard retention supports off, 1 hour, 24 hours and 7 days. Expired persisted entries and their payloads are removed. Excluded applications are tracked between polls to avoid capturing a copy immediately after switching away. This deliberately errs toward omitting a copy if an excluded app was active in that interval.
- Audio requires macOS 14.4+. It captures the selected processes' output to the system-default device. The initial implementation supports matching 32-bit float stereo source/output formats and sample rates. Unsupported formats stay on normal output with a visible explanation. It does not change device sample rates, record audio files, or boost volume above 100%.
- Default-device changes, output format changes, process changes or stalled callbacks release the affected audio routing. Devices with special formats, app-managed audio routes and sleep/wake across all hardware still need broader device QA.
- New user-facing strings and the audio permission prompt are provided in Turkish and English. Other language catalogs still require translations for the new keys; the localization checker reports warnings for them.

## Verification

- Full suite: 502 tests, one existing skipped test, zero failures.
- Focused productivity suite after the final audio compatibility guard: 14 tests, zero failures.
- Tests cover real Vision OCR/QR on generated images, persisted clipboard retention, excluded-app switching, Awake session ownership/suppression, tracking-link preservation, and interleaved/planar stereo gain and mute.
- Native window renders cover command search, empty audio, and the shared settings fields at constrained widths. Command search and audio windows were also inspected in the running debug app.
- Live check: command shortcut, filtering and Return execution opened Application audio. A Safari audio process remained controlled at 90% after selecting the native device tap format, and Restore all audio returned it to 100%. This confirms the running stream/control path, not a listening-quality or every-device certification.
- Localization coverage: zero unwrapped UI literals. Catalog validation: zero errors, pending translation warnings.
