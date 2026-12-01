import XCTest
@testable import MacMaxxingApp

final class WidgetRefreshBoundaryTests: LocalizedTestCase {
    func testRepeatedTimeoutsKeepAtMostOneRunningReadPerSource() async throws {
        let counter = ActiveReadCounter()
        let sourceID = UUID().uuidString
        for _ in 0..<5 {
            let outcome = await WidgetRefreshBoundary.read(previous: "saved", timeoutSeconds: 0.01, sourceID: sourceID) {
                counter.begin()
                defer { counter.end() }
                Thread.sleep(forTimeInterval: 0.3)
                return "late"
            }
            XCTAssertEqual(outcome.value, "saved")
        }
        XCTAssertEqual(counter.total, 1)
        XCTAssertEqual(counter.maximumActive, 1)
        try await Task.sleep(for: .milliseconds(350))
        let recovered = await WidgetRefreshBoundary.read(previous: "saved", timeoutSeconds: 1, sourceID: sourceID) { "recovered" }
        XCTAssertEqual(recovered.value, "recovered")
    }

    func testFailureKeepsOnlyThatWidgetsPreviousValue() async {
        async let healthy = WidgetRefreshBoundary.read(previous: "eski") { "yeni" }
        async let failing = WidgetRefreshBoundary.read(previous: 42) {
            throw TestError.unavailable
        }

        let (healthyResult, failingResult) = await (healthy, failing)

        XCTAssertEqual(healthyResult.value, "yeni")
        XCTAssertEqual(healthyResult.source, .fresh)
        XCTAssertEqual(failingResult.value, 42)
        XCTAssertEqual(failingResult.source, .retainedAfterFailure)
    }

    func testTimeoutReturnsPreviousValueWithoutWaitingForSlowWidget() async {
        let clock = ContinuousClock()
        let start = clock.now

        let result = await WidgetRefreshBoundary.read(previous: "son başarılı", timeoutSeconds: 0.03) {
            Thread.sleep(forTimeInterval: 0.30)
            return "çok geç"
        }

        XCTAssertEqual(result.value, "son başarılı")
        XCTAssertEqual(result.source, .retainedAfterFailure)
        XCTAssertLessThan(start.duration(to: clock.now), .milliseconds(250))
    }

    func testDisabledReadReturnsImmediatelyWithoutStartingOperation() async {
        let result = await WidgetRefreshBoundary.read(
            previous: "korunan değer",
            enabled: false,
            timeoutSeconds: 1
        ) {
            XCTFail("Kapalı widget için yenileme görevi başlatılmamalı")
            return "istenmeyen değer"
        }

        XCTAssertEqual(result.value, "korunan değer")
        XCTAssertEqual(result.source, .fresh)
    }

    private enum TestError: Error {
        case unavailable
    }
}

private final class ActiveReadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var active = 0
    private var starts = 0
    private var peak = 0
    var total: Int { lock.lock(); defer { lock.unlock() }; return starts }
    var maximumActive: Int { lock.lock(); defer { lock.unlock() }; return peak }
    func begin() { lock.lock(); defer { lock.unlock() }; starts += 1; active += 1; peak = max(peak, active) }
    func end() { lock.lock(); defer { lock.unlock() }; active -= 1 }
}
