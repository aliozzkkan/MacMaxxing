import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// The `system.health` capability keeps the last measurement for the session: callers between
/// two samples get it at once, and a new sample replaces it.
final class SystemHealthSessionCacheTests: LocalizedTestCase {
    private final class Readings: @unchecked Sendable {
        private let lock = NSLock()
        private var cpu = 18
        private var count = 0
        var reads: Int { lock.withLock { count } }
        func set(cpu value: Int) { lock.withLock { cpu = value } }
        func next() -> OfficialWidgetSnapshot {
            lock.withLock {
                count += 1
                return OfficialWidgetSnapshot(
                    primaryText: "CPU %\(cpu)",
                    secondaryText: "RAM %42 · Normal",
                    rows: [OfficialWidgetRow(id: "cpu", title: "CPU", value: "%\(cpu)", utilizationPercent: cpu)]
                )
            }
        }
    }

    func testSnapshotBetweenSamplesReturnsLastMeasurementWithoutRereading() async throws {
        let readings = Readings()
        let capability = SystemHealthCapability(interval: .seconds(60), read: { readings.next() }, alerts: { _, _ in })
        await capability.start()

        let first = try await capability.invoke(method: "snapshot", arguments: .null)
        let second = try await capability.invoke(method: "snapshot", arguments: .null)

        XCTAssertEqual(first["summary"], .string("CPU %18"))
        XCTAssertEqual(second["summary"], .string("CPU %18"))
        XCTAssertEqual(readings.reads, 1, "one sample serves every caller until the next interval")
        await capability.stop()
    }

    func testNewSampleReplacesCachedMeasurement() async throws {
        let readings = Readings()
        let capability = SystemHealthCapability(interval: .milliseconds(30), read: { readings.next() }, alerts: { _, _ in })
        await capability.start()
        _ = try await capability.invoke(method: "snapshot", arguments: .null)
        readings.set(cpu: 27)

        let deadline = Date().addingTimeInterval(5)
        var summary: JSONValue?
        while Date() < deadline {
            summary = try await capability.invoke(method: "snapshot", arguments: .null)["summary"]
            if summary == .string("CPU %27") { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertEqual(summary, .string("CPU %27"))
        await capability.stop()
        let sampling = await capability.isSampling
        XCTAssertFalse(sampling)
    }
}
