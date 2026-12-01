import Foundation
import MacMaxxingCore
import XCTest

/// Copies `Fixtures/CatalogChecks/valid` to a temp folder, optionally mutated, and reads it.
enum CatalogFixture {
    static var fixturesRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/CatalogChecks")
    }

    /// A temp copy of the valid fixture; `mutate` edits the files before reading.
    static func copy(_ edit: (URL) throws -> Void = { _ in }) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("catalog-fixture-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.copyItem(at: fixturesRoot.appendingPathComponent("valid"), to: directory)
        try edit(directory)
        return directory
    }

    static func load(
        script: String? = nil,
        manifest: (inout [String: Any]) -> Void = { _ in },
        edit: (URL) throws -> Void = { _ in }
    ) throws -> WidgetPackageDirectorySource {
        let directory = try copy { directory in
            if let script { try script.write(to: directory.appendingPathComponent("script.js"), atomically: true, encoding: .utf8) }
            let manifestURL = directory.appendingPathComponent("manifest.json")
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
            manifest(&object)
            try JSONSerialization.data(withJSONObject: object).write(to: manifestURL)
            try edit(directory)
        }
        return try WidgetPackageDirectoryReader.read(directory: directory)
    }
}

final class WidgetCatalogChecksTests: LocalizedTestCase {
    func testValidFixturePassesAllStaticChecks() throws {
        let source = try CatalogFixture.load()
        let report = WidgetCatalogChecks.run(source, systemImageExists: nil)
        XCTAssertTrue(report.passed, "\(report.findings)")
    }

    func testReportFindingsAreCodableAndPassedReflectsFindings() throws {
        let report = WidgetCheckReport(findings: [WidgetCheckFinding(code: "x", message: "y", path: nil)])
        XCTAssertFalse(report.passed)
        let decoded = try JSONDecoder().decode(WidgetCheckReport.self, from: JSONEncoder().encode(report))
        XCTAssertEqual(decoded, report)
        XCTAssertTrue(WidgetCheckReport().passed)
    }

    func testInvalidManifestIsReportedAsFinding() throws {
        let source = try CatalogFixture.load(manifest: { $0["componentKitVersion"] = 99 })
        let report = WidgetCatalogChecks.run(source, systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "package.invalid" })
    }

    func testUnknownSystemImageIsReported() throws {
        let report = WidgetCatalogChecks.run(try CatalogFixture.load(), systemImageExists: { _ in false })
        XCTAssertTrue(report.findings.contains { $0.code == "package.invalid" })
    }

    func testPackageOverSizeLimitIsReported() throws {
        let filler = String(repeating: "// padding padding padding padding padding padding\n", count: 45_000)
        let source = try CatalogFixture.load(script: "host.call(\"test.clock\", \"now\", {});\n" + filler)
        let report = WidgetCatalogChecks.run(source, systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "package.invalid" })
    }

    func testReleaseNotesTooLongAreReported() throws {
        let source = try CatalogFixture.load(edit: { directory in
            let notes = ["tr": String(repeating: "a", count: 501), "en": "ok"]
            try JSONSerialization.data(withJSONObject: notes).write(to: directory.appendingPathComponent("release-notes.json"))
        })
        let report = WidgetCatalogChecks.run(source, systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "releaseNotes.invalid" })
    }
}
