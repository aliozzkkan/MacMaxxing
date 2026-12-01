import AppKit
@testable import MacMaxxingApp
import XCTest

final class PanelOutsideClickMonitorTests: XCTestCase {
    func testPreferenceDefaultsToOnAndPersists() {
        let defaults = InMemoryTestDefaults(suiteName: "outside-click-\(UUID().uuidString)")!
        let preferences = OutsideClickPreferences(defaults: defaults)
        XCTAssertTrue(preferences.closesOnOutsideClick)
        preferences.closesOnOutsideClick = false
        XCTAssertFalse(OutsideClickPreferences(defaults: defaults).closesOnOutsideClick)
    }

    func testShortPointerMovementIsAClickAndLongOneIsADrag() {
        XCTAssertFalse(OutsideClickRules.isDrag(from: .zero, to: NSPoint(x: 2, y: 2)))
        XCTAssertTrue(OutsideClickRules.isDrag(from: .zero, to: NSPoint(x: 30, y: 0)))
    }

    func testOnlyUnrelatedOwnWindowsCloseThePanel() {
        XCTAssertTrue(OutsideClickRules.localClickCloses(isPanelFamily: false, isIgnored: false, isFloatingOverlay: false, isSystemPanel: false))
        XCTAssertFalse(OutsideClickRules.localClickCloses(isPanelFamily: true, isIgnored: false, isFloatingOverlay: false, isSystemPanel: false))
        XCTAssertFalse(OutsideClickRules.localClickCloses(isPanelFamily: false, isIgnored: true, isFloatingOverlay: false, isSystemPanel: false))
        XCTAssertFalse(OutsideClickRules.localClickCloses(isPanelFamily: false, isIgnored: false, isFloatingOverlay: true, isSystemPanel: false))
        XCTAssertFalse(OutsideClickRules.localClickCloses(isPanelFamily: false, isIgnored: false, isFloatingOverlay: false, isSystemPanel: true))
    }

    @MainActor
    func testMonitorStaysOffWhenPreferenceIsOff() {
        let defaults = InMemoryTestDefaults(suiteName: "outside-click-\(UUID().uuidString)")!
        let preferences = OutsideClickPreferences(defaults: defaults)
        let hooks = PanelOutsideClickMonitor.Hooks(panelWindow: { nil }, ignoredWindows: { [] }, close: {})
        preferences.closesOnOutsideClick = false
        let off = PanelOutsideClickMonitor(preferences: preferences, hooks: hooks)
        off.start()
        XCTAssertFalse(off.isRunning)
        preferences.closesOnOutsideClick = true
        let on = PanelOutsideClickMonitor(preferences: preferences, hooks: hooks)
        on.start()
        XCTAssertTrue(on.isRunning)
        on.stop()
        XCTAssertFalse(on.isRunning)
    }
}
