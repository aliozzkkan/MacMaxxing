import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private func metrics(incoming: Double? = 30, load: Double? = 18, battery: Double? = 12, percent: Int? = 80) -> PowerMetrics {
    PowerMetrics(
        adapterWatts: 96, incomingWatts: incoming, systemLoadWatts: load, batteryWatts: battery,
        batteryPercent: percent, isCharging: true, isConnected: true, batteryTimeRemainingMinutes: 80
    )
}

private struct FakeIcons: ProcessIconProviding {
    let handles: [String: String]
    @MainActor func icons(for names: [String]) -> [String: ProcessIconInfo] {
        names.reduce(into: [:]) { result, name in
            if let handle = handles[name] { result[name] = ProcessIconInfo(bundleID: "com.example.\(name)", handle: handle) }
        }
    }
    @MainActor func revokeAll() {}
}

final class PowerCapabilityTests: LocalizedTestCase {
    func testSnapshotUsesHostSamplesWithoutStartingReader() async throws {
        let samples = HostPowerSamples()
        let capability = PowerMetricsCapability(samples: samples)
        await capability.start()

        // Nothing recorded: the capability reports no data instead of reading the system itself.
        let empty = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(empty["incomingW"], .null)
        XCTAssertEqual(empty["history"], .array([]))

        samples.record(metrics())
        let value = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(value["incomingW"], .number(30))
        XCTAssertEqual(value["systemLoadW"], .number(18))
        XCTAssertEqual(value["batteryPercent"], .number(80))
        XCTAssertEqual(value["charging"], .bool(true))
        XCTAssertEqual(value["adapter"]?["watts"], .number(96))
        XCTAssertEqual(value["adapterState"], .string("fast"))
        guard case .array(let flow)? = value["flow"] else { return XCTFail("flow") }
        XCTAssertEqual(flow.compactMap { $0["value"]?.doubleValue }, [30, 18])
    }

    func testHistoryContainsOnlyMeasuredSamples() async throws {
        let samples = HostPowerSamples(clock: { Date(timeIntervalSince1970: 500) })
        let capability = PowerMetricsCapability(samples: samples)
        samples.record(nil)
        samples.record(metrics(incoming: nil, load: nil))
        samples.record(metrics(incoming: 20, load: nil))
        samples.record(metrics(incoming: 21, load: 9))
        let value = try await capability.invoke(method: "snapshot", arguments: .null)
        guard case .array(let history)? = value["history"] else { return XCTFail("history") }
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history[0]["in"], .number(20))
        XCTAssertNil(history[0]["load"], "an unmeasured value is not invented")
        XCTAssertEqual(history[1]["load"], .number(9))
        XCTAssertEqual(history[0]["t"], .number(500))
        for _ in 0..<40 { samples.record(metrics()) }
        XCTAssertEqual(samples.state.history.samples.count, HostPowerSamples.historyCapacity)
        XCTAssertEqual(samples.state.times.count, HostPowerSamples.historyCapacity)
    }

    func testCapsuleHoldKeepsMetricsAfterWidgetRemoved() async throws {
        let samples = HostPowerSamples()
        let capability = PowerMetricsCapability(samples: samples)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let packageID = WidgetPackageID(rawValue: "app.macmaxxing.current-power")
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        await registry.bind(instance, declared: [WidgetCapabilityRequirement(name: PowerMetricsCapability.name, version: 1)], grant: nil)
        try await registry.acquire(PowerMetricsCapability.name, for: instance)
        try await registry.acquire(PowerMetricsCapability.name, forHostFeature: "capsule")
        XCTAssertTrue(capability.isRunning)

        await registry.unbind(instance)
        XCTAssertTrue(capability.isRunning, "the capsule still needs the samples")
        samples.record(metrics())
        let value = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(value["incomingW"], .number(30))

        await registry.release(PowerMetricsCapability.name, forHostFeature: "capsule")
        XCTAssertFalse(capability.isRunning)
        XCTAssertFalse(PowerMetricsCapability.runsOnlyWhileDashboardVisible)
    }

    func testTopProcessesReturnsIconHandlesNotImages() async throws {
        let samples = HostPowerSamples()
        samples.record(metrics(load: 20))
        let reader: PowerProcessesCapability.Reader = { total, limit in
            XCTAssertEqual(total, 20)
            return Array([
                ProcessPowerEstimate(name: "Xcode", estimatedWatts: 8, cpuPercent: 40),
                ProcessPowerEstimate(name: "Slack", estimatedWatts: 2, cpuPercent: 10)
            ].prefix(limit))
        }
        let capability = PowerProcessesCapability(samples: samples, icons: FakeIcons(handles: ["Xcode": "h_0001"]), read: reader)

        let value = try await capability.invoke(method: "top", arguments: .object(["limit": .number(5)]))
        guard case .array(let items)? = value["items"] else { return XCTFail("items") }
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0]["icon"], .string("h_0001"))
        XCTAssertEqual(items[0]["bundleID"], .string("com.example.Xcode"))
        XCTAssertEqual(items[0]["share"], .number(0.4))
        XCTAssertNil(items[1]["icon"], "an app without an icon has no handle")
        XCTAssertEqual(value["totalW"], .number(20))
        XCTAssertTrue(items.allSatisfy { ($0["icon"]?.stringValue ?? "h_").hasPrefix("h_") })
        XCTAssertEqual(PowerProcessesCapability.permission, .processRead)
        XCTAssertTrue(PowerProcessesCapability.runsOnlyWhileDashboardVisible)

        do {
            _ = try await capability.invoke(method: "top", arguments: .object(["limit": .string("x")]))
            XCTFail("a non-numeric limit is rejected")
        } catch let error as PowerProcessesCapabilityError {
            XCTAssertEqual(error, .invalidArguments)
        }
    }

    @MainActor
    func testWorkspaceIconsAreRegisteredAsContentHandles() throws {
        let store = WidgetContentStore()
        let provider = WorkspaceProcessIcons(
            register: { store.register(.image($0), owner: .capability(PowerProcessesCapability.name)) },
            revoke: { store.revoke(owner: .capability(PowerProcessesCapability.name)) }
        )
        let found = provider.icons(for: ["Finder"])
        if let handle = found["Finder"]?.handle {
            XCTAssertTrue(handle.hasPrefix("h_"))
            XCTAssertNotNil(store.image(for: handle))
            provider.revokeAll()
            XCTAssertNil(store.image(for: handle))
        }
    }

    func testPowerTilesMigrateWithSizes() throws {
        try Family1MigrationSupport.assertMigratesInPlace([
            .init(legacy: "powerCenter", package: "app.macmaxxing.current-power", bundled: true, size: .fourByTwo),
            .init(legacy: "appPower", package: "app.macmaxxing.app-power", bundled: false, size: .threeByOne)
        ])
        let center = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "powerCenter"))
        let preference = WidgetPreferences(refreshIntervalSeconds: 30, density: .detailed)
        XCTAssertEqual(center.packageSettings(from: preference), ["density": .string("detailed"), "refreshIntervalSeconds": .number(30)])
        let app = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "appPower"))
        XCTAssertEqual(app.packageSettings(from: WidgetPreferences(maximumRows: 4))["maximumRows"], .number(4))
    }
}
