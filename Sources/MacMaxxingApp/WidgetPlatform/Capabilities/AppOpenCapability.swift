import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `app.open` — hands links, System Settings panes and files to the system. It needs no consent
/// category because it can only open what is safe to open, and every method runs only while a
/// user action is handled (a background timer cannot open anything).
///
/// Methods (all return `null`):
/// - `openURL({url})`: `http`, `https` and `mailto` only; `file:`, `javascript:` and every other
///   scheme are rejected.
/// - `openSystemSettings({pane})`: `pane` from a fixed list (`allowedPanes`).
/// - `reveal({handle})` / `quickLook({handle})`: a file content handle the calling instance may
///   resolve; the file is shown in Finder or in Quick Look.
final class AppOpenCapability: WidgetCapability {
    static let name = "app.open"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let userActionMethods: Set<String> = ["openURL", "openSystemSettings", "reveal", "quickLook"]

    static let allowedSchemes: Set<String> = ["http", "https", "mailto"]

    /// Pane name → System Settings URL.
    static let panes: [String: String] = [
        "sound": "x-apple.systempreferences:com.apple.Sound-Settings.extension",
        "privacy": "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
        "timeMachine": "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension",
        "bluetooth": "x-apple.systempreferences:com.apple.BluetoothSettings",
        "notifications": "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
        "general": "x-apple.systempreferences:com.apple.systempreferences.GeneralSettings"
    ]
    static var allowedPanes: Set<String> { Set(panes.keys) }

    typealias Opener = @Sendable @MainActor (URL) -> Void
    /// Resolves a content handle on behalf of an instance (nil: unknown or not the caller's).
    typealias FileResolver = @Sendable @MainActor (String, WidgetInstanceID?) -> URL?

    private let open: Opener
    private let resolveFile: FileResolver
    private let reveal: Opener
    private let quickLook: Opener

    init(
        open: @escaping Opener = AppOpenCapability.liveOpen,
        resolveFile: @escaping FileResolver,
        reveal: @escaping Opener = AppOpenCapability.liveReveal,
        quickLook: @escaping Opener = AppOpenCapability.liveQuickLook
    ) {
        self.open = open
        self.resolveFile = resolveFile
        self.reveal = reveal
        self.quickLook = quickLook
    }

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        try await handle(method: method, arguments: arguments, from: nil)
    }

    func invoke(method: String, arguments: JSONValue, from instance: WidgetInstanceID) async throws -> JSONValue {
        try await handle(method: method, arguments: arguments, from: instance)
    }

    private func handle(method: String, arguments: JSONValue, from instance: WidgetInstanceID?) async throws -> JSONValue {
        switch method {
        case "openURL":
            let url = try Self.validatedURL(arguments["url"]?.stringValue)
            let open = open
            await MainActor.run { open(url) }
        case "openSystemSettings":
            guard let pane = arguments["pane"]?.stringValue, let url = Self.settingsURL(forPane: pane) else {
                throw AppOpenCapabilityError.unknownPane
            }
            let open = open
            await MainActor.run { open(url) }
        case "reveal", "quickLook":
            guard let handle = arguments["handle"]?.stringValue else { throw AppOpenCapabilityError.unknownHandle }
            let resolveFile = resolveFile
            let action = method == "reveal" ? reveal : quickLook
            let found = await MainActor.run { () -> Bool in
                guard let url = resolveFile(handle, instance) else { return false }
                action(url)
                return true
            }
            guard found else { throw AppOpenCapabilityError.unknownHandle }
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
        return .null
    }

    /// `http`, `https` and `mailto` URLs only (http(s) must name a host).
    static func validatedURL(_ text: String?) throws -> URL {
        guard let text, let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(), allowedSchemes.contains(scheme) else {
            throw AppOpenCapabilityError.disallowedURL
        }
        if scheme != "mailto", url.host?.isEmpty != false { throw AppOpenCapabilityError.disallowedURL }
        return url
    }

    static func settingsURL(forPane pane: String) -> URL? {
        panes[pane].flatMap(URL.init(string:))
    }

    // MARK: Live system actions

    static let liveOpen: Opener = { url in NSWorkspace.shared.open(url) }

    static let liveReveal: Opener = { url in NSWorkspace.shared.activateFileViewerSelecting([url]) }

    /// Quick Look through `qlmanage`, which shows the same panel without the app owning a
    /// preview-panel data source.
    static let liveQuickLook: Opener = { url in
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        process.arguments = ["-p", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}

enum AppOpenCapabilityError: Error, Equatable, LocalizedError {
    case disallowedURL
    case unknownPane
    case unknownHandle

    var errorDescription: String? {
        switch self {
        case .disallowedURL: "Only http, https and mailto links can be opened"
        case .unknownPane: "Unknown System Settings pane"
        case .unknownHandle: "Unknown file handle"
        }
    }
}
