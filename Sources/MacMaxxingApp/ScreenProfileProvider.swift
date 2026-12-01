import AppKit
import MacMaxxingCore

@MainActor
enum ScreenProfileProvider {
    static func profile(for screen: NSScreen?) -> ScreenProfile {
        let screen = screen ?? NSScreen.main
        return ScreenProfile(
            name: screen?.localizedName ?? L10n.tr("Unknown Display"),
            width: Double(screen?.frame.width ?? 0),
            height: Double(screen?.frame.height ?? 0),
            topSafeAreaInset: Double(screen.flatMap { IslandScreenResolver.notchMetrics(for: $0)?.height } ?? 0)
        )
    }
}
