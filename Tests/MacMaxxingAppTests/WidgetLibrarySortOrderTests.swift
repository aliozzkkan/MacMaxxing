import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class WidgetLibrarySortOrderTests: XCTestCase {
    private func item(_ id: String, _ title: String, installed day: Double?, update: Bool = false) -> WidgetLibraryPackageItem {
        let manifest = WidgetPackageV2Manifest(
            id: WidgetPackageID(rawValue: id),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Örnek"),
            presentation: WidgetPackagePresentation(
                title: title, summary: title, category: "Araçlar",
                systemImageName: "gauge.with.dots.needle.33percent",
                defaultSize: .twoByThree, allowedSizes: PackageWidgetTestFixture.sizes
            )
        )
        return WidgetLibraryPackageItem(
            manifest: manifest,
            origin: .community,
            isInstalled: day != nil,
            updateOffer: update ? offer(for: manifest) : nil,
            installedAt: day.map { Date(timeIntervalSince1970: $0 * 86_400) }
        )
    }

    private func offer(for manifest: WidgetPackageV2Manifest) -> WidgetUpdateOffer {
        let entry = WidgetCatalogEntry(
            id: manifest.id, version: "2.0.0", packagePath: "packages/\(manifest.id.rawValue)/2.0.0.mxwidget",
            sha256: String(repeating: "a", count: 64), byteCount: 10, minimumHostVersion: "1.0.0",
            title: manifest.presentation.title, summary: "", category: "Araçlar", systemImageName: "heart",
            author: manifest.author, githubLogin: "example", isOfficial: false,
            sourceURL: URL(string: "https://github.com/example/widget")!,
            capabilities: [], networkHosts: [], releaseNotes: [:], previewPaths: [:],
            publishedAt: Date(timeIntervalSince1970: 0)
        )
        return WidgetUpdateOffer(
            entry: entry, installedVersion: "1.0.0", newCapabilities: [], newHosts: [],
            needsHostUpdate: false, releaseNotes: ""
        )
    }

    private var items: [WidgetLibraryPackageItem] {
        [
            item("com.example.beta", "Beta", installed: 3),
            item("com.example.alpha", "alpha", installed: 1),
            item("com.example.delta", "Delta", installed: nil),
            item("com.example.gamma", "Gamma", installed: 5, update: true),
        ]
    }

    private func titles(_ order: WidgetLibrarySortOrder, visible: Set<DashboardWidgetID> = []) -> [String] {
        WidgetLibraryListing.sorted(items, by: order, visibleWidgets: visible).map(\.presentation.title)
    }

    func testNameOrdersIgnoreCase() {
        XCTAssertEqual(titles(.nameAscending), ["alpha", "Beta", "Delta", "Gamma"])
        XCTAssertEqual(titles(.nameDescending), ["Gamma", "Delta", "Beta", "alpha"])
    }

    func testInstallDateOrdersPutOfferedPackagesLast() {
        XCTAssertEqual(titles(.newestInstalled), ["Gamma", "Beta", "alpha", "Delta"])
        XCTAssertEqual(titles(.oldestInstalled), ["alpha", "Beta", "Gamma", "Delta"])
    }

    func testRecommendedKeepsUpdatesFirst() {
        XCTAssertEqual(titles(.recommended), ["Gamma", "alpha", "Beta", "Delta"])
    }

    func testDashboardFirst() {
        let visible: Set<DashboardWidgetID> = [.package(WidgetPackageID(rawValue: "com.example.delta"))]
        XCTAssertEqual(titles(.onDashboardFirst, visible: visible), ["Delta", "alpha", "Beta", "Gamma"])
    }

    func testChoiceIsRememberedAndUnknownValueFallsBack() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "WidgetLibrarySortOrderTests.\(UUID().uuidString)"))
        let preferences = WidgetMarketplacePreferences(defaults: defaults)
        XCTAssertEqual(preferences.librarySortOrder, .recommended)
        preferences.librarySortOrder = .newestInstalled
        XCTAssertEqual(WidgetMarketplacePreferences(defaults: defaults).librarySortOrder, .newestInstalled)
        defaults.set("bogus", forKey: "widgetLibrarySortOrder")
        XCTAssertEqual(preferences.librarySortOrder, .recommended)
    }

    func testInstalledItemsCarryTheirInstallDate() {
        let record = PackageWidgetTestFixture.record()
        XCTAssertEqual(WidgetLibraryPackageItem.items(from: [record]).first?.installedAt, record.installedAt)
    }
}
