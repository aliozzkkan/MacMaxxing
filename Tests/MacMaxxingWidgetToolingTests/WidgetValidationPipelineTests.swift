import MacMaxxingCore
import XCTest
@testable import MacMaxxingWidgetTooling

final class WidgetValidationPipelineTests: LocalizedTestCase {
    func testPipelinePassesFixtureStarterPackage() async throws {
        let directory = try ToolingFixture.copy()
        let report = await WidgetValidationPipeline.run(directory: directory, options: ValidationOptions(), systemImageExists: nil)
        XCTAssertTrue(report.passed, "\(report.findings)")
    }

    func testValidateReportsStaticAndDryRunFindingsTogether() async throws {
        let directory = try ToolingFixture.copy { directory in
            try ToolingFixture.editManifest(directory) { $0["componentKitVersion"] = 99 }
            try "throw new Error('boom');".write(to: directory.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
        }
        let report = await WidgetValidationPipeline.run(directory: directory, options: ValidationOptions(), systemImageExists: nil)
        XCTAssertTrue(report.findings.contains { $0.code == "package.invalid" }, "\(report.findings)")
        XCTAssertTrue(report.findings.contains { $0.code == "load-error" }, "\(report.findings)")
    }

    func testSkipDryRunLeavesOnlyStaticFindings() async throws {
        let directory = try ToolingFixture.copy { directory in
            try "throw new Error('boom');".write(to: directory.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
        }
        let report = await WidgetValidationPipeline.run(
            directory: directory, options: ValidationOptions(skipDryRun: true), systemImageExists: nil
        )
        XCTAssertFalse(report.findings.contains { $0.code == "load-error" || $0.code == "load-time" })
    }

    func testRegistryRulesRunWhenSubmitterAndRegistryAreGiven() async throws {
        let directory = try ToolingFixture.copy()
        let registry = ["community.example.clock": WidgetRegistryEntry(owner: "someone-else", official: false, bundled: false)]
        let report = await WidgetValidationPipeline.run(
            directory: directory,
            options: ValidationOptions(registry: registry, submitter: "me"),
            systemImageExists: nil
        )
        XCTAssertTrue(report.findings.contains { $0.code == "registry.idOwned" }, "\(report.findings)")
    }

    func testUnreadablePackageIsAFinding() async {
        let report = await WidgetValidationPipeline.run(
            directory: ToolingFixture.temporaryDirectory(), options: ValidationOptions(), systemImageExists: nil
        )
        XCTAssertEqual(report.findings.map(\.code), ["package.unreadable"])
    }

    func testValidateJSONOutputIsStable() async throws {
        let report = WidgetCheckReport(findings: [
            WidgetCheckFinding(code: "b", message: "second", path: "x"),
            WidgetCheckFinding(code: "a", message: "first")
        ])
        let first = WidgetValidationPipeline.jsonOutput(report)
        XCTAssertEqual(first, WidgetValidationPipeline.jsonOutput(report))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(first.utf8)) as? [String: Any])
        XCTAssertEqual(object["passed"] as? Bool, false)
        XCTAssertEqual((object["findings"] as? [[String: Any]])?.count, 2)
        XCTAssertLessThan(
            try XCTUnwrap(first.range(of: "\"findings\"")).lowerBound,
            try XCTUnwrap(first.range(of: "\"passed\"")).lowerBound,
            "keys are sorted"
        )
        XCTAssertTrue(WidgetValidationPipeline.jsonOutput(WidgetCheckReport()).contains("\"passed\" : true"))
    }

    func testScreenshotsWriteOnePNGPerSizeAndDetail() async throws {
        let directory = try ToolingFixture.copy { directory in
            try ToolingFixture.editManifest(directory) { _ in }
            try FileManager.default.copyItem(
                at: directory.appendingPathComponent("views/2x3.json"),
                to: directory.appendingPathComponent("views/detail.json")
            )
        }
        let screenshots = ToolingFixture.temporaryDirectory()
        let report = await WidgetValidationPipeline.run(
            directory: directory,
            options: ValidationOptions(screenshotsDirectory: screenshots),
            systemImageExists: nil
        )
        XCTAssertTrue(report.passed, "\(report.findings)")

        let manifestSizes = ["2x3", "2x4"]
        for name in manifestSizes + ["detail"] {
            let png = screenshots.appendingPathComponent("\(name).png")
            let data = try XCTUnwrap(try? Data(contentsOf: png), "\(name).png missing")
            XCTAssertGreaterThan(data.count, 100, "\(name).png is empty")
            XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: screenshots.path).filter { $0.hasSuffix(".png") }
        XCTAssertEqual(files.count, manifestSizes.count + 1)
    }
}
