import XCTest
@testable import MacMaxxingCore

final class PowerPanelStateTests: LocalizedTestCase {
    func testRefreshKeepsPanelPresented() {
        var state = PowerPanelState(isPresented: true)

        state.didRefresh()

        XCTAssertTrue(state.isPresented)
    }

    func testToggleChangesPanelPresentation() {
        var state = PowerPanelState(isPresented: false)

        state.toggle()
        XCTAssertTrue(state.isPresented)

        state.toggle()
        XCTAssertFalse(state.isPresented)
    }
}
