import Foundation
@testable import MacMaxxingApp
import XCTest

import ServiceManagement

final class LaunchAtLoginPerformanceTests: XCTestCase {
    func testApprovalPendingKeepsThePreferenceOn() {
        XCTAssertTrue(LaunchAtLoginService.preferenceEnabled(for: .enabled))
        XCTAssertTrue(LaunchAtLoginService.preferenceEnabled(for: .requiresApproval))
        XCTAssertFalse(LaunchAtLoginService.preferenceEnabled(for: .notRegistered))
        XCTAssertFalse(LaunchAtLoginService.preferenceEnabled(for: .notFound))
    }

    func testSlowSystemReadDoesNotBlockMainActorOrRepeatedCachedReads() async {
        let started = expectation(description: "background read started")
        let finished = expectation(description: "status delivered")
        let gate = DispatchSemaphore(value: 0)
        let service = await MainActor.run {
            LaunchAtLoginService(initialValue: false, read: {
                XCTAssertFalse(Thread.isMainThread)
                started.fulfill()
                _ = gate.wait(timeout: .now() + 5)
                return true
            }, write: { _ in XCTFail("Reading settings must not write login items") })
        }
        await MainActor.run {
            service.onStatusChanged = { enabled in
                XCTAssertTrue(enabled)
                finished.fulfill()
            }
            service.refresh()
        }
        await fulfillment(of: [started], timeout: 2)
        // The system is still blocked. This main-actor turn must run anyway.
        await MainActor.run {
            let start = Date()
            for _ in 0..<10_000 {
                XCTAssertFalse(service.isEnabled)
                service.refresh() // coalesced, no additional system reads
            }
            let elapsed = Date().timeIntervalSince(start)
            print("PERFORMANCE login cached read x10000: \(elapsed * 1000) ms")
            XCTAssertLessThan(elapsed, 0.1)
            gate.signal()
        }
        await fulfillment(of: [finished], timeout: 2)
    }

    func testSlowWriteDoesNotBlockAndRapidTogglesFinishInRequestedOrder() async {
        let started = expectation(description: "first write started")
        let finished = expectation(description: "last write confirmed")
        let gate = DispatchSemaphore(value: 0)
        let backend = LoginBackend()
        let service = await MainActor.run {
            LaunchAtLoginService(initialValue: false, read: { backend.enabled }, write: { enabled in
                XCTAssertFalse(Thread.isMainThread)
                if enabled {
                    started.fulfill()
                    _ = gate.wait(timeout: .now() + 5)
                }
                backend.set(enabled)
            })
        }
        await MainActor.run { service.setEnabled(true) }
        await fulfillment(of: [started], timeout: 2)
        await MainActor.run {
            service.onStatusChanged = { enabled in
                XCTAssertFalse(enabled, "A stale confirmation must not overwrite the latest toggle")
                finished.fulfill()
            }
            service.setEnabled(false)
            XCTAssertFalse(service.isEnabled)
            gate.signal()
        }
        await fulfillment(of: [finished], timeout: 2)
        XCTAssertEqual(backend.writes, [true, false])
    }

    func testStaleRefreshCannotOverwriteNewUserPreference() async {
        let started = expectation(description: "old refresh started")
        let finished = expectation(description: "new preference confirmed")
        let gate = DispatchSemaphore(value: 0)
        let backend = LoginBackend()
        let service = await MainActor.run {
            LaunchAtLoginService(initialValue: false, read: {
                let value = backend.enabled
                if !value {
                    started.fulfill()
                    _ = gate.wait(timeout: .now() + 5)
                }
                return value
            }, write: { backend.set($0) })
        }
        await MainActor.run { service.refresh() }
        await fulfillment(of: [started], timeout: 2)
        await MainActor.run {
            service.onStatusChanged = { enabled in
                XCTAssertTrue(enabled)
                finished.fulfill()
            }
            service.setEnabled(true)
            gate.signal()
        }
        await fulfillment(of: [finished], timeout: 2)
    }

    func testFailedWriteRestoresConfirmedStateAndReportsError() async {
        enum Failure: Error { case denied }
        let status = expectation(description: "actual state restored")
        let error = expectation(description: "failure reported")
        let service = await MainActor.run {
            LaunchAtLoginService(initialValue: false, read: { false }, write: { _ in throw Failure.denied })
        }
        await MainActor.run {
            service.onStatusChanged = { enabled in
                XCTAssertFalse(enabled)
                status.fulfill()
            }
            service.onError = { _ in error.fulfill() }
            service.setEnabled(true)
        }
        await fulfillment(of: [status, error], timeout: 2)
        await MainActor.run { XCTAssertFalse(service.isEnabled) }
    }

    func testUnchangedPreferenceDoesNotContactSystem() async {
        await MainActor.run {
            let service = LaunchAtLoginService(initialValue: true,
                read: { XCTFail("Unexpected system read"); return true },
                write: { _ in XCTFail("Unexpected system write") })
            for _ in 0..<100 { service.setEnabled(true) }
            XCTAssertTrue(service.isEnabled)
        }
    }

    func testStatusReplyPreservesNewerUnsavedToggle() {
        let update = LaunchAtLoginStatusUpdate(previous: false, confirmed: false)
        XCTAssertTrue(update.reconciled(with: true))
        XCTAssertFalse(LaunchAtLoginStatusUpdate(previous: true, confirmed: false).reconciled(with: true))
    }
}

/// Only used by the serial worker and the test's assertions.
private final class LoginBackend: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    private var history: [Bool] = []
    var enabled: Bool { lock.withLock { value } }
    var writes: [Bool] { lock.withLock { history } }
    func set(_ enabled: Bool) { lock.withLock { value = enabled; history.append(enabled) } }
}
