@testable import MacMaxxingApp
import MacMaxxingCore

/// The preferences the removed built-in widgets started with; tests of services that still take
/// `WidgetPreferences` (video download, clipboard capture) use them as their baseline.
enum LegacyTestDefaults {
    static var videoDownloader: WidgetPreferences {
        WidgetPreferences(
            maximumRows: 5,
            integerOptions: [VideoDownloaderWidgetPreferences.maximumHeightKey: VideoDownloaderWidgetPreferences.defaultMaximumHeight],
            textOptions: [VideoDownloaderWidgetPreferences.formatKey: VideoDownloaderWidgetPreferences.defaultFormat.rawValue]
        )
    }

    static var clipboardHistory: WidgetPreferences { ClipboardHistoryStore.defaultPreferences }
}
