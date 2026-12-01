import AppKit
@testable import MacMaxxingApp
import XCTest

final class ScreenshotShelfLayoutTests: LocalizedTestCase {
    func testPreviewWindowStaysAboveDashboardStatusBarLevel() {
        XCTAssertGreaterThan(
            ScreenshotShelfLayout.previewWindowLevel.rawValue,
            NSWindow.Level.statusBar.rawValue
        )
    }

    func testShelfGrowsUpwardByOneStepForEachScreenshot() {
        let oneItem = ScreenshotShelfLayout.windowSize(itemCount: 1)
        let fiveItems = ScreenshotShelfLayout.windowSize(itemCount: 5)

        XCTAssertEqual(
            fiveItems.height - oneItem.height,
            ScreenshotShelfLayout.verticalStep * 4,
            accuracy: 0.001
        )
        XCTAssertEqual(
            fiveItems.width - oneItem.width,
            ScreenshotShelfLayout.horizontalStep * 4,
            accuracy: 0.001
        )
    }

    func testShelfVisibleHeightStopsGrowingAfterFiveCards() {
        XCTAssertEqual(
            ScreenshotShelfLayout.windowSize(itemCount: 5),
            ScreenshotShelfLayout.windowSize(itemCount: 20)
        )
    }

    func testShelfAlwaysReservesRoomForOneCard() {
        XCTAssertEqual(
            ScreenshotShelfLayout.windowSize(itemCount: 0),
            ScreenshotShelfLayout.windowSize(itemCount: 1)
        )
    }

    func testHoveredCardRisesAboveEveryCardAndCountBadge() {
        let itemCount = ScreenshotShelfLayout.maximumVisibleItems
        let normalFront = ScreenshotShelfLayout.cardZIndex(
            index: 0,
            itemCount: itemCount,
            isHovered: false
        )
        let hoveredBack = ScreenshotShelfLayout.cardZIndex(
            index: itemCount - 1,
            itemCount: itemCount,
            isHovered: true
        )

        XCTAssertGreaterThan(hoveredBack, normalFront)
        XCTAssertGreaterThan(hoveredBack, Double(itemCount + 1))
    }
}
