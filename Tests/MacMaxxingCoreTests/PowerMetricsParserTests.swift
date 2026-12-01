import XCTest
@testable import MacMaxxingCore

final class PowerMetricsParserTests: LocalizedTestCase {
    func testParsesAdapterAndTelemetryWattValuesFromIORegOutput() throws {
        let output = """
        "AdapterDetails" = {"Watts"=25,"Description"="pd charger"}
        "PowerTelemetryData" = {"SystemPowerIn"=22358,"SystemLoad"=6721,"BatteryPower"=15637}
        "CurrentCapacity" = 63
        "AvgTimeToFull" = 82
        "IsCharging" = Yes
        "ExternalConnected" = Yes
        """

        let metrics = try XCTUnwrap(PowerMetricsParser.parse(output))

        XCTAssertEqual(metrics.adapterWatts, 25)
        XCTAssertEqual(try XCTUnwrap(metrics.incomingWatts), 22.4, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(metrics.systemLoadWatts), 6.7, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(metrics.batteryWatts), 15.6, accuracy: 0.05)
        XCTAssertEqual(metrics.batteryPercent, 63)
        XCTAssertTrue(metrics.isCharging)
        XCTAssertTrue(metrics.isConnected)
        XCTAssertEqual(metrics.batteryTimeRemainingMinutes, 82)
    }

    func testParsesDischargingTimeAndIgnoresUnknownSentinel() throws {
        let discharging = try XCTUnwrap(PowerMetricsParser.parse("""
        "CurrentCapacity" = 52
        "AvgTimeToEmpty" = 137
        "IsCharging" = No
        "ExternalConnected" = No
        """))
        XCTAssertEqual(discharging.batteryTimeRemainingMinutes, 137)

        let unknown = try XCTUnwrap(PowerMetricsParser.parse("""
        "CurrentCapacity" = 52
        "AvgTimeToEmpty" = 65535
        "IsCharging" = No
        "ExternalConnected" = No
        """))
        XCTAssertNil(unknown.batteryTimeRemainingMinutes)
    }

    func testReturnsDisconnectedMetricsWhenNoChargerIsConnected() throws {
        let output = """
        "CurrentCapacity" = 52
        "IsCharging" = No
        "ExternalConnected" = No
        """

        let metrics = try XCTUnwrap(PowerMetricsParser.parse(output))

        XCTAssertNil(metrics.adapterWatts)
        XCTAssertNil(metrics.incomingWatts)
        XCTAssertNil(metrics.systemLoadWatts)
        XCTAssertNil(metrics.batteryWatts)
        XCTAssertEqual(metrics.batteryPercent, 52)
        XCTAssertFalse(metrics.isCharging)
        XCTAssertFalse(metrics.isConnected)
    }

    func testParsesUnsignedNegativeBatteryPowerValues() throws {
        let output = """
        "PowerTelemetryData" = {"SystemLoad"=4687,"SystemPowerIn"=0,"BatteryPower"=18446744073709546929}
        "CurrentCapacity" = 87
        "IsCharging" = No
        "ExternalConnected" = No
        """

        let metrics = try XCTUnwrap(PowerMetricsParser.parse(output))

        XCTAssertEqual(try XCTUnwrap(metrics.systemLoadWatts), 4.7, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(metrics.batteryWatts), -4.7, accuracy: 0.05)
    }

    func testDerivesChargingPowerAndSystemLoadFromBatteryCurrent() throws {
        let output = """
        "PowerTelemetryData" = {"SystemLoad"=86368,"SystemPowerIn"=70988,"BatteryPower"=18446744073709536236}
        "CurrentCapacity" = 79
        "InstantAmperage" = 3866
        "Voltage" = 12830
        "IsCharging" = Yes
        "ExternalConnected" = Yes
        """

        let metrics = try XCTUnwrap(PowerMetricsParser.parse(output))

        XCTAssertEqual(try XCTUnwrap(metrics.incomingWatts), 71.0, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(metrics.batteryWatts), 49.6, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(metrics.systemLoadWatts), 21.4, accuracy: 0.05)
    }

    func testSystemReaderTextFromPropertiesMatchesIORegSemantics() throws {
        let properties: [String: Any] = [
            "CurrentCapacity": 98,
            "IsCharging": false,
            "ExternalConnected": false,
            "Voltage": 12796,
            "Amperage": Int64(-1023),
            "InstantAmperage": Int64(-1023),
            "AvgTimeToEmpty": 302,
            "AvgTimeToFull": 65535,
            "PowerTelemetryData": ["SystemPowerIn": 0, "SystemLoad": 13090, "IsCharging": 0],
            "AdapterDetails": ["Watts": 96]
        ]

        let text = SystemPowerMetricsReader.parserText(from: properties)
        let metrics = try XCTUnwrap(PowerMetricsParser.parse(text))

        XCTAssertEqual(metrics.adapterWatts, 96)
        XCTAssertEqual(metrics.batteryPercent, 98)
        XCTAssertFalse(metrics.isCharging)
        XCTAssertFalse(metrics.isConnected)
        XCTAssertEqual(metrics.batteryTimeRemainingMinutes, 302)
        XCTAssertEqual(try XCTUnwrap(metrics.batteryWatts), -13.1, accuracy: 0.05)
        XCTAssertNil(PowerMetricsParser.parse(SystemPowerMetricsReader.parserText(from: [:])))
    }
}
