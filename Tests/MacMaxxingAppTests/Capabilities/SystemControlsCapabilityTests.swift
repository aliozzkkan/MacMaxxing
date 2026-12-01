import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private final class FakeControls: SystemControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var volume = 40
    private var muted = false
    private var log: [String] = []
    var calls: [String] { lock.withLock { log } }

    private var snapshot: SystemControlSnapshot { SystemControlSnapshot(volumePercent: volume, isMuted: muted) }

    func read() async -> SystemControlSnapshot { lock.withLock { snapshot } }

    func send(_ command: SystemControlService.Command) async -> SystemControlSnapshot {
        lock.withLock {
            log.append("\(command)")
            switch command {
            case .toggleMute: muted.toggle()
            case .volumeUp: volume = min(volume + 10, 100)
            case .volumeDown: volume = max(volume - 10, 0)
            case .displaySleep: break
            }
            return snapshot
        }
    }

    func setVolume(_ value: Int) async -> SystemControlSnapshot {
        lock.withLock {
            log.append("setVolume:\(value)")
            volume = value
            muted = false
            return snapshot
        }
    }
}

final class SystemControlsCapabilityTests: LocalizedTestCase {
    func testSetVolumeClampsToRange() async throws {
        let controls = FakeControls()
        let capability = SystemControlsCapability(controls: controls)

        let high = try await capability.invoke(method: "setVolume", arguments: .object(["value": .number(180)]))
        XCTAssertEqual(high["volume"], .number(100))
        let low = try await capability.invoke(method: "setVolume", arguments: .object(["value": .number(-20)]))
        XCTAssertEqual(low["volume"], .number(0))
        let rounded = try await capability.invoke(method: "setVolume", arguments: .object(["value": .number(42.6)]))
        XCTAssertEqual(rounded["volume"], .number(43))
        XCTAssertEqual(controls.calls, ["setVolume:100", "setVolume:0", "setVolume:43"])
        for bad: JSONValue in [.object([:]), .object(["value": .string("loud")]), .object(["value": .number(.infinity)])] {
            do {
                _ = try await capability.invoke(method: "setVolume", arguments: bad)
                XCTFail("\(bad) must be rejected")
            } catch let error as SystemControlsCapabilityError {
                XCTAssertEqual(error, .invalidArguments)
            }
        }
    }

    func testDisplaySleepFromTimerIsRejected() async throws {
        let controls = FakeControls()
        let registry = WidgetCapabilityRegistry()
        await registry.register(SystemControlsCapability(controls: controls))
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "app.macmaxxing.system-controls")))
        await registry.bind(instance, declared: [WidgetCapabilityRequirement(name: SystemControlsCapability.name, version: 1)], grant: WidgetPackageGrant(packageID: WidgetPackageID(rawValue: "app.macmaxxing.system-controls"), version: "1.0.0", capabilities: [SystemControlsCapability.name], networkHosts: [], grantedAt: Date()))
        try await registry.acquire(SystemControlsCapability.name, for: instance)

        do {
            _ = try await registry.invoke(SystemControlsCapability.name, method: "displaySleep", arguments: .null, from: instance, userInitiated: false)
            XCTFail("a background call must not sleep the display")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .requiresUserAction)
        }
        XCTAssertEqual(controls.calls, [])
        _ = try await registry.invoke(SystemControlsCapability.name, method: "displaySleep", arguments: .null, from: instance, userInitiated: true)
        XCTAssertEqual(controls.calls, ["displaySleep"])
        // Volume and mute change the Mac too: they need a user action as well.
        for method in ["toggleMute", "volumeUp", "volumeDown", "setVolume"] {
            do {
                _ = try await registry.invoke(SystemControlsCapability.name, method: method, arguments: .object(["value": .number(10)]), from: instance)
                XCTFail("\(method) must not run from a timer")
            } catch {
                XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction, method)
            }
        }
        let snapshot = try await registry.invoke(SystemControlsCapability.name, method: "toggleMute", arguments: .null, from: instance, userInitiated: true)
        XCTAssertEqual(snapshot["muted"], .bool(true))
        let read = try await registry.invoke(SystemControlsCapability.name, method: "snapshot", arguments: .null, from: instance)
        XCTAssertEqual(read["muted"], .bool(true))
        XCTAssertEqual(SystemControlsCapability.permission, .appControl)
        XCTAssertEqual(SystemControlsCapability.userActionMethods, ["displaySleep", "setVolume", "toggleMute", "volumeUp", "volumeDown"])
        XCTAssertTrue(SystemControlsCapability.runsOnlyWhileDashboardVisible)
    }

    func testSnapshotAndStepCommands() async throws {
        let capability = SystemControlsCapability(controls: FakeControls())
        let start = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(start["volume"], .number(40))
        XCTAssertEqual(start["muted"], .bool(false))
        let up = try await capability.invoke(method: "volumeUp", arguments: .null)
        XCTAssertEqual(up["volume"], .number(50))
        let down = try await capability.invoke(method: "volumeDown", arguments: .null)
        XCTAssertEqual(down["volume"], .number(40))
        XCTAssertEqual(SystemControlsCapability.value(SystemControlSnapshot(volumePercent: nil, isMuted: false))["volume"], .null)
    }
}
