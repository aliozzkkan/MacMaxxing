import Foundation
import XCTest
@testable import MacMaxxingCore

final class LocalizationTests: LocalizedTestCase {
    func testLanguageOverrideAcceptsCaseVariantsWithoutChangingRequestedTag() {
        defer { L10n.setLanguageOverride(nil) }
        L10n.setLanguageOverride("EN")
        XCTAssertEqual(L10n.languageOverride, "EN")
        XCTAssertEqual(L10n.text(.settingsTitle), "Settings")
        L10n.setLanguageOverride("not-a-language")
        XCTAssertNil(L10n.languageOverride)
    }

    func testLowercaseRegionalResourceFoldersResolveCanonicalLanguageTags() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        defer { try? FileManager.default.removeItem(at: root) }
        let values = ["tr": "source", "pt-br": "Português", "zh-hans": "简体", "zh-hant": "繁體"]
        for (language, value) in values {
            let directory = root.appendingPathComponent(language + ".lproj")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try "\"fixture.key\" = \"\(value)\";".write(to: directory.appendingPathComponent("Localizable.strings"),
                                                       atomically: true, encoding: .utf8)
        }
        let info = ["CFBundleIdentifier": "test.lowercase." + UUID().uuidString, "CFBundleDevelopmentRegion": "tr"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: root.appendingPathComponent("Info.plist"))
        let bundle = try XCTUnwrap(Bundle(url: root))
        for (tag, value) in [("pt-BR", "Português"), ("zh-Hans", "简体"), ("zh-Hant", "繁體")] {
            XCTAssertEqual(L10n.localized("fixture.key", preferredLanguages: [tag], resourceBundle: bundle), value, tag)
        }
    }

    func testSourceCatalogResolvesEveryTypedKey() {
        XCTAssertTrue(L10n.availableLanguages.contains("tr"))
        for key in L10n.Key.allCases {
            let text = L10n.localized(key.rawValue, preferredLanguages: ["tr"])
            XCTAssertFalse(text.isEmpty)
            XCTAssertNotEqual(text, key.rawValue, "Missing source: \(key)")
        }
        XCTAssertEqual(L10n.localized("settingsTitle", preferredLanguages: ["tr"]), "Ayarlar")
    }

    func testRegionalLanguagesResolveAndUnsupportedLanguagesFallBackToTurkish() {
        XCTAssertEqual(L10n.localized("settingsTitle", preferredLanguages: ["en-US"]), "Settings")
        for languages in [["tr-TR"], ["zz"], []] {
            XCTAssertEqual(L10n.localized("settingsTitle", preferredLanguages: languages), "Ayarlar")
        }
        XCTAssertEqual(L10n.localized("unknown.key", preferredLanguages: ["en"]), "unknown.key")
    }

    func testTypedArgumentsAndPluralResourcePreserveExistingText() {
        XCTAssertEqual(L10n.selectedCount(2, maximum: 4), "2/4 seçili")
        for count in [0, 1, 2, 25] {
            XCTAssertEqual(L10n.templateAreas(title: "Düzen %", count: count), "Düzen % · \(count) alan")
        }
    }

    func testRegionalNegotiationAndMissingKeyFallbackInPartialTranslation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("bundle")
        defer { try? FileManager.default.removeItem(at: root) }
        for language in ["tr", "en"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("\(language).lproj"), withIntermediateDirectories: true)
        }
        let info: [String: Any] = ["CFBundleIdentifier": "test.localization.\(UUID().uuidString)", "CFBundleDevelopmentRegion": "tr"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: root.appendingPathComponent("Info.plist"))
        try "\"test.present\" = \"source\";\n\"test.missing\" = \"fallback\";".write(
            to: root.appendingPathComponent("tr.lproj/Localizable.strings"), atomically: true, encoding: .utf8)
        try "\"test.present\" = \"fixture\";".write(
            to: root.appendingPathComponent("en.lproj/Localizable.strings"), atomically: true, encoding: .utf8)
        let bundle = try XCTUnwrap(Bundle(url: root))
        XCTAssertEqual(L10n.localized("test.present", preferredLanguages: ["en-US"], resourceBundle: bundle), "fixture")
        XCTAssertEqual(L10n.localized("test.missing", preferredLanguages: ["en-US"], resourceBundle: bundle), "fallback")
        XCTAssertEqual(L10n.localized("test.present", preferredLanguages: ["zz"], resourceBundle: bundle), "source")
    }
}

extension LocalizationTests {
    func testInterpolatedMessagesKeepArgumentsOutOfKeys() {
        let title = "File %@ with 100%"
        let message: LocalizedMessage = "Seçilen: \(title), %\(42)"
        XCTAssertEqual(message.key, "Seçilen: %1$@, %%%2$@")
        XCTAssertEqual(L10n.tr(message), "Seçilen: File %@ with 100%, %42")
        let countMessage: LocalizedMessage = "\(count: 2) öğe"
        XCTAssertEqual(countMessage.key, "%1$lld öğe")
        XCTAssertEqual(L10n.tr(countMessage), "2 öğe")
        XCTAssertEqual(L10n.tr("\(3.5, specifier: "%.1f") W"), "3.5 W")
    }

    func testSourcePluralMessagesResolveZeroOneAndMany() {
        for count in [0, 1, 2, 125] {
            XCTAssertEqual(L10n.tr("\(count: count) dosya"), "\(count) dosya")
        }
    }
}
