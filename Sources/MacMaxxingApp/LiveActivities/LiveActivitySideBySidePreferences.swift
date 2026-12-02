import Foundation
import MacMaxxingCore

/// "İki aktiviteyi yan yana göster" anahtarı. Enjekte edilebilir `UserDefaults` ile test edilir;
/// varsayılan açıktır.
struct LiveActivitySideBySidePreferences: @unchecked Sendable {
    static let key = "liveActivitiesSideBySide"
    static var shared: LiveActivitySideBySidePreferences { LiveActivitySideBySidePreferences(defaults: .standard) }

    let defaults: UserDefaults

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.key) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.key) }
    }
}
