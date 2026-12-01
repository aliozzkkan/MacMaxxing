import Foundation

/// What the Network Guard system extension does with one app's traffic.
///
/// Apps are keyed by `NetworkAppIdentity.id`: the bundle id of the outermost `.app` the process
/// runs from, or the process name when it runs from no app bundle.
public struct NetworkGuardRule: Codable, Equatable, Sendable {
    /// New connections of the app are dropped.
    public var blocked: Bool
    /// Download and upload are each held to this many KiB per second; `nil` means no limit.
    public var limitKBps: Int?

    public init(blocked: Bool = false, limitKBps: Int? = nil) {
        self.blocked = blocked
        self.limitKBps = limitKBps
    }

    /// A rule that changes nothing; such rules are dropped from `NetworkGuardRules`.
    public var isEmpty: Bool { !blocked && limitKBps == nil }
}

/// Every app rule, as the host stores it and sends it to the extension.
public struct NetworkGuardRules: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    /// The smallest and largest limits the host accepts, in KiB per second.
    public static let limitRange = 16...1_048_576

    public var version: Int
    public var apps: [String: NetworkGuardRule]

    public init(apps: [String: NetworkGuardRule] = [:]) {
        self.version = Self.currentVersion
        self.apps = apps.filter { !$0.value.isEmpty }
    }

    public func rule(for id: String) -> NetworkGuardRule {
        apps[id] ?? NetworkGuardRule()
    }

    public mutating func set(_ rule: NetworkGuardRule, for id: String) {
        apps[id] = rule.isEmpty ? nil : rule
    }

    public var blockedCount: Int { apps.values.filter(\.blocked).count }
    public var limitedCount: Int { apps.values.filter { $0.limitKBps != nil }.count }
    /// True when some app has a limit, so the transparent proxy has work to do.
    public var needsProxy: Bool { limitedCount > 0 }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> NetworkGuardRules {
        let rules = try JSONDecoder().decode(NetworkGuardRules.self, from: data)
        return NetworkGuardRules(apps: rules.apps)
    }
}
