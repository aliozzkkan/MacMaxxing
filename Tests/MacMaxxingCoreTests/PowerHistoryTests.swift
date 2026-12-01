import XCTest
@testable import MacMaxxingCore

final class PowerHistoryTests: LocalizedTestCase {
    func testKeepsOnlyMostRecentSamplesWithinCapacity() {
        var history = PowerHistory(capacity: 3)

        history.add(metrics(incomingWatts: 10, systemLoadWatts: 4, batteryWatts: 6))
        history.add(metrics(incomingWatts: 20, systemLoadWatts: 8, batteryWatts: 12))
        history.add(metrics(incomingWatts: 30, systemLoadWatts: 12, batteryWatts: 18))
        history.add(metrics(incomingWatts: 40, systemLoadWatts: 16, batteryWatts: 24))

        XCTAssertEqual(history.samples.map(\.incomingWatts), [20, 30, 40])
    }

    func testNormalizesIncomingSystemAndBatteryPointsAgainstLargestMagnitude() {
        var history = PowerHistory(capacity: 5)
        history.add(metrics(incomingWatts: 10, systemLoadWatts: 5, batteryWatts: nil))
        history.add(metrics(incomingWatts: 20, systemLoadWatts: 10, batteryWatts: -5))
        history.add(metrics(incomingWatts: nil, systemLoadWatts: 15, batteryWatts: -20))

        let points = history.normalizedPoints()

        XCTAssertEqual(points.incoming, [
            PowerHistory.NormalizedPoint(x: 0, y: 0.5),
            PowerHistory.NormalizedPoint(x: 0.5, y: 1.0)
        ])
        XCTAssertEqual(points.systemLoad, [
            PowerHistory.NormalizedPoint(x: 0, y: 0.25),
            PowerHistory.NormalizedPoint(x: 0.5, y: 0.5),
            PowerHistory.NormalizedPoint(x: 1, y: 0.75)
        ])
        XCTAssertEqual(points.battery, [
            PowerHistory.NormalizedPoint(x: 0.5, y: -0.25),
            PowerHistory.NormalizedPoint(x: 1, y: -1.0)
        ])
    }

    private func metrics(
        incomingWatts: Double?,
        systemLoadWatts: Double?,
        batteryWatts: Double?
    ) -> PowerMetrics {
        PowerMetrics(
            adapterWatts: nil,
            incomingWatts: incomingWatts,
            systemLoadWatts: systemLoadWatts,
            batteryWatts: batteryWatts,
            batteryPercent: nil,
            isCharging: false,
            isConnected: incomingWatts != nil
        )
    }
}
