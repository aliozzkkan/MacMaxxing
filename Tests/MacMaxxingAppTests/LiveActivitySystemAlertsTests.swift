import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class LiveActivitySystemAlertsTests: LocalizedTestCase {
    typealias Source = LiveActivitySystemAlertsSource
    typealias Power = LiveActivityChargingSource.PowerState

    func testCriticalBattery() {
        XCTAssertTrue(Source.isBatteryCritical(Power(percent: 10, onAC: false)))
        XCTAssertTrue(Source.isBatteryCritical(Power(percent: 3, onAC: false)))
        XCTAssertFalse(Source.isBatteryCritical(Power(percent: 11, onAC: false)))
        XCTAssertFalse(Source.isBatteryCritical(Power(percent: 5, onAC: true)))
    }

    func testDiskLowThresholds() {
        let gb: Int64 = 1_000_000_000
        XCTAssertTrue(Source.isDiskLow(available: 4 * gb, total: 2000 * gb))
        XCTAssertTrue(Source.isDiskLow(available: 20 * gb, total: 500 * gb))
        XCTAssertFalse(Source.isDiskLow(available: 100 * gb, total: 500 * gb))
        XCTAssertFalse(Source.isDiskLow(available: 0, total: 0))
    }

    func testDiskRearmsOnlyAfterRecovery() {
        var step = Source.diskDecision(low: true, armed: true)
        XCTAssertTrue(step.alert)
        step = Source.diskDecision(low: true, armed: step.armed)
        XCTAssertFalse(step.alert)
        step = Source.diskDecision(low: false, armed: step.armed)
        XCTAssertFalse(step.alert)
        step = Source.diskDecision(low: true, armed: step.armed)
        XCTAssertTrue(step.alert)
    }

    func testThermalMapping() {
        XCTAssertNil(Source.thermal(.nominal))
        XCTAssertNil(Source.thermal(.fair))
        XCTAssertEqual(Source.thermal(.serious), .serious)
        XCTAssertEqual(Source.thermal(.critical), .critical)
    }

    func testActivitiesPrioritiesAndTints() {
        let battery = Source.batteryActivity(percent: 8)
        XCTAssertNil(battery.expiresAt)
        XCTAssertEqual(battery.tint, .red)
        XCTAssertGreaterThanOrEqual(battery.priority, 80)
        let now = Date()
        let disk = Source.diskActivity(available: 3_000_000_000, now: now)
        XCTAssertEqual(disk.expiresAt, now.addingTimeInterval(8))
        XCTAssertEqual(Source.thermalActivity(.serious).tint, .orange)
        XCTAssertEqual(Source.thermalActivity(.critical).tint, .red)
    }

    func testSourceReactsToInjectedReadings() {
        let center = LiveActivityCenter()
        var power = Power(percent: 8, onAC: false)
        var disk: (available: Int64, total: Int64)? = (2_000_000_000, 500_000_000_000)
        var thermal = ProcessInfo.ThermalState.serious
        let source = Source(center: center, readPower: { power }, readDisk: { disk }, readThermal: { thermal })
        source.start()
        XCTAssertNotNil(center.activities[Source.batteryID])
        XCTAssertNotNil(center.activities[Source.diskID])
        XCTAssertNotNil(center.activities[Source.thermalID])
        power = Power(percent: 8, onAC: true)
        source.checkBattery()
        XCTAssertNil(center.activities[Source.batteryID])
        thermal = .nominal
        source.checkThermal()
        XCTAssertNil(center.activities[Source.thermalID])
        disk = nil
        source.stop()
        XCTAssertTrue(center.activities.isEmpty)
    }
}
