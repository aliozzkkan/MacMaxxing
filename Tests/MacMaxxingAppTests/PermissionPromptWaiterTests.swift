import Foundation
@testable import MacMaxxingApp
import XCTest

final class PermissionPromptWaiterTests: XCTestCase {
    func testWaitReturnsWhenRequestCompletesOnAnotherQueue() {
        let completed = PermissionPromptWaiter.wait(timeoutSeconds: 2) { done in
            DispatchQueue.global().async { done() }
        }
        XCTAssertTrue(completed)
    }

    func testWaitIsBoundedWhenPromptNeverCompletes() {
        let started = Date()
        let completed = PermissionPromptWaiter.wait(timeoutSeconds: 0.05) { _ in }
        XCTAssertFalse(completed)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    func testLateCompletionAfterTimeoutIsHarmless() {
        var late: (@Sendable () -> Void)?
        let completed = PermissionPromptWaiter.wait(timeoutSeconds: 0.01) { done in
            late = done
        }
        XCTAssertFalse(completed)
        late?()
    }
}
