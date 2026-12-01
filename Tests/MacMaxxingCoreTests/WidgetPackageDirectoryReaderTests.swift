import Foundation
import MacMaxxingCore
import XCTest

final class WidgetPackageDirectoryReaderTests: LocalizedTestCase {
    func testReadsValidFixture() throws {
        let source = try CatalogFixture.load()
        XCTAssertEqual(source.envelope.manifest.id.rawValue, "community.example.clock")
        XCTAssertEqual(Set(source.envelope.views.keys), ["2x3", "2x4"])
        XCTAssertEqual(Set(source.envelope.locales.keys), ["tr", "en"])
        XCTAssertEqual(source.envelope.manifest.languages, ["en", "tr"])
        XCTAssertNotNil(source.script)
        XCTAssertEqual(source.releaseNotes["en"], "First release.")
    }

    func testReadRejectsMissingRequiredViews() throws {
        let directory = try CatalogFixture.copy { directory in
            try FileManager.default.removeItem(at: directory.appendingPathComponent("views/2x4.json"))
        }
        XCTAssertThrowsError(try WidgetPackageDirectoryReader.read(directory: directory)) {
            XCTAssertEqual($0 as? WidgetPackageDirectoryError, .missingRequiredViews(["2x4"]))
        }
    }

    func testReadRejectsReleaseNotesWithoutEnglish() throws {
        let directory = try CatalogFixture.copy { directory in
            try JSONSerialization.data(withJSONObject: ["tr": "Not"]).write(to: directory.appendingPathComponent("release-notes.json"))
        }
        XCTAssertThrowsError(try WidgetPackageDirectoryReader.read(directory: directory)) {
            XCTAssertEqual($0 as? WidgetPackageDirectoryError, .releaseNotesIncomplete)
        }
    }

    func testReadRejectsMissingManifest() throws {
        let directory = try CatalogFixture.copy { directory in
            try FileManager.default.removeItem(at: directory.appendingPathComponent("manifest.json"))
        }
        XCTAssertThrowsError(try WidgetPackageDirectoryReader.read(directory: directory)) {
            XCTAssertEqual($0 as? WidgetPackageDirectoryError, .missingFile("manifest.json"))
        }
    }

    func testPackIsDeterministic() throws {
        let source = try CatalogFixture.load()
        let first = try WidgetPackageDirectoryReader.pack(source)
        let second = try WidgetPackageDirectoryReader.pack(source)
        XCTAssertEqual(first, second)
        XCTAssertEqual(first.last, 0x0A)
        guard case .v2(let decoded) = try WidgetPackageDocument.decode(first) else { return XCTFail("not v2") }
        XCTAssertEqual(decoded, source.envelope)
    }
}
