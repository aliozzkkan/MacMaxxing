import MacMaxxingCore
import XCTest
@testable import MacMaxxingWidgetTooling

final class WidgetPackagingTests: LocalizedTestCase {
    private func packed(_ output: URL?, in directory: URL, working: URL) async throws -> WidgetPackaging.Result {
        try await WidgetPackaging.pack(directory: directory, output: output, workingDirectory: working, systemImageExists: nil)
    }

    func testDefaultOutputIsNamedAfterIDAndVersionInTheWorkingDirectory() async throws {
        let package = try ToolingFixture.copy()
        let working = ToolingFixture.temporaryDirectory()
        let manifest = try WidgetPackageDirectoryReader.read(directory: package).envelope.manifest

        let result = try await packed(nil, in: package, working: working)

        let file = try XCTUnwrap(result.file)
        XCTAssertEqual(file.lastPathComponent, "\(manifest.id.rawValue)-\(manifest.version).mxwidget")
        XCTAssertEqual(file.deletingLastPathComponent().standardizedFileURL, working.standardizedFileURL)
        let document = try WidgetPackageDocument.decode(Data(contentsOf: file))
        XCTAssertEqual(document.upgradedEnvelope().manifest.id, manifest.id)
    }

    func testExplicitFileAndDirectoryOutputs() async throws {
        let package = try ToolingFixture.copy()
        let working = ToolingFixture.temporaryDirectory()
        let explicit = working.appendingPathComponent("custom.mxwidget")
        let first = try await packed(explicit, in: package, working: working)
        XCTAssertEqual(first.file, explicit)
        XCTAssertTrue(FileManager.default.fileExists(atPath: explicit.path))

        let folder = ToolingFixture.temporaryDirectory()
        let second = try await packed(folder, in: package, working: working)
        XCTAssertEqual(second.file?.deletingLastPathComponent().standardizedFileURL, folder.standardizedFileURL)
    }

    func testPackedFilePassesTheSameChecksWithoutReleaseNotes() async throws {
        let package = try ToolingFixture.copy()
        let result = try await packed(nil, in: package, working: ToolingFixture.temporaryDirectory())
        let file = try XCTUnwrap(result.file)
        let envelope = try WidgetPackageDocument.decode(Data(contentsOf: file)).upgradedEnvelope()

        let report = await WidgetValidationPipeline.run(package: envelope, systemImageExists: nil)

        XCTAssertTrue(report.passed, "\(report.findings)")
    }

    func testInvalidFolderIsNotPacked() async throws {
        let package = try ToolingFixture.copy { directory in
            try FileManager.default.removeItem(at: directory.appendingPathComponent("release-notes.json"))
        }
        let working = ToolingFixture.temporaryDirectory()

        let result = try await packed(nil, in: package, working: working)

        XCTAssertNil(result.file)
        XCTAssertFalse(result.report.passed)
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: working.path)).isEmpty)
    }

    func testFileChecksStillCatchUndeclaredCapabilityUse() async throws {
        let package = try ToolingFixture.copy { directory in
            try #"widget.every(60, function () { host.call("system.timeMachine", "snapshot", {}); });"#
                .write(to: directory.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
        }
        let envelope = try WidgetPackageDirectoryReader.read(directory: package).envelope

        let report = await WidgetValidationPipeline.run(package: envelope, systemImageExists: nil)
        let folderReport = await WidgetValidationPipeline.run(directory: package, options: ValidationOptions(), systemImageExists: nil)

        XCTAssertTrue(report.findings.contains { $0.code == "capability.undeclared" })
        XCTAssertTrue(folderReport.findings.contains { $0.code == "capability.undeclared" }, "the file and the folder share the static checks")
    }

    func testShippedPackageFilesPassTheFileChecks() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var checked = 0
        for folder in ["Resources/MigrationWidgets", "Resources/BundledWidgets"] {
            let directory = root.appendingPathComponent(folder, isDirectory: true)
            let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for file in files where file.pathExtension == "mxwidget" {
                let envelope = try WidgetPackageDocument.decode(Data(contentsOf: file)).upgradedEnvelope()
                let report = await WidgetValidationPipeline.run(package: envelope, systemImageExists: nil)
                XCTAssertTrue(report.passed, "\(file.lastPathComponent): \(report.findings.map(\.code))")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 0)
    }
}
