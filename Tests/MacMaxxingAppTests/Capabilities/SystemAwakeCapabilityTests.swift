import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private final class FakeAwakeController: AwakeSessionControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var current = AwakeSessionStatus.inactive
    private var log: [String] = []
    var onChange: (@Sendable () -> Void)?
    var calls: [String] { lock.withLock { log } }

    @MainActor func status() -> AwakeSessionStatus { lock.withLock { current } }

    @MainActor func activate(minutes: Int?, indefinite: Bool) {
        lock.withLock {
            log.append("activate:\(minutes.map(String.init) ?? "-"):\(indefinite)")
            current = AwakeSessionStatus(
                isActive: true,
                mode: indefinite ? "indefinite" : "timed",
                remainingSeconds: minutes.map { $0 * 60 },
                endsAt: minutes.map { Date(timeIntervalSince1970: 1_000_000 + Double($0 * 60)) }
            )
        }
        onChange?()
    }

    @MainActor func deactivate() {
        lock.withLock { log.append("deactivate"); current = .inactive }
        onChange?()
    }

    @MainActor func optionsChanged() { lock.withLock { log.append("optionsChanged") } }
}

private final class EventRecorder: WidgetCapabilityEventSink, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [(String, String, JSONValue)] = []
    var all: [(String, String, JSONValue)] { lock.withLock { values } }
    func emit(_ capability: String, event: String, payload: JSONValue) { lock.withLock { values.append((capability, event, payload)) } }
}

final class SystemAwakeCapabilityTests: LocalizedTestCase {
    private func makeStore() -> CapabilityConfigStore {
        let defaults = InMemoryTestDefaults(suiteName: "SystemAwakeCapabilityTests.\(UUID().uuidString)")!
        return CapabilityConfigStore(defaults: defaults)
    }

    private func waitForEvent(_ recorder: EventRecorder, count: Int) async throws {
        let deadline = Date().addingTimeInterval(3)
        while recorder.all.count < count, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testActivateTimedSessionEmitsChangedWithEndsAt() async throws {
        let controller = FakeAwakeController()
        let capability = SystemAwakeCapability(controller: controller, configs: makeStore(), holdRules: { _ in })
        let recorder = EventRecorder()
        capability.attach(events: recorder)
        controller.onChange = { capability.notifyChanged() }

        let status = try await capability.invoke(
            method: "activate",
            arguments: .object(["minutes": .number(15), "allowsDisplaySleep": .bool(true), "lidClosed": .bool(false)])
        )
        XCTAssertEqual(status["active"], .bool(true))
        XCTAssertEqual(status["mode"], .string("timed"))
        XCTAssertEqual(status["endsAt"], .number(1_000_900))
        XCTAssertEqual(status["remainingSeconds"], .number(900))
        XCTAssertEqual(status["options"]?["allowsDisplaySleep"], .bool(true), "the option sent with the session is saved")

        try await waitForEvent(recorder, count: 1)
        let event = try XCTUnwrap(recorder.all.first)
        XCTAssertEqual(event.0, "system.awake")
        XCTAssertEqual(event.1, "changed")
        XCTAssertEqual(event.2["endsAt"], .number(1_000_900))

        _ = try await capability.invoke(method: "activate", arguments: .object(["indefinite": .bool(true)]))
        let indefinite = try await capability.invoke(method: "status", arguments: .null)
        XCTAssertEqual(indefinite["mode"], .string("indefinite"))
        XCTAssertEqual(indefinite["endsAt"], .null)

        do {
            _ = try await capability.invoke(method: "activate", arguments: .object([:]))
            XCTFail("a session needs minutes or indefinite")
        } catch let error as SystemAwakeCapabilityError {
            XCTAssertEqual(error, .invalidArguments)
        }
        let stopped = try await capability.invoke(method: "deactivate", arguments: .null)
        XCTAssertEqual(stopped["active"], .bool(false))
        XCTAssertEqual(stopped["mode"], .null)
    }

    func testSessionChangesNeedConsentAndAUserAction() async throws {
        XCTAssertEqual(SystemAwakeCapability.permission, .appControl)
        XCTAssertEqual(SystemAwakeCapability.userActionMethods, ["activate", "deactivate", "configure"])
        let registry = WidgetCapabilityRegistry()
        await registry.register(SystemAwakeCapability(controller: FakeAwakeController(), configs: makeStore(), holdRules: { _ in }))
        let packageID = WidgetPackageID(rawValue: "app.macmaxxing.keep-awake")
        let declared = [WidgetCapabilityRequirement(name: SystemAwakeCapability.name, version: 1)]
        let ungranted = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        await registry.bind(ungranted, declared: declared, grant: nil)
        do {
            try await registry.acquire(SystemAwakeCapability.name, for: ungranted)
            _ = try await registry.invoke(SystemAwakeCapability.name, method: "activate", arguments: .object(["indefinite": .bool(true)]), from: ungranted, userInitiated: true)
            XCTFail("an ungranted package must not keep the Mac awake")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .notGranted(SystemAwakeCapability.name))
        }
        let granted = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        await registry.bind(granted, declared: declared, grant: WidgetPackageGrant(packageID: packageID, version: "2.0.0", capabilities: [SystemAwakeCapability.name], networkHosts: [], grantedAt: Date()))
        try await registry.acquire(SystemAwakeCapability.name, for: granted)
        for method in ["activate", "deactivate", "configure"] {
            do {
                _ = try await registry.invoke(SystemAwakeCapability.name, method: method, arguments: .object([:]), from: granted)
                XCTFail("\(method) must not run from a timer")
            } catch {
                XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction, method)
            }
        }
        _ = try await registry.invoke(SystemAwakeCapability.name, method: "status", arguments: .null, from: granted)
        _ = try await registry.invoke(SystemAwakeCapability.name, method: "activate", arguments: .object(["indefinite": .bool(true)]), from: granted, userInitiated: true)
    }

    func testAutomaticRulesKeepRunningWithoutWidget() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = SystemAwakeCapability(
            controller: FakeAwakeController(),
            configs: makeStore(),
            holdRules: { wanted in
                if wanted {
                    try? await registry.acquire(SystemAwakeCapability.name, forHostFeature: SystemAwakeCapability.hostFeature)
                } else {
                    await registry.release(SystemAwakeCapability.name, forHostFeature: SystemAwakeCapability.hostFeature)
                }
            }
        )
        await registry.register(capability)
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "app.macmaxxing.keep-awake")))
        await registry.bind(instance, declared: [WidgetCapabilityRequirement(name: SystemAwakeCapability.name, version: 1)], grant: WidgetPackageGrant(packageID: WidgetPackageID(rawValue: "app.macmaxxing.keep-awake"), version: "2.0.0", capabilities: [SystemAwakeCapability.name], networkHosts: [], grantedAt: Date()))
        try await registry.acquire(SystemAwakeCapability.name, for: instance)

        _ = try await registry.invoke(
            SystemAwakeCapability.name, method: "configure",
            arguments: .object(["rules": .object(["onPower": .bool(true)])]), from: instance, userInitiated: true
        )
        await registry.unbind(instance)
        // The widget is gone, the rule is still enabled: the capability stays held for the host.
        XCTAssertTrue(capability.isRunning)

        _ = try await capability.invoke(method: "configure", arguments: .object(["rules": .object(["onPower": .bool(false)])]))
        XCTAssertFalse(capability.isRunning, "no rule left: the hold is dropped")
    }

    func testConfigureIsPersistedAndSurvivesRestart() async throws {
        let store = makeStore()
        let controller = FakeAwakeController()
        let first = SystemAwakeCapability(controller: controller, configs: store, holdRules: { _ in })
        let status = try await first.invoke(method: "configure", arguments: .object([
            "lowBatteryProtection": .bool(false),
            "lowBatteryThreshold": .number(33),
            "notifications": .bool(false),
            "rules": .object(["onExternalDisplay": .bool(true), "apps": .array([.string("com.apple.dt.Xcode"), .string("com.apple.dt.Xcode")])])
        ]))
        XCTAssertEqual(status["options"]?["lowBatteryThreshold"], .number(35), "snapped to steps of 5")
        XCTAssertTrue(controller.calls.contains("optionsChanged"))

        let restarted = SystemAwakeCapability(controller: FakeAwakeController(), configs: store, holdRules: { _ in })
        let after = try await restarted.invoke(method: "status", arguments: .null)
        XCTAssertEqual(after["options"]?["lowBatteryProtection"], .bool(false))
        XCTAssertEqual(after["options"]?["notifications"], .bool(false))
        XCTAssertEqual(after["rules"]?["onExternalDisplay"], .bool(true))
        XCTAssertEqual(after["rules"]?["apps"], .array([.string("com.apple.dt.Xcode")]))
        XCTAssertEqual(restarted.options.preferences.integer(AwakeWidgetPreferences.lowBatteryThresholdKey, default: 0), 35)

        let clamped = try await restarted.invoke(method: "configure", arguments: .object(["lowBatteryThreshold": .number(900)]))
        XCTAssertEqual(clamped["options"]?["lowBatteryThreshold"], .number(50))
        do {
            _ = try await restarted.invoke(method: "configure", arguments: .object(["notifications": .string("yes")]))
            XCTFail("a flag must be a boolean")
        } catch let error as SystemAwakeCapabilityError {
            XCTAssertEqual(error, .invalidArguments)
        }
    }

    func testMigrationSeedsAwakeConfigFromOldPreferences() throws {
        let preference = WidgetPreferences(
            booleanOptions: [
                AwakeWidgetPreferences.allowsDisplaySleepKey: true,
                AwakeWidgetPreferences.lowBatteryProtectionKey: false,
                ProductivityPreferences.awakePower: true
            ],
            integerOptions: [AwakeWidgetPreferences.lowBatteryThresholdKey: 30],
            textOptions: [ProductivityPreferences.awakeApps: "com.b.app, com.a.app"]
        )
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "awakeControl"))
        XCTAssertEqual(entry.capabilityConfig?.capability, SystemAwakeCapability.name)
        let config = try XCTUnwrap(entry.capabilityConfigValue(from: preference))

        let store = makeStore()
        store.setConfig(config, for: SystemAwakeCapability.name)
        let options = AwakeOptions(config: store.config(for: SystemAwakeCapability.name))
        XCTAssertTrue(options.allowsDisplaySleep)
        XCTAssertFalse(options.lowBatteryProtection)
        XCTAssertEqual(options.lowBatteryThreshold, 30)
        XCTAssertTrue(options.onPower)
        XCTAssertEqual(options.apps, ["com.a.app", "com.b.app"])
        XCTAssertTrue(options.hasRules)
        XCTAssertTrue(options.notifications, "untouched options keep the old default")
    }

    func testKeepAwakeAndControlsTilesMigrateWithSizes() throws {
        try Family1MigrationSupport.assertMigratesInPlace([
            .init(legacy: "awakeControl", package: "app.macmaxxing.keep-awake", bundled: true, size: .threeByOne),
            .init(legacy: "systemControls", package: "app.macmaxxing.system-controls", bundled: false, size: .twoByOne)
        ])
    }
}
