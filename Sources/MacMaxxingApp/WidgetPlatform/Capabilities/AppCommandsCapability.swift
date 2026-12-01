import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// What the host does for the five command tiles (the closures the dashboard canvas used to
/// pick per widget kind). The app implements it; tests use a recorder.
protocol AppCommandHandling: Sendable {
    @MainActor func refresh()
    @MainActor func openPermissions()
    @MainActor func openWidgetLibrary()
    @MainActor func openSettings()
    @MainActor func quit()
}

/// The app's implementation: one closure per command.
struct AppCommandClosures: AppCommandHandling {
    let onRefresh: @MainActor @Sendable () -> Void
    let onOpenPermissions: @MainActor @Sendable () -> Void
    let onOpenWidgetLibrary: @MainActor @Sendable () -> Void
    let onOpenSettings: @MainActor @Sendable () -> Void
    let onQuit: @MainActor @Sendable () -> Void

    @MainActor func refresh() { onRefresh() }
    @MainActor func openPermissions() { onOpenPermissions() }
    @MainActor func openWidgetLibrary() { onOpenWidgetLibrary() }
    @MainActor func openSettings() { onOpenSettings() }
    @MainActor func quit() { onQuit() }
}

/// `app.commands` — the app's own commands as capability methods. A command tile is a button
/// card whose script calls one method; the capability draws nothing.
///
/// Methods (all return `null`): `refresh` (host refresh, then every running instance is told to
/// refresh at once), `openPermissions`, `openWidgetLibrary`, `openSettings`, and `quit`
/// (terminates the app without confirmation, as the old quit tile did).
/// `quit` and the `open…` commands (windows, focus) only run while a user action is handled, so a timer can
/// never close the app or steal focus.
final class AppCommandsCapability: WidgetCapability {
    static let name = "app.commands"
    static let version = 1
    static let permission: WidgetPackageCapability? = .appControl
    static let userActionMethods: Set<String> = ["quit", "openSettings", "openWidgetLibrary", "openPermissions"]

    private let handler: any AppCommandHandling
    private let notifyInstances: @MainActor @Sendable () -> Void

    /// `notifyInstances` tells every running package instance the data was refreshed
    /// (the host's `notifyVisible` to each script).
    init(handler: any AppCommandHandling, notifyInstances: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
        self.notifyInstances = notifyInstances
    }

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        let handler = handler
        let notifyInstances = notifyInstances
        switch method {
        case "refresh":
            await MainActor.run {
                handler.refresh()
                notifyInstances()
            }
        case "openPermissions":
            await MainActor.run { handler.openPermissions() }
        case "openWidgetLibrary":
            await MainActor.run { handler.openWidgetLibrary() }
        case "openSettings":
            await MainActor.run { handler.openSettings() }
        case "quit":
            await MainActor.run { handler.quit() }
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
        return .null
    }
}
