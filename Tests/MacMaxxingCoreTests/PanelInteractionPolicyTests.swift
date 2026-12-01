import XCTest
@testable import MacMaxxingCore

final class PanelInteractionPolicyTests: LocalizedTestCase {
    func testDefaultPanelInteractionUsesClickToggleInsteadOfHoverAutoClose() {
        XCTAssertEqual(PanelInteractionPolicy.default.mode, .clickToggle)
        XCTAssertFalse(PanelInteractionPolicy.default.opensOnHover)
        XCTAssertFalse(PanelInteractionPolicy.default.closesOnHover)
    }
}
