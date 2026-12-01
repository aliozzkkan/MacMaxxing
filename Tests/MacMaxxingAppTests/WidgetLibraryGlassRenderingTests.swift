import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Item 32: with Liquid Glass on, the Widget Library window uses minimal glass cards, default SF and a
/// clean header; the solid look is untouched. Rendered at the window's minimum and default size.
@MainActor
final class WidgetLibraryGlassRenderingTests: LocalizedTestCase {
    private func settings(glass: Bool) -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: AppSettings.default.refreshIntervalSeconds,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardAppearance: DashboardAppearance(
                backgroundColor: DashboardAppearance.default.backgroundColor,
                widgetColor: DashboardAppearance.default.widgetColor,
                buttonColor: DashboardAppearance.default.buttonColor,
                borderColor: DashboardAppearance.default.borderColor,
                liquidGlass: LiquidGlassAppearance(isEnabled: glass, material: .deep)
            )
        )
    }

    private func items() -> [WidgetLibraryPackageItem] {
        let long = String(repeating: "Çok uzun bir pano paketi metni ", count: 5)
        let community = WidgetLibraryPackageItem(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: "com.example.glass-long"), version: "1.0.0",
                author: WidgetPackageAuthor(name: "Örnek"),
                presentation: WidgetPackagePresentation(
                    title: long, summary: long, category: "Araçlar", systemImageName: "gauge.with.dots.needle.33percent",
                    defaultSize: .twoByTwo, allowedSizes: PackageWidgetTestFixture.sizes
                )
            ),
            origin: .community
        )
        return WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record()]) + [community]
    }

    private func isForeground(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> Bool {
        guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
        return c.alphaComponent > 0.9 && max(c.redComponent, c.greenComponent, c.blueComponent) > 0.36
    }

    private func foregroundCount(_ image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 0..<image.pixelsHigh { for x in 0..<image.pixelsWide where isForeground(image, x, y) { count += 1 } }
        return count
    }

    private func render(_ view: AnyView, size: NSSize) throws -> NSBitmapImageRep {
        try renderTestBitmap(view, size: size)
    }

    private func writePreview(_ image: NSBitmapImageRep, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["MACMAXXING_PACKAGE_PREVIEW_DIR"] else { return }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? image.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("\(name).png"))
    }

    func testLibraryWindowRendersGlassAndSolidAtMinimumAndDefaultSize() throws {
        for (label, size) in [("min", NSSize(width: 720, height: 520)), ("default", NSSize(width: 880, height: 620))] {
            for glass in [true, false] {
                let view = IslandWidgetEditorPopup(settings: settings(glass: glass), onClose: {}, targetSlot: nil, packages: items())
                    .environment(\.colorScheme, .dark)
                let image = try render(AnyView(view), size: size)
                XCTAssertGreaterThan(foregroundCount(image), 500, "\(label) glass=\(glass): drew nothing")
                // Header and grid share the window padding: nothing bright reaches the left/right edge band.
                let scale = CGFloat(image.pixelsWide) / size.width
                var crossing = 0
                for y in 0..<image.pixelsHigh {
                    for x in 0..<image.pixelsWide where x < Int(20 * scale) || x >= image.pixelsWide - Int(10 * scale) {
                        if isForeground(image, x, y) { crossing += 1 }
                    }
                }
                // The 28 pt rounded window edge and its stroke live in the corners; allow only those.
                XCTAssertLessThan(crossing, 600, "\(label) glass=\(glass): content reaches the window edge")
                writePreview(image, name: "library-\(glass ? "glass" : "solid")-\(label)")
            }
        }
    }

    func testGlassCardIsMinimalWhileSolidCardKeepsItsFill() throws {
        let item = try XCTUnwrap(items().first)
        let surface = DashboardAppearance.default.widgetColor.swiftUIColor
        for style in [WidgetCardSurfaceStyle.glass, .solid] {
            let card = WidgetLibraryPackageCard(
                item: item, isVisible: true, isAddBlocked: false, size: .twoByTwo, slotSize: nil,
                accent: .mint, surfaceColor: surface, helpText: "",
                onAdd: {}, onRemove: {}, onSelectForSlot: {}
            )
            .environment(\.colorScheme, .dark)
            .environment(\.widgetCardSurfaceStyle, style)
            let fitting = NSHostingView(rootView: card.frame(width: 230)).fittingSize
            let image = try render(AnyView(card), size: NSSize(width: 230, height: fitting.height))
            // Interior near the bottom edge, below every control: the card's own fill shows there.
            let alpha = image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh - 6)?.alphaComponent ?? 0
            if style == .glass {
                XCTAssertLessThan(alpha, 0.12, "glass card has at most a faint neutral fill")
                // The outline is a thin white stroke on the edge.
                XCTAssertGreaterThan(image.colorAt(x: image.pixelsWide / 2, y: 0)?.alphaComponent ?? 0, 0.05)
            } else {
                XCTAssertGreaterThan(alpha, 0.15, "solid card keeps its fill")
            }
            writePreview(image, name: "library-card-\(style == .glass ? "glass" : "solid")")
        }
    }
}
