import Foundation
import MacMaxxingCore
import XCTest

final class WidgetPackageV2ValidationHardeningTests: LocalizedTestCase {
    private static let allLanguages = ["tr", "en", "ar", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "uk", "zh-Hans", "zh-Hant"]

    private static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testCapabilityWithInvalidNameRejected() {
        for name in ["", "Bad Name", "a..b", "1abc", "A.b", String(repeating: "a", count: 65)] {
            XCTAssertThrowsError(try validate(capabilities: [WidgetCapabilityRequirement(name: name, version: 1)]), name) {
                XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidCapabilityName(name))
            }
        }
        XCTAssertNoThrow(try validate(capabilities: [
            WidgetCapabilityRequirement(name: "system.localServers", version: 1),
            WidgetCapabilityRequirement(name: "teleprompter", version: 1)
        ]))
    }

    func testDuplicateCapabilityRejected() {
        let capability = WidgetCapabilityRequirement(name: "a.b", version: 1)
        XCTAssertThrowsError(try validate(capabilities: [capability, WidgetCapabilityRequirement(name: "a.b", version: 2)])) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .duplicateCapability("a.b"))
        }
    }

    func testDefaultSettingsKeyPatternAndLimits() {
        XCTAssertThrowsError(try validate(defaultSettings: ["bad key": .bool(true)])) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidDefaultSettings)
        }
        var many: [String: JSONValue] = [:]
        for index in 0..<64 { many["key\(index)"] = .bool(true) }
        XCTAssertNoThrow(try validate(defaultSettings: many))
        many["key64"] = .bool(true)
        XCTAssertThrowsError(try validate(defaultSettings: many)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidDefaultSettings)
        }
        XCTAssertThrowsError(try validate(defaultSettings: ["big": .string(String(repeating: "x", count: 16 * 1_024))])) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidDefaultSettings)
        }
    }

    func testLocaleMissingWidgetTitleKeyRejected() {
        var locales = Self.locales(for: ["tr", "en"])
        locales["en"] = ["widget.summary": "Only a summary."]
        XCTAssertThrowsError(try validate(locales: locales)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidLocale("en"))
        }
        locales["en"] = ["widget.title": "Only a title."]
        XCTAssertThrowsError(try validate(locales: locales)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidLocale("en"))
        }
        XCTAssertNoThrow(try validate(locales: Self.locales(for: ["tr", "en"])))
    }

    func testUnknownLanguageCodeRejected() {
        XCTAssertThrowsError(try validate(languages: ["tr", "en", "xx"], locales: Self.locales(for: ["tr", "en"]))) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .unknownLanguage("xx"))
        }
        XCTAssertNoThrow(try validate(languages: Self.allLanguages, locales: Self.locales(for: Self.allLanguages)))
    }

    func testLocaleValueOver500CharsRejected() {
        var locales = Self.locales(for: ["tr", "en"])
        locales["tr"]?["note"] = String(repeating: "a", count: 501)
        XCTAssertThrowsError(try validate(locales: locales)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidLocale("tr"))
        }
        locales["tr"]?["note"] = String(repeating: "a", count: 500)
        XCTAssertNoThrow(try validate(locales: locales))
    }

    func testNonOneOrTwoSchemaVersionIsUnsupportedSchemaNotDecodingError() throws {
        let v1Shaped = Data(#"{"schemaVersion":3,"id":"x"}"#.utf8)
        XCTAssertThrowsError(try WidgetPackageDocument.decode(v1Shaped)) {
            XCTAssertEqual($0 as? WidgetPackageValidationError, .unsupportedSchema)
        }
        var envelope = try XCTUnwrap(JSONSerialization.jsonObject(
            with: JSONEncoder().encode(Self.makeEnvelope(locales: Self.locales(for: ["tr", "en"])))
        ) as? [String: Any])
        var manifest = try XCTUnwrap(envelope["manifest"] as? [String: Any])
        manifest["schemaVersion"] = 3
        manifest.removeValue(forKey: "presentation")
        envelope["manifest"] = manifest
        XCTAssertThrowsError(try WidgetPackageDocument.decode(JSONSerialization.data(withJSONObject: envelope))) {
            XCTAssertEqual($0 as? WidgetPackageValidationError, .unsupportedSchema)
        }
    }

    func testAllEmbeddedOfficialPackagesStillPassStaticChecks() throws {
        var count = 0
        for folder in ["Resources/BundledWidgets", "Resources/MigrationWidgets"] {
            let directory = Self.repositoryRoot.appendingPathComponent(folder)
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "mxwidget" }
            for file in files {
                let data = try Data(contentsOf: file)
                guard case .v2(let envelope) = try WidgetPackageDocument.decode(data) else {
                    return XCTFail("\(file.lastPathComponent) is not v2")
                }
                XCTAssertNoThrow(try WidgetPackageV2Validator.validate(envelope, byteCount: data.count), file.lastPathComponent)
                // The script must declare exactly what it uses.
                let usage = WidgetScriptStaticAnalyzer.analyze(envelope.script ?? "")
                XCTAssertEqual(usage.capabilities, Set(envelope.manifest.capabilities.map(\.name)), file.lastPathComponent)
                XCTAssertEqual(usage.hosts, Set(envelope.manifest.allowedNetworkHosts), file.lastPathComponent)
                XCTAssertFalse(usage.usesDynamicHostAccess, file.lastPathComponent)
                XCTAssertFalse(usage.usesDynamicFetchURL, file.lastPathComponent)
                count += 1
            }
        }
        XCTAssertEqual(count, 38)
    }

    // MARK: Helpers

    private static func locales(for languages: [String]) -> [String: [String: String]] {
        Dictionary(uniqueKeysWithValues: languages.map {
            ($0, ["widget.title": "Title \($0)", "widget.summary": "Summary \($0)"])
        })
    }

    private func validate(
        capabilities: [WidgetCapabilityRequirement] = [],
        defaultSettings: [String: JSONValue] = [:],
        languages: [String] = ["tr", "en"],
        locales: [String: [String: String]]? = nil
    ) throws {
        let envelope = Self.makeEnvelope(
            capabilities: capabilities, defaultSettings: defaultSettings, languages: languages,
            locales: locales ?? Self.locales(for: languages)
        )
        try WidgetPackageV2Validator.validate(envelope, byteCount: 100)
    }

    private static func makeEnvelope(
        capabilities: [WidgetCapabilityRequirement] = [],
        defaultSettings: [String: JSONValue] = [:],
        languages: [String] = ["tr", "en"],
        locales: [String: [String: String]]
    ) -> WidgetPackageEnvelope {
        let node = WidgetViewNode.vstack(spacing: nil, children: [.text("{{state.primaryText}}", style: .value)])
        return WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: "community.example.hardening"),
                version: "1.0.0",
                author: WidgetPackageAuthor(name: "Example"),
                presentation: WidgetPackagePresentation(
                    title: "Sağlık", summary: "Durumu gösterir.", category: "Sistem", systemImageName: "heart",
                    defaultSize: .twoByThree, allowedSizes: [.twoByThree, .twoByFour]
                ),
                capabilities: capabilities,
                refreshIntervalSeconds: 60,
                defaultSettings: defaultSettings,
                languages: languages
            ),
            views: ["2x3": node, "2x4": node],
            locales: locales
        )
    }
}
