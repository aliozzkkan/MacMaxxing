import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

@MainActor
final class PackageWidgetTileRenderingTests: LocalizedTestCase {
    private static let popupSize = NSSize(width: 600, height: NotchPanelLayout.dashboardPopupHeight)

    func testMissingPackageRendersUnavailableTile() throws {
        let missing = DashboardWidgetID.package(WidgetPackageID(rawValue: "com.example.not-installed"))
        let page = PackageWidgetTestFixture.page(widgets: [missing])
        let instance = WidgetInstanceID(pageID: page.id, widget: missing)
        let host = PackageWidgetHost(
            registry: WidgetCapabilityRegistry(),
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: PackageWidgetStorage(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("PackageTileRendering-\(UUID().uuidString)"))
        )

        host.sync(pages: [page], records: [], settings: [:])

        let model = try XCTUnwrap(host.tiles[instance])
        XCTAssertEqual(model.status, .failed("Widget kullanılamıyor"))
        XCTAssertTrue(host.activeInstances.isEmpty, "No runtime for a package that is not installed")
        for size in [AppWidgetSize.twoByTwo, .twoByFour, .fourByOne] {
            let tile = PackageWidgetInstanceView(instance: instance, size: size, onOpenDetails: {})
                .environment(\.packageWidgetHost, host)
            let image = try render(AnyView(tile), size: frameSize(for: size))
            XCTAssertGreaterThan(foregroundPixelCount(image), 150, "\(size.rawValue): unavailable panel drew nothing")
            XCTAssertEqual(foregroundPixelsOutsideSafeInset(image, size: size), 0, size.rawValue)
            try writePreview(image, name: "package-unavailable-\(size.rawValue)")
        }
        // Without any host (previews, other windows) the tile still renders the same state.
        let detached = try render(AnyView(PackageWidgetInstanceView(instance: instance, size: .twoByTwo, onOpenDetails: {})),
                                  size: frameSize(for: .twoByTwo))
        XCTAssertGreaterThan(foregroundPixelCount(detached), 150)
    }

    func testPackageTileFitsAllSupportedSizes() throws {
        let long = String(repeating: "Çok uzun bir paket metni ", count: 6)
        guard case .object(var longState) = PackageWidgetTestFixture.sampleState else { return XCTFail("fixture state") }
        longState["summary"] = .string(long)
        longState["status"] = .string(long)

        for size in PackageWidgetTestFixture.sizes {
            XCTAssertNotNil(PackageWidgetTestFixture.envelope().views[size.rawValue], size.rawValue)
            let frame = frameSize(for: size)
            let states: [(String, PackageTileModel)] = [
                ("filled", PackageWidgetTestFixture.runningModel()),
                ("long", PackageWidgetTestFixture.runningModel(state: .object(longState))),
                ("loading", PackageWidgetTestFixture.runningModel(status: .starting)),
                ("failed", PackageWidgetTestFixture.runningModel(status: .failed("Widget bir hata verdi"))),
                ("suspended", PackageWidgetTestFixture.runningModel(status: .suspended(until: Date(timeIntervalSince1970: 0))))
            ]
            for (name, model) in states {
                for fontScale in [1.0, 1.4] {
                    let tile = PackageWidgetTile(
                        model: model,
                        size: size,
                        surface: .card,
                        onAction: { _, _ in },
                        onOpenDetails: {},
                        fontScale: fontScale
                    )
                    let image = try render(AnyView(tile), size: frame)
                    XCTAssertEqual(image.pixelsWide, Int(frame.width * 2), size.rawValue)
                    XCTAssertEqual(
                        foregroundPixelsOutsideSafeInset(image, size: size), 0,
                        "\(size.rawValue) \(name) @\(fontScale): content crosses the safe inset"
                    )
                    XCTAssertGreaterThan(foregroundPixelCount(image), 300, "\(size.rawValue) \(name): tile drew nothing")
                    // The header row and the content both draw: the lower half is not empty.
                    XCTAssertGreaterThan(
                        foregroundPixelCount(image, yRange: 0.45...1), 40,
                        "\(size.rawValue) \(name): content area is empty"
                    )
                    try writePreview(image, name: "package-\(size.rawValue)-\(name)-\(Int(fontScale * 100))")
                }
            }
        }
    }

    func testDetailRendersAtPopupHeightInFilledLoadingAndFailedStates() throws {
        let long = String(repeating: "Uzun açıklama metni ", count: 12)
        guard case .object(var longState) = PackageWidgetTestFixture.sampleState else { return XCTFail("fixture state") }
        longState["summary"] = .string(long)
        let states: [(String, PackageTileModel)] = [
            ("filled", PackageWidgetTestFixture.runningModel()),
            ("long", PackageWidgetTestFixture.runningModel(state: .object(longState))),
            ("loading", PackageWidgetTestFixture.runningModel(status: .starting)),
            ("failed", PackageWidgetTestFixture.runningModel(status: .failed("Widget bir hata verdi"))),
            ("unavailable", .unavailable(PackageWidgetTestFixture.packageID))
        ]
        for (name, model) in states {
            let detail = PackageWidgetTile(
                model: model,
                size: .fourByFour,
                surface: .detail,
                onAction: { _, _ in },
                onOpenDetails: {},
                onClose: {}
            )
            let image = try render(AnyView(detail), size: Self.popupSize)
            XCTAssertGreaterThan(foregroundPixelCount(image), 500, "\(name): detail drew nothing")
            XCTAssertEqual(foregroundPixelsInEdgeBand(image, points: 12), 0, "\(name): detail content reaches the popup edge")
            XCTAssertGreaterThan(foregroundPixelCount(image, yRange: 0.3...1), 100, "\(name): detail body is empty")
            try writePreview(image, name: "package-detail-\(name)")
        }
    }

    func testSettingsPopupRendersPackageSettingsAndSizes() throws {
        let content = PackageWidgetSettingsContent(
            model: PackageWidgetTestFixture.runningModel(),
            size: .threeByTwo,
            allowedSizes: PackageWidgetTestFixture.sizes,
            accent: .blue,
            preferences: WidgetPreferences(),
            onAction: { _, _ in },
            onPreferencesChanged: { _ in },
            onReset: {},
            onClose: {},
            onSizeChanged: { _ in }
        )
        let size = NSSize(width: 320, height: NotchPanelLayout.dashboardPopupHeight)
        let image = try render(AnyView(content), size: size)
        XCTAssertGreaterThan(foregroundPixelCount(image), 500)
        XCTAssertEqual(foregroundPixelsInEdgeBand(image, points: 12), 0)
        try writePreview(image, name: "package-settings-popup")
    }

    func testSanitizedLayoutKeepsPackageWithinDeclaredSizes() {
        let packageID = PackageWidgetTestFixture.packageID
        let presentations = [packageID: PackageWidgetTestFixture.envelope().manifest.presentation]
        let package = DashboardWidgetID.package(packageID)
        // A full 4x2 canvas forces fitting to shrink something; the package may only shrink to declared sizes.
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [package, .legacy("calendar")],
            widgetSizes: [package: .fourByTwo, .legacy("calendar"): .twoByTwo],
            widgetPlacements: [package: .init(column: 0, row: 0), .legacy("calendar"): .init(column: 4, row: 0)],
            canvasSize: .init(columns: 5, rows: 2),
            preferredWidget: .legacy("calendar"),
            packages: presentations
        )
        let size = settings.widgetSizes[package]
        XCTAssertNotNil(size)
        XCTAssertTrue(PackageWidgetTestFixture.sizes.contains(size ?? .oneByOne), "package shrank to \(size?.rawValue ?? "nil")")
        XCTAssertNotNil(settings.widgetPlacements[package])

        let fresh = AppSettings.sanitized(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: [package], widgetSizes: [:], widgetPlacements: [:],
            canvasSize: .default, packages: presentations
        )
        XCTAssertEqual(fresh.widgetSizes[package], .threeByTwo, "Default size comes from the presentation")

        let undeclared = AppSettings.sanitized(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: [package], widgetSizes: [package: .oneByOne], widgetPlacements: [:],
            canvasSize: .default, packages: presentations
        )
        XCTAssertEqual(undeclared.widgetSizes[package], .threeByTwo, "An undeclared stored size falls back to the default")
        XCTAssertEqual(
            WidgetCatalog.allowedSizes(for: package, canvasSize: .init(columns: 8, rows: 4), packages: presentations),
            PackageWidgetTestFixture.sizes
        )
    }

    func testCanvasDrawsPlacedPackageThroughHost() async throws {
        let package = DashboardWidgetID.package(PackageWidgetTestFixture.packageID)
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: [package], widgetSizes: [package: .fourByTwo],
            widgetPlacements: [package: .init(column: 4, row: 2)],
            canvasSize: .init(columns: 8, rows: 4),
            packages: [PackageWidgetTestFixture.packageID: PackageWidgetTestFixture.envelope().manifest.presentation]
        )
        let placement = try XCTUnwrap(settings.widgetPlacements[package])
        let host = PackageWidgetHost(
            registry: WidgetCapabilityRegistry(),
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: PackageWidgetStorage(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("PackageCanvas-\(UUID().uuidString)")),
            languages: { ["tr"] }
        )
        host.sync(pages: settings.dashboardPages, records: [PackageWidgetTestFixture.record()], settings: [:])
        let instance = WidgetInstanceID(pageID: settings.activeDashboardPageID, widget: package)
        let deadline = Date().addingTimeInterval(5)
        while host.tiles[instance]?.state["summary"] == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertEqual(host.tiles[instance]?.status, .running)

        let width = CGFloat(NotchPanelLayout.dashboardPanelSize(for: settings.canvasSize).width)
            - CGFloat(NotchPanelLayout.dashboardHorizontalPadding)
        let height = IslandDashboardCanvasMetrics.height(availableWidth: width, for: settings.canvasSize)
        var opened: WidgetInstanceID?
        let canvas = IslandWidgetCanvas(
            interaction: DashboardLayoutInteraction(),
            settings: settings,
            availableWidth: width,
            onWidgetSizeChanged: { _, _ in }, onWidgetVisibilityChanged: { _, _ in },
            draggedWidget: .constant(nil), onPlacementChanged: { _, _ in },
            onOpenWidgetLibraryAtSlot: { _ in }, onWidgetSettings: { _ in },
            fileDropTargeted: .constant(false),
            onOpenPackageDetails: { opened = $0 }
        )
        .environment(\.packageWidgetHost, host)
        let image = try render(AnyView(canvas), size: NSSize(width: width, height: height))

        let unit = IslandDashboardCanvasMetrics.unitWidth(availableWidth: width, canvasSize: settings.canvasSize)
        let row = IslandDashboardCanvasMetrics.rowHeight(availableWidth: width, for: settings.canvasSize)
        let x0 = Double(CGFloat(placement.column) * (unit + IslandDashboardCanvasMetrics.gridGap) / width)
        let y0 = Double(CGFloat(placement.row) * (row + IslandDashboardCanvasMetrics.gridRowGap) / height)
        XCTAssertGreaterThan(
            foregroundPixelCount(image, xRange: x0...1, yRange: y0...1), 600,
            "The package tile is drawn at its placement"
        )
        XCTAssertLessThan(
            foregroundPixelCount(image, xRange: 0...max(0, x0 - 0.02), yRange: 0...1), 20,
            "Nothing else is drawn on the canvas"
        )
        XCTAssertNil(opened)
        try writePreview(image, name: "package-canvas")
        host.stopAll()
    }

    // MARK: Helpers

    private func render(_ view: AnyView, size: NSSize) throws -> NSBitmapImageRep {
        try renderTestBitmap(AnyView(view.environment(\.colorScheme, .dark)), size: size)
    }

    private func frameSize(for size: AppWidgetSize) -> NSSize {
        let span = WidgetGridLayout.span(for: size)
        let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
        let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
        return NSSize(
            width: CGFloat(span.columns) * unit + CGFloat(max(0, span.columns - 1)) * gap,
            height: CGFloat(span.rows) * unit + CGFloat(max(0, span.rows - 1)) * gap
        )
    }

    private func isForeground(_ color: NSColor?) -> Bool {
        guard let color = color?.usingColorSpace(.deviceRGB) else { return false }
        return color.alphaComponent > 0.5 && max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36
    }

    private func foregroundPixelCount(
        _ image: NSBitmapImageRep,
        xRange: ClosedRange<Double> = 0...1,
        yRange: ClosedRange<Double> = 0...1
    ) -> Int {
        let width = Double(image.pixelsWide), height = Double(image.pixelsHigh)
        var count = 0
        for y in Int(yRange.lowerBound * height)..<Int(yRange.upperBound * height) {
            for x in Int(xRange.lowerBound * width)..<Int(xRange.upperBound * width)
            where isForeground(image.colorAt(x: x, y: y)) { count += 1 }
        }
        return count
    }

    /// Foreground pixels inside the `safeContentInset` band of a real-size tile (outer 2 pt border excluded).
    private func foregroundPixelsOutsideSafeInset(_ image: NSBitmapImageRep, size: AppWidgetSize) -> Int {
        let scale = CGFloat(image.pixelsWide) / frameSize(for: size).width
        let inset = Int((WidgetSurfaceMetrics.safeContentInset(for: size) * scale).rounded(.down))
        return foregroundPixels(image, inset: inset, border: Int((2 * scale).rounded(.up)))
    }

    private func foregroundPixelsInEdgeBand(_ image: NSBitmapImageRep, points: CGFloat) -> Int {
        let scale = CGFloat(image.pixelsWide) / image.size.width
        // 3 pt: the popup's own rounded border stroke is surface, not content.
        return foregroundPixels(image, inset: Int(points * scale), border: Int((3 * scale).rounded(.up)))
    }

    private func foregroundPixels(_ image: NSBitmapImageRep, inset: Int, border: Int) -> Int {
        var count = 0
        for y in border..<(image.pixelsHigh - border) {
            for x in border..<(image.pixelsWide - border)
            where (x < inset || x >= image.pixelsWide - inset || y < inset || y >= image.pixelsHigh - inset)
                && isForeground(image.colorAt(x: x, y: y)) {
                count += 1
            }
        }
        return count
    }

    private func writePreview(_ image: NSBitmapImageRep, name: String) throws {
        guard let outputPath = ProcessInfo.processInfo.environment["MACMAXXING_UI_RENDER_OUTPUT"] else { return }
        let outputURL = URL(fileURLWithPath: outputPath, isDirectory: true)
        try FileManager.default.createDirectory(at: outputURL, withIntermediateDirectories: true)
        let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
        try data.write(to: outputURL.appendingPathComponent("\(name).png"), options: .atomic)
    }
}
