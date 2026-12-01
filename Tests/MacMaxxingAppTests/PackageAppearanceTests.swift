import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Ruling 20 closed: package tiles honour the per-widget appearance preferences, and both
/// settings surfaces offer the shared appearance section for packages.
@MainActor
final class PackageAppearanceTests: LocalizedTestCase {
    private let size = AppWidgetSize.twoByTwo

    func testPackageTileUsesWidgetSurfaceColorAndOpacity() throws {
        var red = WidgetPreferences()
        red.textOptions[WidgetAppearancePreferences.surfaceColorKey] = "FF0000"
        let opaque = try surfacePixel(of: tile(appearance: red))
        XCTAssertGreaterThan(opaque.redComponent, 0.8, "the tile surface uses the widget colour")
        XCTAssertLessThan(opaque.greenComponent, 0.2)
        XCTAssertGreaterThan(opaque.alphaComponent, 0.9)

        var faded = red
        faded.integerOptions[WidgetAppearancePreferences.opacityPercentageKey] = 0
        XCTAssertLessThan(try surfacePixel(of: tile(appearance: faded)).alphaComponent, 0.1, "opacity 0 hides the surface")

        // Without an own colour the dashboard's widget colour from the environment applies.
        let inherited = try surfacePixel(of: AnyView(tile(appearance: WidgetPreferences()).environment(\.widgetSurfaceColor, .blue)))
        XCTAssertGreaterThan(inherited.blueComponent, 0.8)
        XCTAssertLessThan(inherited.redComponent, 0.2)
    }

    func testPackageFontScaleDoesNotScaleTitle() throws {
        var large = WidgetPreferences()
        large.integerOptions[WidgetTextSizing.optionKey] = WidgetTextSizing.allowedPercentageRange.upperBound
        let normal = try render(tile(appearance: WidgetPreferences()))
        let scaled = try render(tile(appearance: large))
        let headerBand = 0.0...Double((WidgetSurfaceMetrics.safeContentInset(for: size) + 22) / frame.height)
        XCTAssertEqual(
            pixelSignature(normal, yRange: headerBand), pixelSignature(scaled, yRange: headerBand),
            "the title row is identical at every content text size"
        )
        XCTAssertNotEqual(
            pixelSignature(normal, yRange: headerBand.upperBound...1), pixelSignature(scaled, yRange: headerBand.upperBound...1),
            "the content follows the widget's text size"
        )
    }

    func testBothSettingsSurfacesOfferAppearanceForPackages() throws {
        for available in [true, false] {
            let sections = PackageWidgetSettingsSection.sections(isAvailable: available)
            XCTAssertTrue(sections.contains(.appearance), "available: \(available)")
            XCTAssertTrue(sections.contains(.size), "available: \(available)")
            XCTAssertEqual(sections.contains(.content), available)
        }

        // The right-click panel draws the section for an installed and for a missing package.
        for model in [PackageWidgetTestFixture.runningModel(), .unavailable(PackageWidgetTestFixture.packageID)] {
            var changed: WidgetPreferences?
            let content = PackageWidgetSettingsContent(
                model: model,
                size: .threeByTwo,
                allowedSizes: PackageWidgetTestFixture.sizes,
                accent: .blue,
                preferences: WidgetPreferences(),
                onAction: { _, _ in },
                onPreferencesChanged: { changed = $0 },
                onReset: {},
                onClose: {},
                onSizeChanged: { _ in }
            )
            let popup = NSSize(width: 320, height: NotchPanelLayout.dashboardPopupHeight)
            let image = try renderTestBitmap(AnyView(content.environment(\.colorScheme, .dark)), size: popup)
            XCTAssertGreaterThan(opaqueCount(image), 1_000)
            XCTAssertNil(changed, "rendering changes nothing")
        }
        // The shared section edits exactly the appearance keys the tile reads.
        XCTAssertEqual(
            WidgetAppearanceSettingsSection.editedIntegerKeys,
            [WidgetAppearancePreferences.opacityPercentageKey, WidgetAppearancePreferences.detailOpacityPercentageKey, WidgetTextSizing.optionKey]
        )
        XCTAssertEqual(
            WidgetAppearanceSettingsSection.editedTextKeys,
            [WidgetAppearancePreferences.surfaceColorKey, WidgetAppearancePreferences.actionColorKey]
        )
    }

    func testEightByFourDeclaredByPackageIsOffered() {
        let id = WidgetPackageID(rawValue: "app.macmaxxing.media")
        let sizes: [AppWidgetSize] = [.twoByTwo, .twoByThree, .twoByFour, .eightByFour]
        let presentation = WidgetPackagePresentation(
            title: "Medya", summary: "", category: "media", systemImageName: "play",
            defaultSize: .twoByTwo, allowedSizes: sizes
        )
        let packages = [id: presentation]
        XCTAssertEqual(WidgetCatalog.allowedSizes(for: .package(id), packages: packages), sizes)
        XCTAssertTrue(WidgetCatalog.allowedSizes(for: .package(id), canvasSize: .init(columns: 8, rows: 4), packages: packages).contains(.eightByFour))
        XCTAssertFalse(WidgetCatalog.allowedSizes(for: .package(id), canvasSize: .init(columns: 6, rows: 4), packages: packages).contains(.eightByFour))
        // A package that does not declare it is never offered 8x4.
        let plain = WidgetPackagePresentation(
            title: "x", summary: "", category: "tools", systemImageName: "x",
            defaultSize: .twoByTwo, allowedSizes: [.twoByTwo, .twoByThree, .twoByFour]
        )
        XCTAssertFalse(WidgetCatalog.allowedSizes(for: .package(id), packages: [id: plain]).contains(.eightByFour))
    }

    // MARK: Helpers

    private var frame: NSSize {
        let span = WidgetGridLayout.span(for: size)
        let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
        let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
        return NSSize(
            width: CGFloat(span.columns) * unit + CGFloat(span.columns - 1) * gap,
            height: CGFloat(span.rows) * unit + CGFloat(span.rows - 1) * gap
        )
    }

    private func tile(appearance: WidgetPreferences) -> AnyView {
        AnyView(PackageWidgetTile(
            model: PackageWidgetTestFixture.runningModel(),
            size: size,
            surface: .card,
            onAction: { _, _ in },
            onOpenDetails: {},
            appearance: appearance
        ))
    }

    private func render(_ view: AnyView) throws -> NSBitmapImageRep {
        try renderTestBitmap(AnyView(view.environment(\.colorScheme, .dark)), size: frame)
    }

    /// A point in the left padding, vertically centred: only the card surface is drawn there.
    private func surfacePixel(of view: AnyView) throws -> NSColor {
        let image = try render(view)
        let scale = CGFloat(image.pixelsWide) / frame.width
        let color = image.colorAt(x: Int(5 * scale), y: Int(frame.height / 2 * scale))
        return try XCTUnwrap(color?.usingColorSpace(.deviceRGB))
    }

    private func pixelSignature(_ image: NSBitmapImageRep, yRange: ClosedRange<Double>) -> [Int] {
        let height = Double(image.pixelsHigh)
        var signature: [Int] = []
        for y in stride(from: Int(yRange.lowerBound * height), to: Int(min(1, yRange.upperBound) * height), by: 2) {
            var bright = 0
            for x in stride(from: 0, to: image.pixelsWide, by: 2) {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if max(color.redComponent, color.greenComponent, color.blueComponent) > 0.4, color.alphaComponent > 0.5 { bright += 1 }
            }
            signature.append(bright)
        }
        return signature
    }

    private func opaqueCount(_ image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                count += 1
            }
        }
        return count
    }
}
