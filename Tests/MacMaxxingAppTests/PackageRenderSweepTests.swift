import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Safety net behind `PackageRenderMatrixTests`: every official package file (bundled and migration
/// set) must be rendered by the matrix. Packages without an explicit matrix test are swept here at
/// every declared size (including 2x3 and 2x4) in the full, empty and long-text states, and the
/// detail popup in its four states, so a newly added widget can never ship without render coverage.
@MainActor
final class PackageRenderSweepTests: LocalizedTestCase {
    /// Packages that `PackageRenderMatrixTests` renders explicitly.
    private static let explicitlyCovered: Set<String> = [
        "system-health", "refresh", "permissions", "widget-library", "settings", "quit",
        "current-power", "app-power", "app-traffic", "keep-awake", "system-controls", "camera",
        "teleprompter", "video-downloader", "sony-headphones", "secure-shelf", "clipboard-history",
        "screenshot-shelf", "media", "file-shelf", "weather", "focus-timer", "window-layout",
        "screen-recorder", "quick-notes", "dev-tools", "archive-extractor", "password-generator",
        "internet-health", "ai-usage"
    ]

    /// Command tiles have no detail recipe.
    private static let commandPackages: Set<String> = ["refresh", "permissions", "widget-library", "settings", "quit"]

    private func shortIDs() throws -> [String] {
        try BundledPackageConformanceTests.packageFiles().map {
            $0.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "app.macmaxxing.", with: "")
        }
    }

    func testEveryPackageHasStateFixturesForTheSweep() throws {
        let ids = try shortIDs()
        XCTAssertGreaterThanOrEqual(ids.count, 30)
        for id in ids {
            XCTAssertNoThrow(try PackageTestSupport.states("app.macmaxxing.\(id)"), "\(id): missing state fixture")
        }
    }

    func testExplicitCoverageListHasNoStaleEntries() throws {
        let ids = Set(try shortIDs())
        XCTAssertTrue(Self.explicitlyCovered.isSubset(of: ids), "stale: \(Self.explicitlyCovered.subtracting(ids))")
    }

    func testEveryPackageNotInTheMatrixRendersInAllSizesAndStates() throws {
        let uncovered = try shortIDs().filter { !Self.explicitlyCovered.contains($0) }
        for id in uncovered {
            try assertPackageRenders("app.macmaxxing.\(id)", requiresDetail: !Self.commandPackages.contains(id))
        }
    }

    func testEveryPackageDeclaresAViewForEverySupportedSizeAndOnlyKnownSizes() throws {
        for file in try BundledPackageConformanceTests.packageFiles() {
            let (envelope, _) = try BundledPackageConformanceTests.envelope(at: file)
            let sizes = envelope.manifest.presentation.allowedSizes
            XCTAssertEqual(Set(sizes).count, sizes.count, "\(file.lastPathComponent): duplicate sizes")
            for size in sizes {
                XCTAssertTrue(AppWidgetSize.allCases.contains(size))
                let frame = PackageTestSupport.frameSize(for: size)
                XCTAssertGreaterThan(frame.width, 0)
                XCTAssertGreaterThan(frame.height, 0)
            }
        }
    }
}
