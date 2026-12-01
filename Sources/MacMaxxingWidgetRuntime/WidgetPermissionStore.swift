import Foundation
import MacMaxxingCore

public struct WidgetPackageGrant: Codable, Equatable, Sendable {
    public var packageID: WidgetPackageID
    public var version: String
    public var capabilities: Set<String>
    public var networkHosts: Set<String>
    public var grantedAt: Date

    public init(
        packageID: WidgetPackageID,
        version: String,
        capabilities: Set<String>,
        networkHosts: Set<String>,
        grantedAt: Date
    ) {
        self.packageID = packageID
        self.version = version
        self.capabilities = capabilities
        self.networkHosts = networkHosts
        self.grantedAt = grantedAt
    }
}

/// Persists per-package user grants as JSON under `widgetPackageGrants`.
public final class WidgetPermissionStore: @unchecked Sendable {
    static let defaultsKey = "widgetPackageGrants"

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func grant(for id: WidgetPackageID) -> WidgetPackageGrant? {
        lock.lock(); defer { lock.unlock() }
        return load()[id.rawValue]
    }

    public func save(_ grant: WidgetPackageGrant) {
        lock.lock(); defer { lock.unlock() }
        var all = load()
        all[grant.packageID.rawValue] = grant
        store(all)
    }

    public func revoke(_ id: WidgetPackageID) {
        lock.lock(); defer { lock.unlock() }
        var all = load()
        all[id.rawValue] = nil
        store(all)
    }

    /// What the manifest asks for that the user has not granted yet.
    public func newRequests(in manifest: WidgetPackageV2Manifest) -> (capabilities: Set<String>, hosts: Set<String>) {
        let granted = grant(for: manifest.id)
        return (
            Set(manifest.capabilities.map(\.name)).subtracting(granted?.capabilities ?? []),
            Set(manifest.allowedNetworkHosts).subtracting(granted?.networkHosts ?? [])
        )
    }

    private func load() -> [String: WidgetPackageGrant] {
        guard let data = defaults.data(forKey: Self.defaultsKey),
              let decoded = try? JSONDecoder().decode([String: WidgetPackageGrant].self, from: data) else { return [:] }
        return decoded
    }

    private func store(_ grants: [String: WidgetPackageGrant]) {
        guard let data = try? JSONEncoder().encode(grants) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
