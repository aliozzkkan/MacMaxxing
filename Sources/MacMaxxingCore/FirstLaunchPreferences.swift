import Foundation

/// A reviewed, data-free snapshot of the initial appearance and behavior.
/// Apply once before loading settings; never merge it into an existing installation.
/// Profile version 2: the dashboard holds only the seven bundled widget packages (`dashboardPagesV2`).
@MainActor
public enum FirstLaunchPreferences {
    public static func applyIfNeeded(to defaults: UserDefaults, domain: String) {
        let existing = defaults.persistentDomain(forName: domain) ?? [:]
        guard existing["firstLaunchProfileVersion"] == nil,
              existing["hasCompletedOnboarding"] == nil,
              !existing.keys.contains(where: { values[$0] != nil || $0.hasPrefix("widget.preference.") }) else {
            return
        }
        for (key, value) in values {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: "firstLaunchLoginSetupPending")
        defaults.set(2, forKey: "firstLaunchProfileVersion")
    }

    public static let values: [String: Any] = {
        guard let url = Bundle.module.url(forResource: "FirstLaunchPreferences", withExtension: "plist"),
              let data = try? Data(contentsOf: url),
              let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            preconditionFailure("Missing first-launch preferences resource")
        }
        return values
    }()
}
