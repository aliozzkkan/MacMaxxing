import Combine
import Foundation
@testable import SonyHeadphonesKit
import XCTest

final class SonyDiscoveryPerformanceTests: XCTestCase {
    @MainActor
    func testSlowDeviceDiscoveryRunsOffMainThread() async {
        let started = expectation(description: "Bluetooth worker started")
        let finished = expectation(description: "lookup finished")
        let gate = DispatchSemaphore(value: 0)
        Task {
            let result = await SonyRFCOMMTransport.discoverPairedDevice {
                XCTAssertFalse(Thread.isMainThread)
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
                return nil
            }
            XCTAssertNil(result)
            finished.fulfill()
        }
        await fulfillment(of: [started], timeout: 2)
        // Main actor is available while a Bluetooth query has not replied.
        gate.signal()
        await fulfillment(of: [finished], timeout: 2)
    }

    @MainActor
    func testControllerCanStartWithoutWaitingForDeviceDiscovery() async {
        let started = expectation(description: "discovery started")
        let completed = expectation(description: "discovery completed")
        let gate = DispatchSemaphore(value: 0)
        let controller = SonyHeadphonesController(discoverDevice: {
            await SonyRFCOMMTransport.discoverPairedDevice {
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
                completed.fulfill()
                return nil
            }
        })
        let start = Date()
        controller.start()
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.1)
        XCTAssertEqual(controller.connectionState, .connecting)
        await fulfillment(of: [started], timeout: 2)
        controller.start() // idempotent while discovery is pending
        XCTAssertEqual(controller.connectionState, .connecting)
        gate.signal()
        await fulfillment(of: [completed], timeout: 2)
    }
    @MainActor
    func testCancelledDiscoveryDoesNotReplaceNewConnectionAttempt() async {
        let started = expectation(description: "both discovery requests started")
        started.expectedFulfillmentCount = 2
        let pending = PendingDiscovery()
        let controller = SonyHeadphonesController(discoverDevice: {
            await withCheckedContinuation { continuation in
                pending.append(continuation)
                started.fulfill()
            }
        })
        controller.connect()
        // Let the first task enter discovery before replacing it.
        while pending.count == 0 { await Task.yield() }
        controller.connect()
        await fulfillment(of: [started], timeout: 2)
        let staleFailure = expectation(description: "cancelled lookup must not publish failure")
        staleFailure.isInverted = true
        let oldObserver = controller.$connectionState.sink {
            if case .failed = $0 { staleFailure.fulfill() }
        }
        pending.finishFirst()
        await fulfillment(of: [staleFailure], timeout: 0.05)
        XCTAssertEqual(controller.connectionState, .connecting)
        oldObserver.cancel()
        let latestFailure = expectation(description: "latest lookup publishes missing device")
        let observer = controller.$connectionState.sink {
            if case .failed = $0 { latestFailure.fulfill() }
        }
        pending.finishFirst()
        await fulfillment(of: [latestFailure], timeout: 2)
        withExtendedLifetime(observer) {}
    }

}


private final class PendingDiscovery: @unchecked Sendable {
    typealias Reply = CheckedContinuation<(address: String, name: String)?, Never>
    private let lock = NSLock()
    private var replies: [Reply] = []
    var count: Int { lock.withLock { replies.count } }
    func append(_ reply: Reply) { lock.withLock { replies.append(reply) } }
    func finishFirst() { lock.withLock { replies.removeFirst() }.resume(returning: nil) }
}
