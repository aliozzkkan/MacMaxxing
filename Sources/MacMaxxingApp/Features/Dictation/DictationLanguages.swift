import Foundation
import MacMaxxingCore
import Speech

struct DictationLanguageOption: Identifiable, Equatable, Hashable, Sendable {
    /// Locale identifier with an underscore, for example `tr_TR`.
    let id: String
    let name: String

    /// Short code for the capsule chip: `TR`, `EN`.
    var chipCode: String {
        (Locale(identifier: id).language.languageCode?.identifier ?? String(id.prefix(2))).uppercased()
    }
}

enum DictationLanguageCatalog {
    static func normalized(_ identifier: String) -> String { identifier.replacingOccurrences(of: "-", with: "_") }

    private static func languageCode(_ identifier: String) -> String? {
        Locale(identifier: normalized(identifier)).language.languageCode?.identifier
    }

    /// Supported locales that also have an on-device model, sorted by their localized name.
    static func options(supported: [String], hasOnDeviceModel: (String) -> Bool,
                        displayLocale: Locale = L10n.currentLocale) -> [DictationLanguageOption] {
        var seen = Set<String>()
        var result: [DictationLanguageOption] = []
        for raw in supported {
            let id = normalized(raw)
            guard seen.insert(id).inserted, hasOnDeviceModel(raw) else { continue }
            let name = displayLocale.localizedString(forIdentifier: id) ?? id
            result.append(DictationLanguageOption(id: id, name: name))
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The first preferred language the recognizer can do on-device, else English, else the first option.
    static func defaultOption(preferred: [String], options: [DictationLanguageOption]) -> DictationLanguageOption? {
        guard !options.isEmpty else { return nil }
        for raw in preferred {
            let id = normalized(raw)
            if let exact = options.first(where: { $0.id == id }) { return exact }
            if let language = languageCode(id), let same = options.first(where: { languageCode($0.id) == language }) {
                return same
            }
        }
        return options.first { $0.id == "en_US" }
            ?? options.first { languageCode($0.id) == "en" }
            ?? options.first
    }

    /// The stored choice when it is still available, otherwise the default.
    static func resolve(storedID: String?, preferred: [String], options: [DictationLanguageOption]) -> DictationLanguageOption? {
        if let storedID, let match = options.first(where: { $0.id == normalized(storedID) }) { return match }
        return defaultOption(preferred: preferred, options: options)
    }

    static var preferredIdentifiers: [String] { [L10n.currentLocale.identifier] + Locale.preferredLanguages }

    // MARK: Live data

    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cached: [DictationLanguageOption]?

    /// Queries the system recognizer. Slow (one recognizer per locale), so callers run it off the main thread.
    static func loadLive() -> [DictationLanguageOption] {
        cacheLock.lock()
        if let cached { cacheLock.unlock(); return cached }
        cacheLock.unlock()
        let supported = SFSpeechRecognizer.supportedLocales().map(\.identifier)
        let result = options(supported: supported, hasOnDeviceModel: { identifier in
            SFSpeechRecognizer(locale: Locale(identifier: identifier))?.supportsOnDeviceRecognition == true
        })
        cacheLock.lock()
        cached = result
        cacheLock.unlock()
        return result
    }
}
