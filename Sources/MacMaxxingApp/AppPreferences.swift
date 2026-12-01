import Foundation
import MacMaxxingCore

@MainActor
enum AppPreferences {
    static let domain = "com.local.MacMaxxing"

    static let shared: UserDefaults = {
        // In the shipped app `domain` is the bundle identifier, and `UserDefaults(suiteName:)`
        // returns nil for it: the standard defaults are that same domain. Both paths must get
        // the legacy migration and the first-launch profile; a bare `return .standard` here
        // skipped the profile on every real install.
        let defaults = UserDefaults(suiteName: domain) ?? .standard
        migrateLegacyCommandLinePreferencesIfNeeded(into: defaults)
        FirstLaunchPreferences.applyIfNeeded(to: defaults, domain: domain)
        return defaults
    }()

    private static func migrateLegacyCommandLinePreferencesIfNeeded(into defaults: UserDefaults) {
        guard defaults.object(forKey: "visibleWidgets") == nil,
              let legacyPreferences = UserDefaults.standard.persistentDomain(forName: "MacMaxxing"),
              legacyPreferences["visibleWidgets"] != nil else {
            return
        }

        for (key, value) in legacyPreferences {
            defaults.set(value, forKey: key)
        }
    }
}
