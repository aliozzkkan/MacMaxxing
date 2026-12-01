import Foundation
import MacMaxxingWidgetRuntime

/// The capabilities of phase 2, family 2 (clipboard, screenshots, media, file shelf), kept
/// together so the app delegate holds one reference. Each one wraps a service that stays in the
/// host; the host features listed per capability hold it running without any placed widget.
@MainActor
final class FamilyTwoCapabilities {
    /// Host feature held by the command palette (clipboard history capture).
    static let commandPaletteFeature = "commandPalette"
    /// Host feature held while the floating screenshot shelf is enabled.
    static let screenshotShelfFeature = "screenshotShelf"
    /// Host feature held while the persistent media player is kept visible.
    static let persistentPlayerFeature = "persistentPlayer"
    /// Host feature held for drops on the top bar and the panel (file shelf).
    static let topBarDropFeature = "topBarDrop"

    let clipboard: ClipboardHistoryCapability
    let screenshots: ScreenshotsHistoryCapability
    let media: MediaNowPlayingCapability
    let files: FilesShelfCapability

    init(
        clipboard: ClipboardHistoryCapability,
        screenshots: ScreenshotsHistoryCapability,
        media: MediaNowPlayingCapability,
        files: FilesShelfCapability
    ) {
        self.clipboard = clipboard
        self.screenshots = screenshots
        self.media = media
        self.files = files
    }

    var all: [any WidgetCapability] {
        [clipboard, screenshots, media, files]
    }
}
