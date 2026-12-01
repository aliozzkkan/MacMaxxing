import XCTest
@testable import MacMaxxingCore

final class PowerMetricsFormatterTests: LocalizedTestCase {
    func testBuildsReadableRowsForConnectedCharger() {
        let metrics = PowerMetrics(
            adapterWatts: 25,
            incomingWatts: 22.4,
            systemLoadWatts: 6.7,
            batteryWatts: 15.6,
            batteryPercent: 63,
            isCharging: true,
            isConnected: true
        )

        let rows = PowerMetricsFormatter.rows(for: metrics)

        XCTAssertEqual(rows, [
            "Şarj aleti: 25 W",
            "Gelen güç: ~22.4 W",
            "Mac kullanıyor: ~6.7 W",
            "Batarya alıyor: ~15.6 W",
            "Pil: %63",
            "Durum: Şarj oluyor"
        ])
    }

    func testBuildsReadableRowsWhenDisconnected() {
        let metrics = PowerMetrics(
            adapterWatts: nil,
            incomingWatts: nil,
            systemLoadWatts: nil,
            batteryWatts: nil,
            batteryPercent: 52,
            isCharging: false,
            isConnected: false
        )

        let rows = PowerMetricsFormatter.rows(for: metrics)

        XCTAssertEqual(rows, [
            "Şarj aleti: Yok",
            "Gelen güç: Yok",
            "Mac kullanıyor: Bilinmiyor",
            "Batarya alıyor: Yok",
            "Pil: %52",
            "Durum: Şarj olmuyor"
        ])
    }

    func testBuildsReadableRowsForEstimatedProcessPower() {
        let rows = PowerMetricsFormatter.processRows(for: [
            ProcessPowerEstimate(name: "Microsoft Edge", estimatedWatts: 3.1, cpuPercent: 30),
            ProcessPowerEstimate(name: "WindowServer", estimatedWatts: 2.4, cpuPercent: 20)
        ])

        XCTAssertEqual(rows, [
            "En çok kullananlar:",
            "1. Microsoft Edge: ~3.1 W",
            "2. WindowServer: ~2.4 W",
            "Uygulama watt değerleri tahminidir"
        ])
    }

    func testStatusTitleUsesSignedInstantBatteryWatts() {
        let charging = PowerMetrics(
            adapterWatts: 70,
            incomingWatts: 45.2,
            systemLoadWatts: 18.1,
            batteryWatts: 27.1,
            batteryPercent: 80,
            isCharging: true,
            isConnected: true
        )
        let draining = PowerMetrics(
            adapterWatts: nil,
            incomingWatts: 0,
            systemLoadWatts: 4.7,
            batteryWatts: -4.7,
            batteryPercent: 87,
            isCharging: false,
            isConnected: false
        )

        XCTAssertEqual(PowerMetricsFormatter.statusTitle(for: charging), "+27.1 W")
        XCTAssertEqual(PowerMetricsFormatter.statusTitle(for: draining), "-4.7 W")
    }

    func testStatusTitleUsesApproximationWhenInstantBatteryWattsIsZero() {
        let charging = PowerMetrics(
            adapterWatts: 70,
            incomingWatts: 12.0,
            systemLoadWatts: 12.0,
            batteryWatts: 0,
            batteryPercent: 80,
            isCharging: true,
            isConnected: true
        )
        let draining = PowerMetrics(
            adapterWatts: nil,
            incomingWatts: nil,
            systemLoadWatts: 3.0,
            batteryWatts: 0,
            batteryPercent: 80,
            isCharging: false,
            isConnected: false
        )

        XCTAssertEqual(PowerMetricsFormatter.statusTitle(for: charging), "~0.0 W")
        XCTAssertEqual(PowerMetricsFormatter.statusTitle(for: draining), "~0.0 W")
    }

    func testStatusTitleDoesNotDuplicateSignForNegativeZero() {
        let metrics = PowerMetrics(
            adapterWatts: nil,
            incomingWatts: nil,
            systemLoadWatts: 0,
            batteryWatts: -0.0,
            batteryPercent: 80,
            isCharging: false,
            isConnected: false
        )

        XCTAssertEqual(PowerMetricsFormatter.statusTitle(for: metrics), "~0.0 W")
    }
}
