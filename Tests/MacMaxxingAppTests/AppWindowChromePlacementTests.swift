import AppKit
@testable import MacMaxxingApp
import XCTest

final class AppWindowChromePlacementTests: XCTestCase {
    private let visible = NSRect(x: 0, y: 63, width: 1710, height: 1010)

    func testDialogPushedPastTheRightEdgeMovesBackOnScreen() {
        // The Claude Code connect dialog was found at x 1574 on a 1710 pt screen.
        let frame = AppWindowChrome.keptOnScreen(NSRect(x: 1574, y: 146, width: 560, height: 400), visibleFrame: visible)
        XCTAssertEqual(frame.maxX, visible.maxX)
        XCTAssertEqual(frame.size, NSSize(width: 560, height: 400))
        XCTAssertEqual(frame.minY, 146)
    }

    func testDialogsAlreadyOnScreenStayWhereTheyAre() {
        let frame = NSRect(x: 575, y: 400, width: 560, height: 400)
        XCTAssertEqual(AppWindowChrome.keptOnScreen(frame, visibleFrame: visible), frame)
    }

    func testOffscreenBelowAndLeftAndOversizedDialogsAreBroughtInside() {
        XCTAssertEqual(AppWindowChrome.keptOnScreen(NSRect(x: -300, y: -50, width: 560, height: 400), visibleFrame: visible).origin,
                       NSPoint(x: 0, y: 63))
        let tall = AppWindowChrome.keptOnScreen(NSRect(x: 10, y: 0, width: 560, height: 1200), visibleFrame: visible)
        XCTAssertEqual(tall.midY, visible.midY, "Larger than the screen: centered so both ends are equally visible")
    }
}
