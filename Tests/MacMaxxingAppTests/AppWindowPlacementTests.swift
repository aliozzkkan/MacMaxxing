import AppKit
@testable import MacMaxxingApp
import XCTest

final class AppWindowPlacementTests: XCTestCase {
    /// 1710x1107 screen with a 34 pt menu bar.
    private let screen = NSRect(x: 0, y: 0, width: 1710, height: 1107)
    private let visible = NSRect(x: 0, y: 0, width: 1710, height: 1073)

    func testOpenPanelBottomCountsAndMenuBarOnlyWindowsDoNot() {
        let openPanel = NSRect(x: 405, y: 760, width: 900, height: 347)      // hangs from the notch
        let collapsedNotch = NSRect(x: 660, y: 1075, width: 390, height: 32)  // inside the menu bar
        let elsewhere = NSRect(x: 100, y: 100, width: 300, height: 300)        // not at the top
        XCTAssertEqual(AppWindowPlacement.panelBottom(of: [openPanel, collapsedNotch, elsewhere],
                                                      screenFrame: screen, visibleFrame: visible), 760)
        XCTAssertNil(AppWindowPlacement.panelBottom(of: [collapsedNotch, elsewhere],
                                                    screenFrame: screen, visibleFrame: visible))
    }

    func testDetailOpensBelowThePanelCentredOnIt() {
        let origin = AppWindowPlacement.origin(for: NSSize(width: 600, height: 430), centeredOn: 855,
                                               in: visible, below: 760)
        XCTAssertEqual(origin.x, 555)
        XCTAssertEqual(origin.y + 430, 760 - AppWindowPlacement.gap, "top edge sits just under the panel")
    }

    func testTooTallWindowStaysOnScreenAboveTheBottomMargin() {
        let origin = AppWindowPlacement.origin(for: NSSize(width: 600, height: 900), centeredOn: 855,
                                               in: visible, below: 760)
        XCTAssertEqual(origin.y, visible.minY + AppWindowSizing.screenMargin)
    }

    func testCentredWindowMovesDownOnlyWhenThePanelIsOpen() {
        let sizing = AppWindowSizing(defaultSize: NSSize(width: 880, height: 620), minimumSize: NSSize(width: 720, height: 520))
        let centred = sizing.initialFrame(in: visible)
        XCTAssertEqual(sizing.initialFrame(in: visible, keepingBelow: nil), centred)
        let below = sizing.initialFrame(in: visible, keepingBelow: 760)
        XCTAssertLessThanOrEqual(below.maxY, 760 - AppWindowPlacement.gap)
        XCTAssertEqual(below.midX, centred.midX)
        // A short panel that does not reach the centred window leaves it where it was.
        XCTAssertEqual(sizing.initialFrame(in: visible, keepingBelow: 1040), centred)
    }

    func testRequestAllAsksOnlyNotYetRequestedPermissions() {
        let items = [
            PermissionItem(kind: .calendar, level: .notRequested, detail: ""),
            PermissionItem(kind: .camera, level: .allowed, detail: ""),
            PermissionItem(kind: .microphone, level: .notRequested, detail: ""),
            PermissionItem(kind: .accessibility, level: .needsAction, detail: ""),
            PermissionItem(kind: .applicationAudio, level: .onUse, detail: "")
        ]
        XCTAssertEqual(PermissionCenter.requestable(in: items), [.calendar, .microphone])
    }
}
