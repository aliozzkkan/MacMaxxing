import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Every official package file (bundled and migration set) is valid, complete and generated
/// from `Catalog/packages/`.
final class BundledPackageConformanceTests: XCTestCase {
    static let languages = ["tr", "en", "ar", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "uk", "zh-Hans", "zh-Hant"]
    static let folders = ["Resources/BundledWidgets", "Resources/MigrationWidgets"]

    static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// Every official package file in both folders.
    static func packageFiles() throws -> [URL] {
        try folders.flatMap { folder -> [URL] in
            let directory = repositoryRoot.appendingPathComponent(folder)
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "mxwidget" }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    static func envelope(at url: URL) throws -> (WidgetPackageEnvelope, Int) {
        let data = try Data(contentsOf: url)
        guard case .v2(let envelope) = try WidgetPackageDocument.decode(data) else {
            throw XCTSkip("\(url.lastPathComponent) is not a v2 package")
        }
        return (envelope, data.count)
    }

    func testEveryPackageFileValidatesAndCarriesSixteenLanguages() throws {
        let files = try Self.packageFiles()
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let name = file.lastPathComponent
            let (envelope, byteCount) = try Self.envelope(at: file)
            XCTAssertNoThrow(try WidgetPackageV2Validator.validate(envelope, byteCount: byteCount), name)
            XCTAssertEqual(name, "\(envelope.manifest.id.rawValue).mxwidget")
            XCTAssertTrue(envelope.manifest.id.isOfficial, name)
            XCTAssertEqual(envelope.manifest.languages, Self.languages, name)
            let keys = Set(try XCTUnwrap(envelope.locales["tr"], name).keys)
            XCTAssertFalse(keys.isEmpty, name)
            for language in Self.languages {
                let locale = try XCTUnwrap(envelope.locales[language], "\(name) \(language)")
                XCTAssertEqual(Set(locale.keys), keys, "\(name) \(language)")
                XCTAssertFalse(locale.values.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }, "\(name) \(language)")
            }
        }
    }

    func testEveryPackageSupportsTwoByThreeAndTwoByFour() throws {
        for file in try Self.packageFiles() {
            let (envelope, _) = try Self.envelope(at: file)
            let sizes = envelope.manifest.presentation.allowedSizes
            XCTAssertTrue(sizes.contains(.twoByThree), file.lastPathComponent)
            XCTAssertTrue(sizes.contains(.twoByFour), file.lastPathComponent)
            for size in sizes {
                XCTAssertNotNil(envelope.views[size.rawValue], "\(file.lastPathComponent): no view for \(size.rawValue)")
            }
        }
    }

    func testGeneratedPackagesAreUpToDate() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "scripts/build_widget_packages.py", "--check"]
        process.currentDirectoryURL = Self.repositoryRoot
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, text)
    }

    func testRegeneratedSystemHealthEqualsThePhaseOnePackage() throws {
        let url = Self.repositoryRoot.appendingPathComponent("Resources/BundledWidgets/app.macmaxxing.system-health.mxwidget")
        let (envelope, _) = try Self.envelope(at: url)
        // The bundled views stay the recipe fixture the component kit renders in its tests.
        let fixtureURL = Self.repositoryRoot.appendingPathComponent("Tests/MacMaxxingWidgetsTests/Fixtures/system-health-recipes.json")
        let fixture = try JSONDecoder().decode(RecipeFixture.self, from: Data(contentsOf: fixtureURL))
        XCTAssertEqual(fixture.views, envelope.views)
        XCTAssertEqual(fixture.locale, envelope.locales["tr"])
        XCTAssertEqual(envelope.locales["en"]?["widget.title"], "System Health")
        XCTAssertEqual(envelope.manifest.version, "2.5.0")
    }

    func testNewPermissionCategoriesHaveConsentText() {
        let added: [WidgetPackageCapability] = [
            .clipboard, .mediaControl, .speechRecognition, .secureVault, .executableDownloads,
            .appControl, .localProcessControl, .accountCredentials, .networkControl
        ]
        XCTAssertTrue(Set(added).isSubset(of: Set(WidgetPackageCapability.allCases)))
        defer { L10n.setLanguageOverride(nil) }
        for language in Self.languages {
            L10n.setLanguageOverride(language)
            for category in WidgetPackageCapability.allCases {
                XCTAssertFalse(category.consentDescription.trimmingCharacters(in: .whitespaces).isEmpty, "\(language) \(category)")
                XCTAssertFalse(category.title.isEmpty, "\(language) \(category)")
            }
            for category in added {
                XCTAssertNotEqual(category.title, category.rawValue, "\(language) \(category)")
                XCTAssertNotEqual(category.consentDescription, category.title, "\(language) \(category)")
                XCTAssertTrue(category.isSensitive, "\(category)")
            }
        }
        // Every language translates them (none falls back to the Turkish source).
        L10n.setLanguageOverride("tr")
        let turkish = added.map { ($0.title, $0.consentDescription) }
        for language in Self.languages where language != "tr" {
            L10n.setLanguageOverride(language)
            for (category, source) in zip(added, turkish) {
                XCTAssertNotEqual(category.consentDescription, source.1, "\(language) \(category) is not translated")
            }
        }
    }

    private struct RecipeFixture: Decodable {
        let views: [String: WidgetViewNode]
        let locale: [String: String]
    }
}
