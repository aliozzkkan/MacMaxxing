import XCTest
@testable import MacMaxxingCore

final class PowerInsightTests: LocalizedTestCase {
    func testExplainsHealthyCharging() {
        let metrics = PowerMetrics(
            adapterWatts: 70,
            incomingWatts: 65,
            systemLoadWatts: 18,
            batteryWatts: 42,
            batteryPercent: 62,
            isCharging: true,
            isConnected: true
        )

        let insight = PowerInsight.make(from: metrics, history: nil)

        XCTAssertEqual(insight.title, "Şarj sağlıklı")
        XCTAssertEqual(insight.level, .good)
        XCTAssertEqual(insight.detail, "Adaptör Mac'i besliyor ve bataryaya net güç gidiyor.")
    }

    func testWarnsWhenAdapterIsBarelyEnough() {
        let metrics = PowerMetrics(
            adapterWatts: 30,
            incomingWatts: 28,
            systemLoadWatts: 27,
            batteryWatts: 1,
            batteryPercent: 54,
            isCharging: true,
            isConnected: true
        )

        let insight = PowerInsight.make(from: metrics, history: nil)

        XCTAssertEqual(insight.title, "Şarj yavaş")
        XCTAssertEqual(insight.level, .warning)
    }

    func testDetectsRisingPowerUseFromHistory() {
        var history = PowerHistory(capacity: 4)
        history.add(.init(incomingWatts: 20, systemLoadWatts: 8, batteryWatts: 10))
        history.add(.init(incomingWatts: 25, systemLoadWatts: 10, batteryWatts: 12))
        history.add(.init(incomingWatts: 45, systemLoadWatts: 28, batteryWatts: 15))

        let metrics = PowerMetrics(
            adapterWatts: 70,
            incomingWatts: 45,
            systemLoadWatts: 28,
            batteryWatts: 15,
            batteryPercent: 54,
            isCharging: true,
            isConnected: true
        )

        let insight = PowerInsight.make(from: metrics, history: history)

        XCTAssertEqual(insight.trend, "Tüketim yükseliyor")
    }
}
