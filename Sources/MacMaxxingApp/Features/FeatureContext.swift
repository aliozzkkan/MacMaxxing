import AppKit
import Foundation
import MacMaxxingCore

/// Everything a feature may use from the host. Closures keep features independent of `AppDelegate`.
struct FeatureContext {
    var defaults: UserDefaults
    var liveActivities: LiveActivityCenter
    var hotkeys: GlobalHotkeyCenter
    var openIsland: (IslandTab?) -> Void
    var addFilesToShelf: ([URL]) -> Void
    var addTextToShelf: (String) -> Void
    var showSettings: () -> Void
    var showCommandPalette: () -> Void
    /// Read access for the MCP server; the defaults are empty so tests never touch real data.
    var systemHealthSnapshot: () async -> OfficialWidgetSnapshot = { OfficialWidgetSnapshot(primaryText: "") }
    var shelfItems: () -> [FileShelfItem] = { [] }
    var clipboardHistory: () -> ClipboardHistorySnapshot = { ClipboardHistorySnapshot(items: []) }
    var clipboardText: (String) -> String? = { _ in nil }
    /// Pauses clipboard-history capture for the given seconds (used while a feature borrows the pasteboard).
    var pauseClipboardCapture: (TimeInterval) -> Void = { _ in }
    var allPaletteCommands: () -> [PaletteCommand] = { [] }
    var powerMetrics: () -> PowerMetrics?
    var setStayAwake: (Bool) -> Void
    var dashboardAppearance: () -> DashboardAppearance
    var statusItemFrame: () -> NSRect?

    /// No-op host for tests.
    @MainActor
    static func testing(defaults: UserDefaults) -> FeatureContext {
        FeatureContext(defaults: defaults,
                       liveActivities: LiveActivityCenter(),
                       hotkeys: GlobalHotkeyCenter(registrar: NoopHotkeyRegistrar()),
                       openIsland: { _ in }, addFilesToShelf: { _ in }, addTextToShelf: { _ in },
                       showSettings: {}, showCommandPalette: {},
                       powerMetrics: { nil },
                       setStayAwake: { _ in },
                       dashboardAppearance: { .default },
                       statusItemFrame: { nil })
    }
}
