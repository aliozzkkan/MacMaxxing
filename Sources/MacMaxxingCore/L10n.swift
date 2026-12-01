import Foundation

/// Shared localization for AppKit, SwiftUI and all widget modules.
/// Uses the app language when selected, otherwise the system preference.
public enum L10n {
    public static let sourceLanguage = "tr"
    public static let bundle: Bundle = {
        // SwiftPM's generated accessor searches the .app root. Our signed app
        // keeps resources in Contents/Resources, so prefer that portable path.
        if let url = Bundle.main.resourceURL?.appendingPathComponent("MacMaxxing_MacMaxxingCore.bundle"),
           let packaged = Bundle(url: url) {
            return packaged
        }
        return .module
    }()
    public static let availableLanguages = bundle.localizations.filter { $0 != "Base" }.sorted()

    private final class ResolutionCache: @unchecked Sendable {
        let lock = NSLock()
        var override: String?
        var preferences: [String] = []
        var selected: Bundle?
    }
    private static let cache = ResolutionCache()
    private static let sourceBundle = languageBundle(sourceLanguage, in: bundle)

    public static func setLanguageOverride(_ language: String?) {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        cache.override = language.flatMap { requested in
            availableLanguages.contains { $0.caseInsensitiveCompare(requested) == .orderedSame }
                ? requested : nil
        }
        cache.preferences = []
        cache.selected = nil
    }

    public static var languageOverride: String? {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        return cache.override
    }

    public static var currentLocale: Locale {
        languageOverride.map(Locale.init(identifier:)) ?? .current
    }

    private static func currentLocalized(_ key: String) -> String {
        cache.lock.lock()
        let preferences = cache.override.map { [$0] } ?? Locale.preferredLanguages
        if cache.selected == nil || cache.preferences != preferences {
            cache.preferences = preferences
            cache.selected = languageBundle(selectedLanguage(preferences, in: bundle), in: bundle)
        }
        let selected = cache.selected
        cache.lock.unlock()
        let fallback = sourceBundle?.localizedString(forKey: key, value: key, table: "Localizable") ?? key
        return selected?.localizedString(forKey: key, value: fallback, table: "Localizable") ?? fallback
    }

    public enum Key: String, CaseIterable, Sendable {
        case actionDetails
        case actionPaste
        case actionWidgetSettings
        case categoryMedia
        case categoryPlanning
        case categoryPower
        case categoryProductivity
        case categoryTools
        case settingsSectionAppearance
        case settingsSectionBehavior
        case settingsSectionGeneral
        case settingsSectionLogs
        case settingsSectionPanel
        case settingsSectionPermissions
        case settingsSectionUpdates
        case settingsSectionWidgets
        case settingsSubtitle
        case settingsTitle
        case widgetClipboardHistorySummary
        case widgetClipboardHistoryTitle
        case widgetFileShelfSummary
        case widgetFileShelfTitle
        case widgetNowPlayingSummary
        case widgetNowPlayingTitle
        case widgetScreenshotsSummary
        case widgetScreenshotsTitle
    }

    public static func text(_ key: Key) -> String {
        localized(key.rawValue)
    }

    /// Positional arguments allow translators to change word order safely.
    public static func selectedCount(_ count: Int, maximum: Int) -> String {
        String(format: localized("selection.count"), locale: currentLocale,
               arguments: [Int64(count), Int64(maximum)])
    }

    public static func templateAreas(title: String, count: Int) -> String {
        String(format: localized("template.areas"), locale: currentLocale,
               arguments: [title, Int64(count)])
    }

    // Internal injection makes language negotiation/fallback testable without
    // changing process-wide AppleLanguages or shipping fake translations.
    static func localized(
        _ key: String,
        preferredLanguages: [String]? = nil,
        resourceBundle: Bundle = bundle
    ) -> String {
        if preferredLanguages == nil, resourceBundle == bundle { return currentLocalized(key) }
        let selected = selectedLanguage(preferredLanguages ?? Locale.preferredLanguages, in: resourceBundle)
        let source = languageBundle(sourceLanguage, in: resourceBundle)
        let fallback = source?.localizedString(forKey: key, value: key, table: "Localizable") ?? key
        return languageBundle(selected, in: resourceBundle)?
            .localizedString(forKey: key, value: fallback, table: "Localizable") ?? fallback
    }

    private static func selectedLanguage(_ preferences: [String], in resourceBundle: Bundle) -> String {
        let languages = resourceBundle.localizations.filter { $0 != "Base" }
        let supportedCodes = Set(languages.compactMap { Locale(identifier: $0).language.languageCode?.identifier })
        let matching = preferences.filter {
            guard let code = Locale(identifier: $0).language.languageCode?.identifier else { return false }
            return supportedCodes.contains(code)
        }
        return matching.isEmpty ? sourceLanguage : (
            Bundle.preferredLocalizations(from: languages, forPreferences: matching).first ?? sourceLanguage
        )
    }

    private static func languageBundle(_ language: String, in bundle: Bundle) -> Bundle? {
        // SwiftPM may lowercase regional/script directory names. Resolve the
        // actual resource spelling instead of assuming the language tag case.
        let resourceLanguage = bundle.localizations.first {
            $0.caseInsensitiveCompare(language) == .orderedSame
        } ?? language
        guard let path = bundle.path(forResource: resourceLanguage, ofType: "lproj") else { return nil }
        return Bundle(path: path)
    }
}
