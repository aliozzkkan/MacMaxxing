import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Liquid Glass panel yüzeyini ve çentikten büyüme şeklini gerçek panel ölçüleriyle sınar.
final class LiquidGlassPanelRenderingTests: LocalizedTestCase {
    private func settings(liquidGlass: LiquidGlassAppearance) -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: AppSettings.default.refreshIntervalSeconds,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardAppearance: DashboardAppearance(
                backgroundColor: DashboardAppearance.default.backgroundColor,
                widgetColor: DashboardAppearance.default.widgetColor,
                buttonColor: DashboardAppearance.default.buttonColor,
                borderColor: DashboardAppearance.default.borderColor,
                liquidGlass: liquidGlass
            )
        )
    }

    @MainActor
    private func renderPanel(_ settings: AppSettings) throws -> NSBitmapImageRep {
        let width = NotchPanelLayout.dashboardPanelSize(for: settings.canvasSize, pageCount: settings.dashboardPages.count).width
        let body = NotchPanelLayout.dashboardPanelSize(for: settings.canvasSize, pageCount: settings.dashboardPages.count)
        let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: width)
        let view = MacMaxxingNotchPanelView(
            settings: settings,
            onRefresh: {}, onSettings: {}, onClose: {}, onQuit: {},
            onFilesDropped: { _ in }, onHoverChanged: { _ in },
            onWidgetVisibilityChanged: { _, _ in }, onWidgetSizeChanged: { _, _ in },
            onWidgetPlacementChanged: { _, _ in }, onOpenWidgetLibrary: { _ in },
            onSettingsSave: { _ in },
            dashboardPanelWidth: CGFloat(width),
            usesNotchConnector: true,
            reveal: NotchRevealModel()
        )
        return try renderTestBitmap(
            AnyView(view),
            size: NSSize(width: width, height: body.height + metrics.height),
            scale: 1
        )
    }

    private func opaquePixelCount(_ bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                count += 1
            }
        }
        return count
    }

    @MainActor
    func testPanelRendersWithGlassOffAndOn() throws {
        let configurations: [(String, LiquidGlassAppearance)] = [
            ("kapalı", LiquidGlassAppearance(isEnabled: false)),
            ("derin", LiquidGlassAppearance(isEnabled: true, material: .deep)),
            ("şeffaf", LiquidGlassAppearance(isEnabled: true, material: .clear))
        ]
        for (name, appearance) in configurations {
            let bitmap = try renderPanel(settings(liquidGlass: appearance))
            XCTAssertGreaterThan(opaquePixelCount(bitmap), 100, "\(name) çıktısı boş olmamalı")
        }
    }

    func testMorphShapeInterpolatesBetweenCollapsedAndFullBounds() {
        let rect = CGRect(x: 0, y: 0, width: 1_090, height: 300)
        let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: rect.width)
        let collapsed = CGSize(width: 190, height: 32)

        let start = NotchMorphShape(progress: 0, collapsedSize: collapsed, connectorMetrics: metrics)
        let startBounds = start.path(in: rect).boundingRect
        XCTAssertEqual(startBounds.width, collapsed.width, accuracy: 0.5)
        XCTAssertEqual(startBounds.height, collapsed.height, accuracy: 0.5)
        XCTAssertEqual(startBounds.midX, rect.midX, accuracy: 0.5)
        XCTAssertEqual(startBounds.minY, rect.minY, accuracy: 0.5)

        let end = NotchMorphShape(progress: 1, collapsedSize: collapsed, connectorMetrics: metrics)
        let full = DashboardNotchPanelShape(connectorMetrics: metrics, cornerRadius: 34).path(in: rect).boundingRect
        let endBounds = end.path(in: rect).boundingRect
        XCTAssertEqual(endBounds.minX, full.minX, accuracy: 0.01)
        XCTAssertEqual(endBounds.maxX, full.maxX, accuracy: 0.01)
        XCTAssertEqual(endBounds.minY, full.minY, accuracy: 0.01)
        XCTAssertEqual(endBounds.maxY, full.maxY, accuracy: 0.01)

        let middle = NotchMorphShape(progress: 0.5, collapsedSize: collapsed, connectorMetrics: metrics)
        let middleBounds = middle.path(in: rect).boundingRect
        XCTAssertGreaterThan(middleBounds.width, collapsed.width)
        XCTAssertLessThan(middleBounds.width, rect.width)

        // Yay aşımı (progress > 1) pencere sınırını aşmamalı.
        let overshoot = NotchMorphShape(progress: 1.08, collapsedSize: collapsed, connectorMetrics: metrics)
        XCTAssertLessThanOrEqual(overshoot.path(in: rect).boundingRect.width, rect.width + 0.01)
    }

    func testCollapsedSizeUsesNotchWidthOrFallback() {
        let withNotch = NotchMorphMotion.collapsedSize(notchWidth: 200, panelWidth: 1_000, connectorHeight: 32)
        XCTAssertEqual(withNotch, CGSize(width: 200, height: 32))
        let fallback = NotchMorphMotion.collapsedSize(notchWidth: nil, panelWidth: 1_000, connectorHeight: 10)
        XCTAssertEqual(fallback, CGSize(width: 220, height: 24))
        XCTAssertEqual(NotchMorphMotion.collapsedSize(notchWidth: nil, panelWidth: 300, connectorHeight: 0).width, 112)
    }
}
