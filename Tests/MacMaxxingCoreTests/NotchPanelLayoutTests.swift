import XCTest
@testable import MacMaxxingCore

final class NotchPanelLayoutTests: LocalizedTestCase {
    func testNotchedScreenConnectsDashboardToNotchWithoutExtraGap() {
        XCTAssertEqual(NotchPanelLayout.dashboardTopGap(topSafeAreaInset: 32), -2)
    }

    func testNotchlessScreenKeepsExistingDashboardGap() {
        XCTAssertEqual(NotchPanelLayout.dashboardTopGap(topSafeAreaInset: 0), 10)
    }

    func testDashboardCanvasHeightComesFromSelectedRows() {
        XCTAssertEqual(
            NotchPanelLayout.dashboardCanvasHeight(for: WidgetCanvasSize(columns: 8, rows: 2)),
            171
        )
        XCTAssertEqual(
            NotchPanelLayout.dashboardCanvasHeight(for: WidgetCanvasSize(columns: 8, rows: 3)),
            260.5
        )
        XCTAssertEqual(
            NotchPanelLayout.dashboardCanvasHeight(for: WidgetCanvasSize(columns: 8, rows: 4)),
            350
        )
    }

    func testDashboardPanelSizeComesFromCanvasGrid() {
        XCTAssertEqual(
            NotchPanelLayout.dashboardPanelSize(for: WidgetCanvasSize(columns: 8, rows: 2)),
            NotchPanelDashboardSize(width: 732, height: 195)
        )
        XCTAssertEqual(
            NotchPanelLayout.dashboardPanelSize(for: WidgetCanvasSize(columns: 10, rows: 4)),
            NotchPanelDashboardSize(width: 911, height: 374)
        )
        XCTAssertEqual(
            NotchPanelLayout.dashboardPanelSize(for: WidgetCanvasSize(columns: 16, rows: 4)),
            NotchPanelDashboardSize(width: 1448, height: 374)
        )
    }

    func testMultiplePagesReserveFooterWithoutShrinkingWidgetCanvas() {
        for canvas in WidgetCanvasSize.allowed {
            let single = NotchPanelLayout.dashboardPanelSize(for: canvas)
            for count in [2, 8] {
                let multiple = NotchPanelLayout.dashboardPanelSize(for: canvas, pageCount: count)
                XCTAssertEqual(multiple.width, single.width)
                let footerHeight = NotchPanelLayout.dashboardPageIndicatorGap + NotchPanelLayout.dashboardPageIndicatorHeight
                XCTAssertEqual(multiple.height - single.height, footerHeight)
                XCTAssertEqual(multiple.height - NotchPanelLayout.dashboardContentTopPadding
                    - NotchPanelLayout.dashboardContentBottomPadding - footerHeight,
                    NotchPanelLayout.dashboardCanvasHeight(for: canvas))
            }
        }
    }

    func testNotchConnectorScalesWithDashboardWidth() {
        let compact = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: 500)
        let medium = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: 1_090)
        let wide = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: 1_448)

        XCTAssertEqual(compact, DashboardNotchConnectorMetrics(
            height: 28,
            bridgeWidth: 100,
            shoulderWidth: 100
        ))
        XCTAssertGreaterThan(medium.height, compact.height)
        XCTAssertGreaterThan(medium.bridgeWidth, compact.bridgeWidth)
        XCTAssertGreaterThan(medium.shoulderWidth, compact.shoulderWidth)
        XCTAssertEqual(wide, DashboardNotchConnectorMetrics(
            height: 44,
            bridgeWidth: 250,
            shoulderWidth: 240
        ))
    }

    func testNotchConnectorClampsOutsideSupportedDashboardWidths() {
        XCTAssertEqual(
            NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: 320),
            DashboardNotchConnectorMetrics(height: 28, bridgeWidth: 100, shoulderWidth: 90)
        )
        XCTAssertEqual(
            NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: 2_400),
            NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: 1_448)
        )
    }

    func testDashboardPopupHeightCanShowTwoRowsOfLibraryCards() {
        XCTAssertGreaterThanOrEqual(NotchPanelLayout.dashboardPopupHeight, 404)
    }

    func testClampsPopupOffsetInsidePanelBounds() {
        XCTAssertEqual(
            NotchPanelLayout.clampedPopupOffset(
                proposed: NotchPanelPopupOffset(x: 500, y: -300),
                containerWidth: 916,
                containerHeight: 468,
                popupWidth: 680,
                popupHeight: 420,
                margin: 12
            ),
            NotchPanelPopupOffset(x: 106, y: -12)
        )
        XCTAssertEqual(
            NotchPanelLayout.clampedPopupOffset(
                proposed: NotchPanelPopupOffset(x: -500, y: 300),
                containerWidth: 916,
                containerHeight: 468,
                popupWidth: 680,
                popupHeight: 420,
                margin: 12
            ),
            NotchPanelPopupOffset(x: -106, y: 12)
        )
    }

    /// Köprü her Mac'te menü çubuğunun arkasından ekranın tepesine ulaşmalı; ulaşmazsa panelin üst
    /// kenarı menü çubuğunun içinde görünür. Dar panel ve yüksek menü çubuğu en zor durumdur.
    func testConnectorReachesTheScreenTopOnEveryMenuBarHeight() {
        for menuBarHeight in [24.0, 32, 33.5, 34, 37, 37.5, 38, 44, 50] {
            for panelWidth in [320.0, 500, 777, 1_090, 1_310, 2_400] {
                let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(
                    forPanelWidth: panelWidth, widthPercentage: 100, menuBarHeight: menuBarHeight
                )
                XCTAssertGreaterThanOrEqual(metrics.height, menuBarHeight, "\(panelWidth) @ \(menuBarHeight)")
                XCTAssertEqual(
                    metrics.bridgeWidth,
                    NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: 100).bridgeWidth
                )
            }
        }
    }
}
