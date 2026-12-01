import CryptoKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import os

// Support types for PackageWidgetHost: network, per-instance storage, the runtime bridge, and
// the locale, accent, settings and status rules both settings surfaces share.

/// Network access for package widgets. Only called after the host or runtime checked the
/// request is `https` to a declared host. `allowedHosts` are the approved hosts: a redirect may
/// only go to one of them (https, default port), never anywhere else.
protocol PackageWidgetNetwork: Sendable {
    func fetch(_ request: WidgetFetchRequest, allowedHosts: [String]) async throws -> WidgetFetchResponse
}

struct URLSessionPackageWidgetNetwork: PackageWidgetNetwork {
    static let maximumResponseBytes = 1_048_576

    /// Tests swap in a session configuration with a stub protocol.
    var configuration: @Sendable () -> URLSessionConfiguration = { .ephemeral }

    func fetch(_ request: WidgetFetchRequest, allowedHosts: [String]) async throws -> WidgetFetchResponse {
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method
        for (key, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: key) }
        urlRequest.httpBody = request.body.map { Data($0.utf8) }
        let response = try await BoundedHTTPReader.read(
            urlRequest,
            maximumBytes: Self.maximumResponseBytes,
            timeout: 15,
            requireSuccess: false,
            redirectPolicy: .httpsHosts(Set(allowedHosts)),
            configuration: configuration()
        )
        return WidgetFetchResponse(
            status: response.response.statusCode,
            body: String(decoding: response.data, as: UTF8.self)
        )
    }
}

/// Per-instance `storage` for package scripts: one small JSON file per instance.
///
/// Writes are coalesced: the latest value stays in memory (reads return it) and reaches the disk at most
/// once per `writeInterval` per instance. The first write after a quiet period is immediate; later ones
/// within the interval collapse into one trailing write. Files go through `PrivateFileWriter` (0600 in a
/// 0700 folder). `flush(for:)` / `flushAll()` write pending values (instance stop, app termination).
final class PackageWidgetStorage: @unchecked Sendable {
    static let defaultWriteInterval: TimeInterval = 2

    let directory: URL
    private let writeInterval: TimeInterval
    private let now: @Sendable () -> Date
    /// Every disk operation runs here, in order, so a trailing write never overtakes a delete.
    private let writeQueue = DispatchQueue(label: "package-widget-storage.write", qos: .utility)
    private let state = OSAllocatedUnfairLock(initialState: [String: Entry]())

    private struct Entry {
        var url: URL
        /// The latest saved value while it is newer than the file.
        var value: JSONValue?
        var dirty = false
        var lastWrite: Date?
        var timerScheduled = false
    }

    private enum Plan {
        case writeNow
        case schedule(TimeInterval)
        case nothing
    }

    init(
        directory: URL,
        writeInterval: TimeInterval = PackageWidgetStorage.defaultWriteInterval,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.directory = directory
        self.writeInterval = writeInterval
        self.now = now
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("WidgetStorage", isDirectory: true)
    }

    func load(for instance: WidgetInstanceID) -> JSONValue {
        let name = fileName(for: instance)
        let pending: JSONValue? = state.withLock { entries in entries[name]?.value }
        if let pending { return pending }
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? BoundedFileReader.read(url, maximumBytes: WidgetRuntimeLimits.default.maximumStorageBytes + 1_024),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return .null }
        return value
    }

    func save(_ value: JSONValue, for instance: WidgetInstanceID) throws {
        let name = fileName(for: instance)
        let url = directory.appendingPathComponent(name)
        if value == .null {
            // Deleting is immediate and drops anything still waiting to be written.
            state.withLock { entries in entries[name] = nil }
            writeQueue.sync { try? FileManager.default.removeItem(at: url) }
            return
        }
        let interval = writeInterval
        let current = now()
        let plan: Plan = state.withLock { entries in
            var entry = entries[name] ?? Entry(url: url)
            entry.value = value
            entry.dirty = true
            var result = Plan.nothing
            if let last = entry.lastWrite, current.timeIntervalSince(last) >= 0, current.timeIntervalSince(last) < interval {
                if !entry.timerScheduled {
                    entry.timerScheduled = true
                    result = .schedule(max(0, interval - current.timeIntervalSince(last)))
                }
            } else {
                result = .writeNow
            }
            entries[name] = entry
            return result
        }
        switch plan {
        case .writeNow:
            try writeQueue.sync { try write(name, fromTimer: false) }
        case .schedule(let delay):
            writeQueue.asyncAfter(deadline: .now() + delay) { [self] in try? write(name, fromTimer: true) }
        case .nothing:
            break
        }
    }

    /// Writes the instance's pending value (if any) without blocking the caller.
    func flush(for instance: WidgetInstanceID) {
        let name = fileName(for: instance)
        writeQueue.async { [self] in try? write(name, fromTimer: false) }
    }

    /// Writes every pending value and returns once they are on disk (application termination).
    func flushAll() {
        writeQueue.sync {
            let names: [String] = state.withLock { entries in
                entries.compactMap { $0.value.dirty ? $0.key : nil }
            }
            for name in names { try? write(name, fromTimer: false) }
        }
    }

    /// Runs on `writeQueue`.
    private func write(_ name: String, fromTimer: Bool) throws {
        let pending: (url: URL, value: JSONValue)? = state.withLock { entries in
            guard var entry = entries[name] else { return nil }
            if fromTimer { entry.timerScheduled = false }
            var result: (url: URL, value: JSONValue)?
            if entry.dirty, let value = entry.value {
                entry.dirty = false
                entry.lastWrite = now()
                result = (entry.url, value)
            }
            entries[name] = entry
            return result
        }
        guard let pending else { return }
        do {
            try PrivateFileWriter.write(JSONEncoder().encode(pending.value), to: pending.url)
        } catch {
            state.withLock { entries in entries[name]?.dirty = true }
            throw error
        }
        // The file now holds the value: later reads can come from disk, unless a newer save arrived meanwhile.
        state.withLock { entries in
            if entries[name]?.dirty == false { entries[name]?.value = nil }
        }
    }

    private func fileName(for instance: WidgetInstanceID) -> String {
        // The storage key holds a UUID and a package id; hashing keeps the file name safe.
        let digest = SHA256.hash(data: Data(instance.storageKey.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(digest).json"
    }
}

/// The bridge one runtime gets: capability calls go through the registry (declared + granted),
/// fetches through the host network, storage through the per-instance file.
final class PackageWidgetBridge: WidgetHostBridge {
    private let instance: WidgetInstanceID
    private let registry: WidgetCapabilityRegistry
    private let network: any PackageWidgetNetwork
    private let storage: PackageWidgetStorage
    private let approvedHosts: @Sendable () -> [String]

    /// `approvedHosts` is read on every fetch: the declared hosts the user has granted so far.
    init(
        instance: WidgetInstanceID,
        registry: WidgetCapabilityRegistry,
        network: any PackageWidgetNetwork,
        storage: PackageWidgetStorage,
        approvedHosts: @escaping @Sendable () -> [String]
    ) {
        self.instance = instance
        self.registry = registry
        self.network = network
        self.storage = storage
        self.approvedHosts = approvedHosts
    }

    func callCapability(_ name: String, method: String, arguments: JSONValue, userInitiated: Bool) async throws -> JSONValue {
        // Checked before acquiring: a rejected background call must not start the capability.
        if !userInitiated, await registry.requiresUserAction(name, method: method) {
            throw WidgetCapabilityError.requiresUserAction
        }
        // Acquiring twice counts once; the instance releases everything when it is unbound.
        try await registry.acquire(name, for: instance)
        return try await registry.invoke(name, method: method, arguments: arguments, from: instance, userInitiated: userInitiated)
    }

    func fetch(_ request: WidgetFetchRequest) async throws -> WidgetFetchResponse {
        // Account linking does not exist in phase 1; never send such a request unauthenticated.
        guard request.account == nil else { throw PackageWidgetHostError.accountFetchUnsupported }
        // The runtime already limits fetches to declared hosts; the host also requires the user's
        // grant, so a package never reaches a domain the consent screen did not show.
        let hosts = approvedHosts()
        try PackageWidgetHost.checkRequest(request.url, allowedHosts: hosts)
        return try await network.fetch(request, allowedHosts: hosts)
    }

    func loadStorage() -> JSONValue {
        storage.load(for: instance)
    }

    func saveStorage(_ value: JSONValue) throws {
        try storage.save(value, for: instance)
    }
}

enum PackageWidgetLocale {
    /// `locales[language]`, then the language without region/script parts, then `en`.
    static func select(from locales: [String: [String: String]], languages: [String]) -> [String: String] {
        for language in languages {
            var parts = language.replacingOccurrences(of: "_", with: "-").split(separator: "-").map(String.init)
            while !parts.isEmpty {
                let candidate = parts.joined(separator: "-")
                if let match = locales.first(where: { $0.key.caseInsensitiveCompare(candidate) == .orderedSame }) {
                    return match.value
                }
                parts.removeLast()
            }
        }
        return locales["en"] ?? [:]
    }

    /// The app language (Settings override) or the system's preferred languages, like `L10n`.
    static var currentLanguages: [String] {
        L10n.languageOverride.map { [$0] } ?? Locale.preferredLanguages
    }

    /// Locale keys a package may set to translate its manifest title and summary.
    static let titleKey = "widget.title"
    static let summaryKey = "widget.summary"

    /// The manifest presentation with its title and summary in the selected language, when the
    /// package translates them; otherwise the manifest's own text.
    static func presentation(
        of envelope: WidgetPackageEnvelope,
        languages: [String] = PackageWidgetLocale.currentLanguages
    ) -> WidgetPackagePresentation {
        let base = envelope.manifest.presentation
        guard !envelope.locales.isEmpty else { return base }
        let locale = select(from: envelope.locales, languages: languages)
        func text(_ key: String, fallback: String) -> String {
            guard let value = locale[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return fallback }
            return value
        }
        return WidgetPackagePresentation(
            title: text(titleKey, fallback: base.title),
            summary: text(summaryKey, fallback: base.summary),
            category: base.category,
            systemImageName: base.systemImageName,
            defaultSize: base.defaultSize,
            allowedSizes: base.allowedSizes,
            accentHex: base.accentHex
        )
    }
}

/// The accent a package tile uses. A manifest `accentHex` that names one of the system colors
/// the host already uses selects that accent role; anything else (or none) follows the user's
/// action color. Packages never bring their own palette.
enum PackageWidgetAccent {
    private static let systemColors: [String: WidgetAccentRole] = [
        "34C759": .green, "30D158": .green,
        "FF9500": .orange, "FF9F0A": .orange,
        "AF52DE": .purple, "BF5AF2": .purple,
        "00C7BE": .mint, "63E6E2": .mint,
        "5856D6": .indigo, "5E5CE6": .indigo,
        "32ADE6": .cyan, "64D2FF": .cyan,
        "30B0C7": .teal, "40C8E0": .teal,
        "FF3B30": .red, "FF453A": .red,
        "007AFF": .blue, "0A84FF": .blue
    ]

    static func role(for presentation: WidgetPackagePresentation) -> WidgetAccentRole {
        guard let hex = presentation.accentHex.flatMap(AppColorValue.init(rawValue:)) else { return .action }
        return systemColors[hex.rawValue] ?? .action
    }
}

/// Settings rules shared by the right-click panel (through the host) and Settings → Widgets
/// (through its draft), so both surfaces resolve and write the same value the same way.
enum PackageWidgetSettings {
    static let actionPrefix = "setting:"

    /// Manifest defaults overlaid with the instance's stored values.
    static func resolved(manifest: WidgetPackageV2Manifest, stored: [String: JSONValue]?) -> [String: JSONValue] {
        manifest.defaultSettings.merging(stored ?? [:]) { _, stored in stored }
    }

    /// The setting key of a `setting:<key>` view action, or nil for any other action.
    static func key(fromAction action: String) -> String? {
        guard action.hasPrefix(actionPrefix) else { return nil }
        return String(action.dropFirst(actionPrefix.count))
    }

    /// Only keys declared in `defaultSettings` are stored, so a package cannot grow them without bound.
    static func accepts(_ key: String, manifest: WidgetPackageV2Manifest) -> Bool {
        manifest.defaultSettings[key] != nil
    }

    /// The stored values after a `setting:<key>` action, or nil when the action is not an
    /// accepted setting change.
    static func applying(
        action: String,
        payload: JSONValue,
        to stored: [String: JSONValue]?,
        manifest: WidgetPackageV2Manifest
    ) -> [String: JSONValue]? {
        guard let key = key(fromAction: action), accepts(key, manifest: manifest) else { return nil }
        var values = stored ?? [:]
        values[key] = payload
        return values
    }

    /// "Varsayılana dön" on a package instance: its package settings and its appearance
    /// preferences are both dropped, so one save writes both.
    static func resetting(
        _ instance: WidgetInstanceID,
        preferences: inout [DashboardWidgetID: WidgetPreferences],
        settings: inout [String: [String: JSONValue]]
    ) {
        preferences[instance.widget] = nil
        settings[instance.storageKey] = nil
    }

    /// `state` with `settings` replaced by `settings` (the view reads toggles from there).
    static func mirroring(_ settings: [String: JSONValue], into state: JSONValue?) -> JSONValue {
        var fields: [String: JSONValue] = [:]
        if case .object(let object)? = state { fields = object }
        fields["settings"] = .object(settings)
        return .object(fields)
    }
}

enum PackageWidgetStatusText {
    /// Maps internal runtime failure strings to card text. Unknown strings are script errors.
    static func cardText(forRuntimeFailure message: String) -> String {
        switch message {
        case "time limit exceeded", "cpu budget exceeded": return L10n.tr("Widget zamanında yanıt vermedi")
        case "state too large": return L10n.tr("Widget çok fazla veri üretti")
        case "storage too large": return L10n.tr("Widget depolama sınırını aştı")
        case "runtime unavailable": return L10n.tr("Widget bu Mac'te çalıştırılamıyor")
        default: return L10n.tr("Widget bir hata verdi")
        }
    }
}
