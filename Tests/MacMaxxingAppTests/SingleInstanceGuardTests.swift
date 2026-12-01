import XCTest
@testable import MacMaxxingApp

final class SingleInstanceGuardTests: LocalizedTestCase {
    func testGuardCanReacquireItsOwnLock() {
        let identifier = "MacMaxxingAppTests.SingleInstance.\(UUID().uuidString)"
        let guardInstance = SingleInstanceGuard(identifier: identifier)

        XCTAssertTrue(guardInstance.acquire())
        XCTAssertTrue(guardInstance.acquire())
    }
}
