import Foundation

/// Shared by both widget settings entry points and runtime services.
public enum ProductivityPreferences {
    public static let awakePower = "automaticAwakePower"
    public static let awakeDisplay = "automaticAwakeDisplay"
    public static let awakeApps = "automaticAwakeApps"
    public static let ignoredClipboardApps = "ignoredClipboardApps"
    public static let clipboardRetention = "clipboardRetentionHours"
    public static let clipboardAutoClearMinutes = "clipboardAutoClearMinutes"
    public static let systemHealthAlerts = "systemHealthAlerts"

    public static func appIDs(_ text: String) -> Set<String> {
        Set(text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .map(String.init).filter { !$0.isEmpty })
    }

    public static func matchesAwake(_ preferences: WidgetPreferences, onPower: Bool,
                                   externalDisplay: Bool, runningApps: Set<String>) -> Bool {
        (preferences.boolean(awakePower, default: false) && onPower)
        || (preferences.boolean(awakeDisplay, default: false) && externalDisplay)
        || !appIDs(preferences.text(awakeApps, default: "")).isDisjoint(with: runningApps)
    }
}

/// Only explicitly recognized tracking fields are removed. Signed links remain intact.
public enum TrackingLinkCleaner {
    public static func clean(_ text: String) -> String? {
        guard !text.contains(where: { $0.isWhitespace }),
              var parts = URLComponents(string: text),
              ["https", "http"].contains(parts.scheme?.lowercased() ?? ""),
              parts.host != nil, let fields = parts.queryItems else { return nil }
        let names = Set(fields.map { $0.name.lowercased() })
        guard !names.contains(where: { $0.contains("signature") || $0 == "sig" || $0 == "token" || $0.hasPrefix("x-amz-") }) else { return nil }
        let removable: Set<String> = ["fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid"]
        let kept = fields.filter { !$0.name.lowercased().hasPrefix("utm_") && !removable.contains($0.name.lowercased()) }
        guard kept.count != fields.count else { return nil }
        parts.queryItems = kept.isEmpty ? nil : kept
        return parts.string
    }
}

public struct AwakeAutomationState: Equatable, Sendable {
    public enum Action: Equatable { case none, start, stop }
    public private(set) var ownsSession = false
    public private(set) var suppressed = false
    public init() {}
    public mutating func manualStart() { ownsSession = false }
    public mutating func stopped() { ownsSession = false; suppressed = true }
    public mutating func startedAutomatically(success: Bool) { ownsSession = success; suppressed = !success }
    public mutating func evaluate(matches: Bool, sessionActive: Bool, safeToStart: Bool) -> Action {
        if !matches {
            let stop = ownsSession
            ownsSession = false; suppressed = false
            return stop ? .stop : .none
        }
        if !safeToStart { return ownsSession ? .stop : .none }
        return !sessionActive && !suppressed ? .start : .none
    }
}
