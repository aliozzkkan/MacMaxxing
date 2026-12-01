import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Item 29: on a screen without a notch (`safeAreaInsets.top == 0`, `usesNotchConnector == false`) the island
/// hangs below the menu bar as a floating rounded island with the same tabs.
@MainActor
final class IslandNoNotchRenderingTests: LocalizedTestCase {
    private func settings() -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: AppSettings.default.refreshIntervalSeconds,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardAppearance: DashboardAppearance(
                backgroundColor: DashboardAppearance.default.backgroundColor,
                widgetColor: DashboardAppearance.default.widgetColor,
                buttonColor: DashboardAppearance.default.buttonColor,
                borderColor: DashboardAppearance.default.borderColor,
                liquidGlass: LiquidGlassAppearance(isEnabled: true, material: .deep, usesIslandLayout: true)
            )
        )
    }

    private func render(_ settings: AppSettings, notch: Bool) throws -> (NSBitmapImageRep, CGSize) {
        let grid = IslandLayoutMetrics.gridSize(settings: settings)
        let body = IslandLayoutMetrics.windowBodySize(gridSize: grid)
        let connector = notch
            ? CGFloat(NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: Double(body.width)).height)
            : 0
        let view = MacMaxxingNotchPanelView(
            settings: settings,
            onRefresh: {}, onSettings: {}, onClose: {}, onQuit: {},
            onFilesDropped: { _ in }, onHoverChanged: { _ in },
            onWidgetVisibilityChanged: { _, _ in }, onWidgetSizeChanged: { _, _ in },
            onWidgetPlacementChanged: { _, _ in }, onOpenWidgetLibrary: { _ in },
            onSettingsSave: { _ in },
            dashboardPanelWidth: body.width,
            usesNotchConnector: notch,
            reveal: NotchRevealModel()
        )
        let window = IslandLayoutMetrics.windowSize(gridSize: grid, connectorHeight: connector)
        let size = NSSize(width: window.width, height: window.height)
        return (try renderTestBitmap(AnyView(view), size: size, scale: 2), CGSize(width: size.width, height: size.height))
    }

    private func alpha(_ bitmap: NSBitmapImageRep, x: Int, y: Int) -> CGFloat {
        bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
    }

    private func bounds(_ bitmap: NSBitmapImageRep, rows: Range<Int>, threshold: CGFloat = 0.12) -> (minX: Int, maxX: Int, minY: Int)? {
        var minX = Int.max, maxX = -1, minY = Int.max
        for y in rows {
            for x in 0..<bitmap.pixelsWide where alpha(bitmap, x: x, y: y) > threshold {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y)
            }
        }
        return maxX >= 0 ? (minX, maxX, minY) : nil
    }

    private func writePreview(_ bitmap: NSBitmapImageRep, name: String) {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name).png"))
    }

    func testFloatingIslandOnNotchlessScreenKeepsTabsAndRoundedTopCorners() throws {
        let shared = IslandModel.shared
        let previousTab = shared.selectedTab
        defer { shared.selectedTab = previousTab }
        let settings = settings()
        let grid = IslandLayoutMetrics.gridSize(settings: settings)

        for tab in [IslandTab.widgets, .home, .media] {
            shared.selectedTab = tab
            let (bitmap, window) = try render(settings, notch: false)
            let body = shared.bodySize(gridSize: grid)
            let islandRows = 0..<Int((body.height - 1) * 2)
            let island = try XCTUnwrap(bounds(bitmap, rows: islandRows), "\(tab)")
            // No flare: the floating island is exactly the body width, centred, with rounded top corners.
            XCTAssertEqual(CGFloat(island.maxX - island.minX + 1) / 2, body.width, accuracy: 3, "\(tab): width")
            XCTAssertEqual(CGFloat(island.minX + island.maxX + 1) / 4, window.width / 2, accuracy: 1.5, "\(tab): centred")
            XCTAssertEqual(CGFloat(island.minY) / 2, 0, accuracy: 0.6, "\(tab): top row used")
            XCTAssertLessThan(alpha(bitmap, x: island.minX, y: 0), 0.3, "\(tab): top-left corner must be rounded")
            XCTAssertLessThan(alpha(bitmap, x: island.maxX, y: 0), 0.3, "\(tab): top-right corner must be rounded")
            XCTAssertGreaterThan(alpha(bitmap, x: bitmap.pixelsWide / 2, y: 2), 0.3, "\(tab): top edge is solid mid-width")
            // The same tab bar floats below the island.
            let barRows = Int((body.height + IslandLayoutMetrics.tabBarGap + 2) * 2)..<Int((body.height + IslandLayoutMetrics.tabBarReserve - 2) * 2)
            let bar = try XCTUnwrap(bounds(bitmap, rows: barRows, threshold: 0.6), "\(tab): tab bar missing")
            XCTAssertEqual(CGFloat(bar.maxX - bar.minX + 1) / 2, IslandTabBar.size.width, accuracy: 4, "\(tab)")
            writePreview(bitmap, name: "panel-nonotch-\(tab)")
        }
    }
}
