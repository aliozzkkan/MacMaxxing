import XCTest
@testable import MacMaxxingCore

final class RefreshHealthMonitorTests: LocalizedTestCase {
    func testRecordsHealthyRefreshWhenDurationIsShortAndPowerIsAvailable() {
        var monitor = RefreshHealthMonitor()

        let health = monitor.record(
            durationSeconds: 0.42,
            didReadPower: true,
            timestamp: Date(timeIntervalSince1970: 100)
        )

        XCTAssertEqual(health.level, .healthy)
        XCTAssertEqual(health.consecutiveFailures, 0)
        XCTAssertEqual(health.lastDurationSeconds, 0.42)
    }

    func testRecordsSlowRefreshWhenDurationPassesBudget() {
        var monitor = RefreshHealthMonitor()

        let health = monitor.record(
            durationSeconds: 2.4,
            didReadPower: true,
            timestamp: Date(timeIntervalSince1970: 100)
        )

        XCTAssertEqual(health.level, .slow)
        XCTAssertEqual(health.consecutiveFailures, 0)
    }

    func testEscalatesAfterRepeatedPowerReadFailures() {
        var monitor = RefreshHealthMonitor()
        _ = monitor.record(durationSeconds: 0.2, didReadPower: false, timestamp: Date(timeIntervalSince1970: 100))
        _ = monitor.record(durationSeconds: 0.2, didReadPower: false, timestamp: Date(timeIntervalSince1970: 110))

        let health = monitor.record(
            durationSeconds: 0.2,
            didReadPower: false,
            timestamp: Date(timeIntervalSince1970: 120)
        )

        XCTAssertEqual(health.level, .degraded)
        XCTAssertEqual(health.consecutiveFailures, 3)
    }
}
