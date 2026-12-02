import Foundation
import NaturalLanguage

enum TeleprompterLanguageDetection {
    struct Result: Equatable {
        let localeIdentifier: String
        let displayName: String
    }

    private static let speechLocales: [String: String] = [
        "tr": "tr-TR", "en": "en-US", "de": "de-DE", "fr": "fr-FR",
        "es": "es-ES", "it": "it-IT", "pt": "pt-BR", "nl": "nl-NL",
        "pl": "pl-PL", "ru": "ru-RU", "ar": "ar-SA", "ja": "ja-JP",
        "ko": "ko-KR", "zh": "zh-CN", "uk": "uk-UA", "sv": "sv-SE",
        "da": "da-DK", "nb": "nb-NO", "fi": "fi-FI", "el": "el-GR"
    ]

    static func detect(in text: String) -> Result? {
        let sample = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard sample.count >= 20,
              let language = NLLanguageRecognizer.dominantLanguage(for: sample),
              let localeIdentifier = speechLocales[language.rawValue] else { return nil }
        let displayName = Locale.current
            .localizedString(forIdentifier: localeIdentifier) ?? localeIdentifier
        return Result(localeIdentifier: localeIdentifier, displayName: displayName.capitalized)
    }
}
