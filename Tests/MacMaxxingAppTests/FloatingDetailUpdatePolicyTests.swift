@testable import MacMaxxingApp
import XCTest

final class FloatingDetailUpdatePolicyTests: LocalizedTestCase {
    func testVisibleDetailDoesNotReplaceContentWhilePointerButtonIsPressed() {
        XCTAssertFalse(
            FloatingDetailUpdatePolicy.shouldRefreshContent(
                isVisible: true,
                isPointerButtonPressed: true
            )
        )
    }

    func testDetailRefreshesWhenThereIsNoActiveClick() {
        XCTAssertTrue(
            FloatingDetailUpdatePolicy.shouldRefreshContent(
                isVisible: true,
                isPointerButtonPressed: false
            )
        )
    }

    func testHiddenDetailCanPrepareItsInitialContent() {
        XCTAssertTrue(
            FloatingDetailUpdatePolicy.shouldRefreshContent(
                isVisible: false,
                isPointerButtonPressed: true
            )
        )
    }
}
