import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

/// The System Health package rendered by the real host: its script runs against the
/// `system.health` capability (with fixed readings) and the tile draws the resulting state.
@MainActor
final class SystemHealthDetailRenderingTests: LocalizedTestCase {
    private static let pageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!
    private static let instance = WidgetInstanceID(
        pageID: pageID,
        widget: .package(LegacyPackageMapping.systemHealthPackageID)
    )

    nonisolated(unsafe) private var storageDirectory: URL!

    override func setUp() {
        super.setUp()
        storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SystemHealthDetailRendering-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: storageDirectory)
        super.tearDown()
    }

    func testSystemHealthDetailRendersMeasuredResourcesAtDashboardPopupSize() async throws {
        let model = try await runningModel(read: { SystemHealthPackageMigrationTests.snapshot(cpu: 38, memory: 67) })
        let unavailable = PackageTileModel(
            title: model.title, symbol: model.symbol, accent: model.accent, envelope: model.envelope,
            state: model.state, status: .failed(L10n.tr("Widget kullanılamıyor")), locale: model.locale
        )
        let loading = PackageTileModel(
            title: model.title, symbol: model.symbol, accent: model.accent, envelope: model.envelope,
            state: .object([:]), status: .starting, locale: model.locale
        )
        let long = try await runningModel(read: {
            let text = String(repeating: "Çok uzun ölçüm ayrıntısı ", count: 6)
            let base = SystemHealthPackageMigrationTests.snapshot(cpu: 91, memory: 97, thermal: "Kritik")
            return OfficialWidgetSnapshot(
                primaryText: base.primaryText,
                secondaryText: text,
                rows: base.rows.map {
                    OfficialWidgetRow(id: $0.id, title: $0.title + " " + text, value: $0.value, detail: text, utilizationPercent: $0.utilizationPercent)
                }
            )
        })

        let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
        for (name, tile) in [("filled", model), ("unavailable", unavailable), ("loading", loading), ("long", long)] {
            let image = try renderTestBitmap(
                AnyView(PackageWidgetTile(
                    model: tile, size: .fourByFour, surface: .detail,
                    onAction: { _, _ in }, onOpenDetails: {}, onClose: {}
                )),
                size: size
            )
            XCTAssertEqual(image.pixelsWide, 1_200)
            XCTAssertEqual(image.pixelsHigh, 840)
            XCTAssertGreaterThan(Self.visiblePixelCount(in: image), 1_000, name)
            try writePreview(image, name: "new-detail-\(name)")
        }
    }

    func testSystemHealthCardRendersEverySupportedSizeFromRealState() async throws {
        let model = try await runningModel(read: { SystemHealthPackageMigrationTests.snapshot(cpu: 38, memory: 67) })
        for size in model.envelope.manifest.presentation.allowedSizes {
            let frame = Self.frameSize(for: size)
            let image = try renderTestBitmap(
                AnyView(PackageWidgetTile(model: model, size: size, surface: .card, onAction: { _, _ in }, onOpenDetails: {})),
                size: frame
            )
            XCTAssertEqual(Self.foregroundPixelsOutsideSafeInset(image, size: size, frame: frame), 0, "\(size.rawValue) crosses the safe inset")
            XCTAssertGreaterThan(Self.visiblePixelCount(in: image), 500, size.rawValue)
            try writePreview(image, name: "new-card-\(size.rawValue)")
        }
    }

    // MARK: Helpers

    /// Runs the bundled package against fixed readings and returns the tile the host publishes.
    private func runningModel(read: @escaping SystemHealthCapability.Reader) async throws -> PackageTileModel {
        let registry = WidgetCapabilityRegistry()
        await registry.register(SystemHealthCapability(interval: .seconds(60), read: read, alerts: { _, _ in }))
        let host = PackageWidgetHost(
            registry: registry,
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: PackageWidgetStorage(directory: storageDirectory),
            languages: { ["tr"] }
        )
        let record = InstalledPackageRecord(
            envelope: try SystemHealthPackageMigrationTests.pilotEnvelope(),
            origin: .bundled, installedAt: Date(), previousVersion: nil
        )
        host.sync(
            pages: [PackageWidgetTestFixture.page(id: Self.pageID, widgets: [Self.instance.widget])],
            records: [record],
            settings: [:]
        )
        let deadline = Date().addingTimeInterval(5)
        while host.tiles[Self.instance]?.state["summary"] == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let model = try XCTUnwrap(host.tiles[Self.instance])
        host.stopAll()
        await host.waitForLifecycle()
        return model
    }

    private static func frameSize(for size: AppWidgetSize) -> NSSize {
        let span = WidgetGridLayout.span(for: size)
        let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
        let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
        return NSSize(
            width: CGFloat(span.columns) * unit + CGFloat(max(0, span.columns - 1)) * gap,
            height: CGFloat(span.rows) * unit + CGFloat(max(0, span.rows - 1)) * gap
        )
    }

    /// Bright opaque pixels (text, rings, bars) inside the safe-inset band, excluding the 2 pt border.
    private static func foregroundPixelsOutsideSafeInset(_ image: NSBitmapImageRep, size: AppWidgetSize, frame: NSSize) -> Int {
        let scale = CGFloat(image.pixelsWide) / frame.width
        let inset = Int((WidgetSurfaceMetrics.safeContentInset(for: size) * scale).rounded(.down))
        let border = Int((2 * scale).rounded(.up))
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                let inBand = x < inset || y < inset || x >= image.pixelsWide - inset || y >= image.pixelsHigh - inset
                let onBorder = x < border || y < border || x >= image.pixelsWide - border || y >= image.pixelsHigh - border
                guard inBand, !onBorder, let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.alphaComponent > 0.5, max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36 {
                    count += 1
                }
            }
        }
        return count
    }

    private static func visiblePixelCount(in image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                count += 1
            }
        }
        return count
    }

    private func writePreview(_ image: NSBitmapImageRep, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_SYSTEM_HEALTH_DETAIL_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(image.representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
    }
}
