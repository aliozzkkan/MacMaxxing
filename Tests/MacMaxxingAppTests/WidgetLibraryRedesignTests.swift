import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Pure filtering/navigation logic of the Liquid Glass Widget Library.
final class WidgetLibraryFilterTests: XCTestCase {
    private func item(_ id: String, title: String, summary: String = "", category: String, catalog: Bool = false) -> WidgetLibraryPackageItem {
        WidgetLibraryPackageItem(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: id), version: "1.0.0", author: WidgetPackageAuthor(name: "Örnek"),
                presentation: WidgetPackagePresentation(
                    title: title, summary: summary, category: category, systemImageName: "gauge",
                    defaultSize: .twoByTwo, allowedSizes: [.twoByTwo]
                )
            ),
            origin: .bundled,
            isInstalled: !catalog,
            catalogEntry: catalog ? WidgetLibraryFilterTests.entry(id) : nil
        )
    }

    private static func entry(_ id: String) -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: id), version: "1.0.0", packagePath: "p", sha256: String(repeating: "a", count: 64),
            byteCount: 1, minimumHostVersion: "1.0.0", title: "t", summary: "s", category: "Araçlar", systemImageName: "gauge",
            author: WidgetPackageAuthor(name: "Örnek"), githubLogin: "x", isOfficial: false,
            sourceURL: URL(string: "https://example.com")!, capabilities: [], networkHosts: [],
            releaseNotes: [:], previewPaths: [:], publishedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private var items: [WidgetLibraryPackageItem] {
        [
            item("a.cpu", title: "İşlemci", summary: "CPU yükü", category: "Güç"),
            item("a.clip", title: "Pano", summary: "Kopyalananlar", category: "Üretkenlik"),
            item("a.music", title: "Müzik", summary: "Çalan parça", category: "Medya", catalog: true),
            item("a.tool", title: "Hesap", summary: "Hızlı işlem", category: "bilinmeyen")
        ]
    }

    func testChipsListOnlyPresentCategoriesInFixedOrder() {
        XCTAssertEqual(WidgetLibraryFilter.categoryChips(for: items), [.power, .productivity, .media, .tools])
        XCTAssertEqual(WidgetLibraryFilter.categoryChips(for: []), [])
        XCTAssertEqual(WidgetLibraryFilter.categoryChips(for: Array(items.prefix(1))), [.power])
    }

    private func embedded(_ id: String, minimumHost: String, installed: Bool = false) -> WidgetLibraryPackageItem {
        WidgetLibraryPackageItem(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: id), version: "1.0.0", minimumHostVersion: minimumHost,
                author: WidgetPackageAuthor(name: "Örnek"),
                presentation: WidgetPackagePresentation(
                    title: id, summary: "", category: "Araçlar", systemImageName: "gauge",
                    defaultSize: .twoByTwo, allowedSizes: [.twoByTwo]
                ),
                capabilities: [], allowedNetworkHosts: []
            ),
            origin: .bundled,
            isInstalled: installed
        )
    }

    func testNewScopeListsEmbeddedPackagesAddedAfterTheLaunchSet() {
        let list = items + [
            embedded("b.password", minimumHost: "2.0.2"),
            embedded("b.old", minimumHost: "2.0.0"),
            embedded("b.placed", minimumHost: "2.0.2", installed: true)
        ]
        XCTAssertEqual(WidgetLibraryFilter.apply(list, category: nil, search: "", scope: .newOnly).map(\.id.rawValue),
                       ["a.music", "b.password"])
    }

    func testCategorySearchAndScopeCombine() {
        XCTAssertEqual(WidgetLibraryFilter.apply(items, category: nil, search: "", scope: .all).count, 4)
        XCTAssertEqual(WidgetLibraryFilter.apply(items, category: .media, search: "", scope: .all).map(\.id.rawValue), ["a.music"])
        XCTAssertEqual(WidgetLibraryFilter.apply(items, category: nil, search: "  pano ", scope: .all).map(\.id.rawValue), ["a.clip"])
        XCTAssertEqual(WidgetLibraryFilter.apply(items, category: nil, search: "çalan", scope: .all).map(\.id.rawValue), ["a.music"])
        XCTAssertEqual(WidgetLibraryFilter.apply(items, category: nil, search: "", scope: .newOnly).map(\.id.rawValue), ["a.music"])
        XCTAssertTrue(WidgetLibraryFilter.apply(items, category: .power, search: "", scope: .newOnly).isEmpty)
        XCTAssertTrue(WidgetLibraryFilter.apply(items, category: .media, search: "yok böyle", scope: .newOnly).isEmpty)
        XCTAssertEqual(WidgetLibraryFilter.apply(items, category: .tools, search: "hesap", scope: .all).map(\.id.rawValue), ["a.tool"])
    }

    func testArrowNavigationStaysInsideTheGrid() {
        typealias Nav = WidgetLibraryNavigation
        XCTAssertNil(Nav.next(from: nil, direction: .right, count: 0, columns: 3))
        XCTAssertEqual(Nav.next(from: nil, direction: .down, count: 5, columns: 3), 0)
        XCTAssertEqual(Nav.next(from: 0, direction: .right, count: 5, columns: 3), 1)
        XCTAssertEqual(Nav.next(from: 0, direction: .left, count: 5, columns: 3), 0)
        XCTAssertEqual(Nav.next(from: 1, direction: .down, count: 5, columns: 3), 4)
        XCTAssertEqual(Nav.next(from: 2, direction: .down, count: 5, columns: 3), 2)
        XCTAssertEqual(Nav.next(from: 4, direction: .up, count: 5, columns: 3), 1)
        XCTAssertEqual(Nav.next(from: 4, direction: .right, count: 5, columns: 3), 4)
        XCTAssertEqual(Nav.columns(forWidth: 672), 2)
        XCTAssertEqual(Nav.columns(forWidth: 100), 1)
        XCTAssertEqual(Nav.columns(forWidth: 0), 1)
    }
}

/// Item 32: the library window in both sizes, both panel themes, glass on/off and every state.
@MainActor
final class WidgetLibraryRedesignRenderingTests: LocalizedTestCase {
    private func settings(glass: Bool, light: Bool) -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: AppSettings.default.refreshIntervalSeconds,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardAppearance: DashboardAppearance(
                backgroundColor: DashboardAppearance.default.backgroundColor,
                widgetColor: DashboardAppearance.default.widgetColor,
                buttonColor: DashboardAppearance.default.buttonColor,
                borderColor: DashboardAppearance.default.borderColor,
                liquidGlass: LiquidGlassAppearance(isEnabled: glass, material: .deep, panelTheme: light ? .light : .dark)
            )
        )
    }

    private func entry(_ id: String, official: Bool) -> WidgetCatalogEntry {
        let long = String(repeating: "Çok uzun bir özet metni ", count: 8)
        return WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: id), version: "2.0.0", packagePath: "p", sha256: String(repeating: "a", count: 64),
            byteCount: 1, minimumHostVersion: "1.0.0", title: long, summary: long, category: "Araçlar", systemImageName: "heart",
            author: WidgetPackageAuthor(name: "Örnek"), githubLogin: "x", isOfficial: official,
            sourceURL: URL(string: "https://example.com")!,
            capabilities: ["clipboard.history", "system.health", "calendar.events"],
            networkHosts: ["a-very-long-subdomain.api.example.com"],
            releaseNotes: [:], previewPaths: ["2x2": "p.png"], publishedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func filledItems() -> [WidgetLibraryPackageItem] {
        let official = entry("app.macmaxxing.redesign-official", official: true)
        let community = entry("com.example.redesign-community", official: false)
        let offer = WidgetUpdateOffer(
            entry: official, installedVersion: "1.0.0", newCapabilities: [], newHosts: [],
            needsHostUpdate: false, releaseNotes: "Notlar"
        )
        let updated = WidgetLibraryPackageItem(
            manifest: WidgetLibraryPackageItem.manifest(for: official), origin: .official, isInstalled: true,
            catalogEntry: official, isOfficial: true, updateOffer: offer, canRollBack: true
        )
        let offered = WidgetLibraryPackageItem(
            manifest: WidgetLibraryPackageItem.manifest(for: community), origin: .community, isInstalled: false,
            catalogEntry: community, isOfficial: false
        )
        return WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record()]) + [updated, offered]
    }

    private enum LibraryState: String, CaseIterable {
        case filled, updateAvailable, emptyLibrary, loading, offlineEmpty, offlineWithItems, errorEmpty
    }

    private func popup(_ state: LibraryState, glass: Bool, light: Bool) -> AnyView {
        let settings = settings(glass: glass, light: light)
        let view: IslandWidgetEditorPopup
        switch state {
        case .filled:
            view = IslandWidgetEditorPopup(settings: settings, onClose: {}, targetSlot: nil, packages: filledItems(), developerModeEnabled: true)
        case .updateAvailable:
            view = IslandWidgetEditorPopup(settings: settings, onClose: {}, targetSlot: nil, packages: filledItems(), statusText: "Güncelleme kuruldu", offersDeveloperPanel: true)
        case .emptyLibrary:
            // No package at all and a live catalog: the plain empty state.
            view = IslandWidgetEditorPopup(settings: settings, onClose: {}, targetSlot: nil, packages: [])
        case .loading:
            view = IslandWidgetEditorPopup(settings: settings, onClose: {}, targetSlot: nil, packages: [], catalogState: .loading)
        case .offlineEmpty:
            view = IslandWidgetEditorPopup(settings: settings, onClose: {}, targetSlot: nil, packages: [], catalogState: .offline)
        case .offlineWithItems:
            view = IslandWidgetEditorPopup(settings: settings, onClose: {}, targetSlot: nil, packages: filledItems(), catalogState: .offline)
        case .errorEmpty:
            view = IslandWidgetEditorPopup(settings: settings, onClose: {}, targetSlot: nil, packages: [], catalogState: .failed)
        }
        return AnyView(view.environment(\.colorScheme, light ? .light : .dark))
    }

    /// Content bright (dark panel) or dark (light panel) enough to be ink.
    private func isInk(_ image: NSBitmapImageRep, _ x: Int, _ y: Int, light: Bool) -> Bool {
        guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.9 else { return false }
        let peak = max(c.redComponent, c.greenComponent, c.blueComponent)
        return light ? peak < 0.35 : peak > 0.36
    }

    private func inkCount(_ image: NSBitmapImageRep, light: Bool, region: (Int, Int) -> Bool) -> Int {
        var count = 0
        for y in 0..<image.pixelsHigh { for x in 0..<image.pixelsWide where region(x, y) && isInk(image, x, y, light: light) { count += 1 } }
        return count
    }

    private func writePreview(_ image: NSBitmapImageRep, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["MACMAXXING_PACKAGE_PREVIEW_DIR"] else { return }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? image.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("\(name).png"))
    }

    func testLibraryRendersEveryStateWithoutOverflow() throws {
        for (sizeName, size) in [("min", NSSize(width: 720, height: 520)), ("default", NSSize(width: 880, height: 620))] {
            for light in [false, true] {
                for glass in [true, false] {
                    for state in LibraryState.allCases {
                        let name = "\(state.rawValue) \(sizeName) \(light ? "light" : "dark") glass=\(glass)"
                        // The library is a plain surface that follows the panel theme, with or without glass.
                        let effectiveLight = light
                        let image = try renderTestBitmap(popup(state, glass: glass, light: light), size: size)
                        let scale = CGFloat(image.pixelsWide) / size.width
                        XCTAssertGreaterThan(inkCount(image, light: effectiveLight) { _, _ in true }, 300, "\(name): drew nothing")
                        // Content shares the 24 pt window padding: nothing reaches the left/right edge bands
                        // (the rounded corners and their stroke are allowed for).
                        let crossing = inkCount(image, light: effectiveLight) { x, y in
                            (x < Int(18 * scale) || x >= image.pixelsWide - Int(10 * scale))
                                && y > Int(34 * scale) && y < image.pixelsHigh - Int(34 * scale)
                        }
                        XCTAssertLessThan(crossing, 200, "\(name): content reaches the window edge")
                        writePreview(image, name: "library-redesign-\(state.rawValue)-\(sizeName)-\(light ? "light" : "dark")-\(glass ? "glass" : "solid")")
                    }
                }
            }
        }
    }

    func testCardsStayInsideTheNarrowestColumnInBothThemes() throws {
        for light in [false, true] {
            for item in filledItems() {
                let card = WidgetLibraryPackageCard(
                    item: item, isVisible: true, isAddBlocked: false, size: .twoByTwo, slotSize: nil,
                    accent: .mint, surfaceColor: DashboardAppearance.default.widgetColor.swiftUIColor, helpText: "",
                    onAdd: {}, onRemove: {}, onSelectForSlot: {}, isFocused: true
                )
                .environment(\.widgetCardSurfaceStyle, .glass)
                .environment(\.widgetPanelIsLight, light)
                .environment(\.colorScheme, light ? .light : .dark)
                let fitting = NSHostingView(rootView: card.frame(width: 230)).fittingSize
                XCTAssertLessThanOrEqual(fitting.width, 230.5, "\(item.id.rawValue): wider than its column")
                XCTAssertLessThan(fitting.height, 900)
            }
        }
    }
}
