import Combine
import Foundation
import MacMaxxingCore

/// Language is an application preference, independent of individual dashboard pages.
@MainActor
final class AppLanguageStore: ObservableObject {
    static let shared = AppLanguageStore()
    static let preferenceKey = "appLanguage"
    @Published private(set) var selection: String
    var onChange: (() -> Void)?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
        let saved = defaults.string(forKey: Self.preferenceKey) ?? "system"
        selection = L10n.availableLanguages.contains(saved) ? saved : "system"
        L10n.setLanguageOverride(selection == "system" ? nil : selection)
    }

    func select(_ language: String) {
        let value = L10n.availableLanguages.contains(language) ? language : "system"
        guard value != selection else { return }
        L10n.setLanguageOverride(value == "system" ? nil : value)
        defaults.set(value, forKey: Self.preferenceKey)
        selection = value
        onChange?()
    }

    static func displayName(for language: String) -> String {
        Locale(identifier: language).localizedString(forIdentifier: language) ?? language
    }
}
