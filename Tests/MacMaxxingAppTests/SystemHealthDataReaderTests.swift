import XCTest
@testable import MacMaxxingApp
import MacMaxxingCore

final class SystemHealthDataReaderTests: LocalizedTestCase {
    func testCPUUsageUsesTickDeltas() {
        let a = SystemHealthCPUTicks(user: 100, system: 50, idle: 800, nice: 50)
        let b = SystemHealthCPUTicks(user: 160, system: 80, idle: 860, nice: 50)
        // busy 90 of 150 ticks
        XCTAssertEqual(SystemHealthMath.cpuUsage(previous: a, current: b)!, 0.6, accuracy: 0.0001)
        XCTAssertNil(SystemHealthMath.cpuUsage(previous: a, current: a))
    }

    func testCPUUsageSurvivesCounterWrap() {
        let a = SystemHealthCPUTicks(user: UInt32.max - 9, system: 0, idle: 0, nice: 0)
        let b = SystemHealthCPUTicks(user: 10, system: 0, idle: 20, nice: 0)
        // user delta 20 (wrapped), idle 20
        XCTAssertEqual(SystemHealthMath.cpuUsage(previous: a, current: b)!, 0.5, accuracy: 0.0001)
    }

    func testMemoryUsageMatchesActivityMonitorDefinition() {
        let stats = SystemHealthMemoryStats(
            totalBytes: 16_000, pageSize: 10, internalPages: 500, purgeablePages: 100,
            wiredPages: 200, compressorPages: 100, freePages: 50
        )
        XCTAssertEqual(SystemHealthMath.memoryUsedBytes(stats), 7_000)
        XCTAssertEqual(SystemHealthMath.memoryUsage(stats)!, 7_000.0 / 16_000.0, accuracy: 0.0001)
    }

    func testGPUUtilizationKeys() {
        XCTAssertEqual(SystemHealthMath.gpuUtilization(from: ["Device Utilization %": 37]), 37)
        XCTAssertEqual(SystemHealthMath.gpuUtilization(from: ["GPU Activity(%)": 12]), 12)
        XCTAssertEqual(SystemHealthMath.gpuUtilization(from: ["Device Utilization %": 140]), 100)
        XCTAssertNil(SystemHealthMath.gpuUtilization(from: ["Other": 1]))
    }

    func testNetworkAccumulatorIgnoresLoopbackAndHandlesWrap() {
        var accumulator = SystemHealthNetworkAccumulator()
        _ = accumulator.add([
            .init(name: "en0", receivedBytes: UInt32.max - 99, sentBytes: 1_000),
            .init(name: "lo0", receivedBytes: 5, sentBytes: 5),
            .init(name: "utun3", receivedBytes: 5, sentBytes: 5)
        ])
        let totals = accumulator.add([
            .init(name: "en0", receivedBytes: 100, sentBytes: 1_500),
            .init(name: "lo0", receivedBytes: 9_999, sentBytes: 9_999),
            .init(name: "utun3", receivedBytes: 9_999, sentBytes: 9_999)
        ])
        XCTAssertEqual(totals.received, 200)
        XCTAssertEqual(totals.sent, 500)
    }

    func testReaderProducesRowsFromInjectedSources() async throws {
        let ticks = TickFeed([
            SystemHealthCPUTicks(user: 0, system: 0, idle: 0, nice: 0),
            SystemHealthCPUTicks(user: 25, system: 25, idle: 50, nice: 0),
            SystemHealthCPUTicks(user: 25, system: 25, idle: 150, nice: 0)
        ])
        let net = NetFeed([
            [.init(name: "en0", receivedBytes: 0, sentBytes: 0)],
            [.init(name: "en0", receivedBytes: 4_000, sentBytes: 2_000)]
        ])
        let sources = SystemHealthSources(
            cpuTicks: { ticks.next() },
            memory: { SystemHealthMemoryStats(totalBytes: 1_000, pageSize: 1, internalPages: 400, purgeablePages: 0, wiredPages: 100, compressorPages: 0, freePages: 10) },
            gpuUtilization: { 42 },
            interfaces: { net.next() },
            loadAverage: { [1, 2, 3] },
            warmup: .zero
        )
        let reader = SystemHealthDataReader(sources: sources)
        let start = Date(timeIntervalSince1970: 1_000)
        let first = await reader.read(preferences: SystemHealthCapability.defaultPreferences, now: start)
        let cpu1 = try XCTUnwrap(first.rows.first { $0.id == "cpu" })
        XCTAssertEqual(cpu1.utilizationPercent, 50)
        XCTAssertEqual(cpu1.detail, "Load Avg: 1.00, 2.00, 3.00")
        XCTAssertEqual(first.rows.first { $0.id == "memory" }?.utilizationPercent, 50)
        XCTAssertEqual(first.rows.first { $0.id == "gpu" }?.utilizationPercent, 42)

        let second = await reader.read(preferences: SystemHealthCapability.defaultPreferences, now: start.addingTimeInterval(2))
        XCTAssertEqual(second.rows.first { $0.id == "cpu" }?.utilizationPercent, 0)
        XCTAssertNotNil(second.rows.first { $0.id == "network" }?.detail)
    }

    func testReaderReportsMissingGPUAsUnavailable() async {
        let sources = SystemHealthSources(
            cpuTicks: { nil }, memory: { nil }, gpuUtilization: { nil },
            interfaces: { [] }, loadAverage: { nil }, warmup: .zero
        )
        let snapshot = await SystemHealthDataReader(sources: sources).read(preferences: SystemHealthCapability.defaultPreferences)
        XCTAssertNil(snapshot.rows.first { $0.id == "gpu" }?.utilizationPercent)
        XCTAssertNil(snapshot.rows.first { $0.id == "cpu" }?.utilizationPercent)
    }

    func testNativeCountersReturnPlausibleValues() {
        XCTAssertNotNil(NativeSystemCounters.cpuTicks())
        let memory = NativeSystemCounters.memory()
        XCTAssertNotNil(memory)
        if let memory { XCTAssertTrue((0...1).contains(SystemHealthMath.memoryUsage(memory) ?? -1)) }
        XCTAssertNotNil(NativeSystemCounters.loadAverage())
    }
}

private final class TickFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [SystemHealthCPUTicks]
    init(_ items: [SystemHealthCPUTicks]) { self.items = items }
    func next() -> SystemHealthCPUTicks? {
        lock.lock(); defer { lock.unlock() }
        return items.count > 1 ? items.removeFirst() : items.first
    }
}

private final class NetFeed: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [[SystemHealthInterfaceCounters]]
    init(_ items: [[SystemHealthInterfaceCounters]]) { self.items = items }
    func next() -> [SystemHealthInterfaceCounters] {
        lock.lock(); defer { lock.unlock() }
        return items.count > 1 ? items.removeFirst() : (items.first ?? [])
    }
}
