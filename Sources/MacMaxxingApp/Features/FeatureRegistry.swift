import Foundation

@MainActor
enum FeatureRegistry {
    static func makeAll() -> [any AppFeature] {
        // One feature per line, each line ending with a comma. Do not reorder or reformat:
        // this file is merged with git's union driver.
        let all: [any AppFeature] = [
            WindowSnapFeature(),
            FloatingShelfFeature(),
            FinderServiceFeature(),
            AgentApprovalsFeature(),
            QuickEntryFeature(),
            PaletteFilesFeature(),
            PaletteAppsFeature(),
            PaletteEmojiFeature(),
            MCPServerFeature(),
            ScreenRecorderFeature(),
            SelectionBarFeature(),
            ActionRingFeature(),
            MenuBarCenterFeature(),
            MenuBarOrganizerFeature(),
            DictationFeature(),
            XcodeBuildsFeature(),
            QuickTerminalFeature(),
            ElementCaptureFeature(),
            CallControlsFeature(),
            AppUninstallerFeature(),
            NotchNotificationsFeature(),
            LocalNetworkSendFeature(),
            BrowserDownloadsFeature(),
            ShelfOCRFeature(),
        ]
        return all
    }
}
