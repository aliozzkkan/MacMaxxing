import AppKit
import MacMaxxingCore
@testable import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

final class WidgetCardGlassSurfaceRenderingTests: LocalizedTestCase {
    private static let sizes: [AppWidgetSize] = [.oneByOne, .twoByTwo, .twoByThree, .twoByFour]

    @MainActor
    private func card(_ style: WidgetCardSurfaceStyle) -> AnyView {
        AnyView(
            VStack(alignment: .leading, spacing: 8) {
                WidgetCardHeader(title: "Test", systemImage: "bolt.fill", accent: .orange, onOpenDetails: {})
                Spacer(minLength: 0)
            }
            .padding(14)
            .widgetCardSurface(accent: .orange, intensity: 0.055)
            .environment(\.widgetCardSurfaceStyle, style)
        )
    }

    @MainActor
    func testSolidAndGlassCardsRenderAtRealSizes() throws {
        for size in Self.sizes {
            let frame = renderTestDashboardFrameSize(for: size)
            let solid = try renderTestBitmap(card(.solid), size: frame)
            let glass = try renderTestBitmap(card(.glass), size: frame)
            let cx = solid.pixelsWide / 2, cy = solid.pixelsHigh * 3 / 4

            let solidAlpha = try XCTUnwrap(solid.colorAt(x: cx, y: cy)).alphaComponent
            let glassAlpha = try XCTUnwrap(glass.colorAt(x: cx, y: cy)).alphaComponent
            XCTAssertEqual(solidAlpha, 1, accuracy: 0.01, "\(size.rawValue) solid must stay opaque")
            XCTAssertEqual(glassAlpha, 0.55, accuracy: 0.06, "\(size.rawValue) glass fill is translucent")
            XCTAssertGreaterThan(renderTestForegroundPixelCount(glass), 20, "\(size.rawValue) glass header drew nothing")
            // Corners stay clipped to the card shape in both styles.
            XCTAssertLessThan(try XCTUnwrap(glass.colorAt(x: 0, y: 0)).alphaComponent, 0.1, size.rawValue)
            XCTAssertLessThan(try XCTUnwrap(solid.colorAt(x: 0, y: 0)).alphaComponent, 0.1, size.rawValue)
        }
    }

    @MainActor
    func testSolidStyleIsIdenticalToDefaultEnvironment() throws {
        let frame = renderTestDashboardFrameSize(for: .twoByThree)
        let defaultView = AnyView(
            VStack { WidgetCardHeader(title: "Test", systemImage: "bolt.fill", accent: .orange, onOpenDetails: {}); Spacer() }
                .padding(14)
                .widgetCardSurface(accent: .orange, intensity: 0.055)
        )
        let plain = try renderTestBitmap(defaultView, size: frame)
        let explicit = try renderTestBitmap(
            AnyView(
                VStack { WidgetCardHeader(title: "Test", systemImage: "bolt.fill", accent: .orange, onOpenDetails: {}); Spacer() }
                    .padding(14)
                    .widgetCardSurface(accent: .orange, intensity: 0.055)
                    .environment(\.widgetCardSurfaceStyle, .solid)
            ),
            size: frame
        )
        XCTAssertEqual(plain.tiffRepresentation, explicit.tiffRepresentation)
    }

    @MainActor
    func testPassiveGroupAndControlFillsAreRemovedOnlyInGlass() throws {
        func render(_ style: WidgetCardSurfaceStyle, _ content: AnyView) throws -> NSBitmapImageRep {
            try renderTestBitmap(
                AnyView(content.padding(10).environment(\.widgetCardSurfaceStyle, style)),
                size: NSSize(width: 160, height: 80)
            )
        }
        let panel = AnyView(ComponentKitPanel(title: nil, spacing: 4) { Color.clear.frame(height: 40) })
        // A point inside the panel's padding: filled in solid, empty in glass.
        let solidPanel = try render(.solid, panel)
        let glassPanel = try render(.glass, panel)
        XCTAssertGreaterThan(try XCTUnwrap(solidPanel.colorAt(x: 60, y: 90)).alphaComponent, 0.02)
        XCTAssertEqual(try XCTUnwrap(glassPanel.colorAt(x: 60, y: 90)).alphaComponent, 0, accuracy: 0.001)

        let button = AnyView(ComponentKitButton(title: "Aç", symbol: nil, accent: .white, fill: true, action: {}))
        let solidButton = try render(.solid, button)
        let glassButton = try render(.glass, button)
        // Centre of a full-width capsule: solid fill, glass hollow with a stroke at the rim.
        XCTAssertGreaterThan(try XCTUnwrap(solidButton.colorAt(x: 60, y: 80)).alphaComponent, 0.05)
        XCTAssertEqual(try XCTUnwrap(glassButton.colorAt(x: 60, y: 80)).alphaComponent, 0, accuracy: 0.001)
        XCTAssertGreaterThan(renderTestForegroundPixelCount(glassButton), 5)
    }
}
