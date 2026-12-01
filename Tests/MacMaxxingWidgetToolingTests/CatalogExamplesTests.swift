import MacMaxxingCore
import XCTest
@testable import MacMaxxingWidgetTooling

/// The starter template and the SDK examples must always pass the same pipeline as `mxwidget validate`.
final class CatalogExamplesTests: LocalizedTestCase {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func directory(_ path: String) -> URL {
        Self.repositoryRoot.appendingPathComponent(path, isDirectory: true)
    }

    private var allPaths: [String] {
        ["Catalog/templates/starter", "Catalog/examples/static", "Catalog/examples/http", "Catalog/examples/capability"]
    }

    func testStarterTemplateAndAllExamplesPassValidationPipeline() async {
        for path in allPaths {
            let report = await WidgetValidationPipeline.run(
                directory: directory(path), options: ValidationOptions(), systemImageExists: nil
            )
            XCTAssertTrue(report.passed, "\(path): \(report.findings)")
        }
    }

    func testExamplesCoverStaticHTTPAndCapabilityKinds() throws {
        let staticManifest = try WidgetPackageDirectoryReader.read(directory: directory("Catalog/examples/static")).envelope.manifest
        XCTAssertTrue(staticManifest.capabilities.isEmpty)
        XCTAssertTrue(staticManifest.allowedNetworkHosts.isEmpty)

        let http = try WidgetPackageDirectoryReader.read(directory: directory("Catalog/examples/http")).envelope.manifest
        XCTAssertTrue(http.capabilities.isEmpty)
        XCTAssertFalse(http.allowedNetworkHosts.isEmpty)

        let capability = try WidgetPackageDirectoryReader.read(directory: directory("Catalog/examples/capability")).envelope.manifest
        XCTAssertEqual(capability.capabilities.count, 1)
        XCTAssertTrue(capability.allowedNetworkHosts.isEmpty)
    }

    func testExamplesSupport2x3And2x4() throws {
        for path in allPaths {
            let envelope = try WidgetPackageDirectoryReader.read(directory: directory(path)).envelope
            let sizes = Set(envelope.manifest.presentation.allowedSizes)
            XCTAssertTrue(sizes.contains(.twoByThree) && sizes.contains(.twoByFour), path)
            XCTAssertNotNil(envelope.views["2x3"], path)
            XCTAssertNotNil(envelope.views["2x4"], path)
        }
    }
}
