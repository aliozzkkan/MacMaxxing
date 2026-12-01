import Foundation
import MacMaxxingCore
@testable import MacMaxxingWidgetRuntime
import XCTest

private final class OpenCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.open"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    private let lock = NSLock()
    private var starts = 0, stops = 0
    var startCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }
    func start() async { lock.withLock { starts += 1 } }
    func stop() async { lock.withLock { stops += 1 } }
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        guard method == "echo" else { throw WidgetCapabilityError.unknownMethod(method) }
        return arguments
    }
}

/// Like `OpenCapability` but declared as serving only the visible dashboard.
private final class DashboardOnlyCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.dashboard"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let runsOnlyWhileDashboardVisible = true
    private let lock = NSLock()
    private var starts = 0, stops = 0
    var startCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }
    func start() async { lock.withLock { starts += 1 } }
    func stop() async { lock.withLock { stops += 1 } }
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { arguments }
}

private final class SensitiveCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.sensitive"
    static let version = 2
    static let permission: WidgetPackageCapability? = .calendar
    func start() async {}
    func stop() async {}
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .string("ok") }
}

/// start()/stop() suspend until the test resumes them, to exercise lifecycle races.
private final class GatedCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.gated"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    private let lock = NSLock()
    private var startGates: [CheckedContinuation<Void, Never>] = []
    private var stopGates: [CheckedContinuation<Void, Never>] = []
    private var _starts = 0, _stops = 0, _running = 0, _overlap = false, _started = false
    var startCount: Int { lock.withLock { _starts } }
    var stopCount: Int { lock.withLock { _stops } }
    var isStarted: Bool { lock.withLock { _started } }
    var sawOverlap: Bool { lock.withLock { _overlap } }

    func start() async {
        lock.withLock { _starts += 1; _running += 1; if _running > 1 { _overlap = true } }
        await withCheckedContinuation { c in lock.withLock { startGates.append(c) } }
        lock.withLock { _running -= 1; _started = true }
    }
    func stop() async {
        lock.withLock { _stops += 1; _running += 1; if _running > 1 { _overlap = true } }
        await withCheckedContinuation { c in lock.withLock { stopGates.append(c) } }
        lock.withLock { _running -= 1; _started = false }
    }
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .bool(isStarted) }

    func resumeStart() async { await resume(\.startGates) }
    func resumeStop() async { await resume(\.stopGates) }
    private func resume(_ gates: ReferenceWritableKeyPath<GatedCapability, [CheckedContinuation<Void, Never>]>) async {
        for _ in 0..<2000 {
            if let c = lock.withLock({ self[keyPath: gates].isEmpty ? nil : self[keyPath: gates].removeFirst() }) {
                c.resume(); return
            }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTFail("gate never entered")
    }
}

/// Counts start/stop and requires a grant; used for grant-change rebinding.
private final class CountingSensitiveCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.counted-sensitive"
    static let version = 1
    static let permission: WidgetPackageCapability? = .calendar
    private let lock = NSLock()
    private var starts = 0, stops = 0
    var startCount: Int { lock.withLock { starts } }
    var stopCount: Int { lock.withLock { stops } }
    func start() async { lock.withLock { starts += 1 } }
    func stop() async { lock.withLock { stops += 1 } }
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .string("ok") }
}

/// `open` only runs while a user action is handled.
private final class UserActionCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.user-action"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let userActionMethods: Set<String> = ["open"]
    private let lock = NSLock()
    private var opened = 0
    var openCount: Int { lock.withLock { opened } }
    func start() async {}
    func stop() async {}
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        lock.withLock { opened += 1 }
        return .bool(true)
    }
}

/// Dashboard-only; `stop()` waits until the test lets it finish.
private final class GatedDashboardCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.gated-dashboard"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let runsOnlyWhileDashboardVisible = true
    private let lock = NSLock()
    private var gate: CheckedContinuation<Void, Never>?
    private var stopping = false
    private var invokes = 0
    var invokeCount: Int { lock.withLock { invokes } }
    func start() async {}
    func stop() async {
        await withCheckedContinuation { c in lock.withLock { gate = c; stopping = true } }
    }
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        lock.withLock { invokes += 1 }
        return .null
    }
    func waitForStop() async {
        while !lock.withLock({ stopping }) { try? await Task.sleep(nanoseconds: 1_000_000) }
    }
    func finishStop() { lock.withLock { gate }?.resume() }
}

final class WidgetCapabilityRegistryTests: XCTestCase {
    private func instance(_ n: Int) -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!, widget: .package(WidgetPackageID(rawValue: "com.example.demo")))
    }

    private func grant(_ caps: Set<String>) -> WidgetPackageGrant {
        WidgetPackageGrant(packageID: WidgetPackageID(rawValue: "com.example.demo"), version: "1", capabilities: caps, networkHosts: [], grantedAt: Date())
    }

    private func req(_ name: String) -> [WidgetCapabilityRequirement] { [WidgetCapabilityRequirement(name: name, version: 1)] }

    func testCapabilityStartsOnFirstAcquireAndStopsWhenLastConsumerReleases() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = OpenCapability()
        await registry.register(cap)
        let a = instance(1), b = instance(2)
        await registry.bind(a, declared: req("test.open"), grant: nil)
        await registry.bind(b, declared: req("test.open"), grant: nil)

        try await registry.acquire("test.open", for: a)
        try await registry.acquire("test.open", for: b)
        XCTAssertEqual(cap.startCount, 1)
        await registry.release("test.open", for: a)
        XCTAssertEqual(cap.stopCount, 0)
        await registry.release("test.open", for: b)
        XCTAssertEqual(cap.stopCount, 1)
        await registry.release("test.open", for: b)
        XCTAssertEqual(cap.stopCount, 1)
    }

    func testInactiveRegistryStopsDashboardOnlyCapabilitiesAndRestartsThemWithTheirConsumers() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = DashboardOnlyCapability()
        let background = OpenCapability()
        await registry.register(cap)
        await registry.register(background)
        let a = instance(1)
        await registry.bind(a, declared: req("test.dashboard") + req("test.open"), grant: nil)
        try await registry.acquire("test.dashboard", for: a)
        try await registry.acquire("test.open", for: a)
        XCTAssertEqual(cap.startCount, 1)

        await registry.setActive(false)
        XCTAssertEqual(cap.stopCount, 1, "a hidden dashboard runs no dashboard-only capability")
        XCTAssertEqual(background.stopCount, 0, "capabilities that did not opt in keep running")
        _ = try await registry.invoke("test.open", method: "echo", arguments: .null, from: a)
        do {
            _ = try await registry.invoke("test.dashboard", method: "echo", arguments: .null, from: a)
            XCTFail("calls fail while inactive")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .unavailable("test.dashboard"))
        }
        // Acquiring while inactive records the consumer but starts nothing.
        let b = instance(2)
        await registry.bind(b, declared: req("test.dashboard"), grant: nil)
        try await registry.acquire("test.dashboard", for: b)
        XCTAssertEqual(cap.startCount, 1)

        await registry.setActive(true)
        XCTAssertEqual(cap.startCount, 2, "consumers kept, so it restarts")
        let echoed = try await registry.invoke("test.dashboard", method: "echo", arguments: .string("x"), from: a)
        XCTAssertEqual(echoed, .string("x"))
    }

    func testUnbindReleasesEverythingInstanceAcquired() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = OpenCapability()
        await registry.register(cap)
        let a = instance(1)
        await registry.bind(a, declared: req("test.open"), grant: nil)
        try await registry.acquire("test.open", for: a)
        await registry.unbind(a)
        XCTAssertEqual(cap.stopCount, 1)
        await assertThrows(.notDeclared("test.open")) { _ = try await registry.invoke("test.open", method: "echo", arguments: .null, from: a) }
    }

    func testPermissionCategoriesListOnlyGrantBearingCapabilities() async {
        let registry = WidgetCapabilityRegistry()
        await registry.register(OpenCapability())
        await registry.register(SensitiveCapability())
        let categories = await registry.permissionCategories()
        XCTAssertEqual(categories, ["test.sensitive": .calendar])
    }

    func testUndeclaredCapabilityIsRejected() async {
        let registry = WidgetCapabilityRegistry()
        await registry.register(OpenCapability())
        let bound = instance(1), unbound = instance(2)
        await registry.bind(bound, declared: [], grant: nil)
        await assertThrows(.notDeclared("test.open")) { _ = try await registry.invoke("test.open", method: "echo", arguments: .null, from: bound) }
        await assertThrows(.notDeclared("test.open")) { _ = try await registry.invoke("test.open", method: "echo", arguments: .null, from: unbound) }
        await assertThrows(.notDeclared("test.open")) { try await registry.acquire("test.open", for: unbound) }
    }

    func testUngrantedSensitiveCapabilityIsRejected() async throws {
        let registry = WidgetCapabilityRegistry()
        await registry.register(SensitiveCapability())
        let a = instance(1)
        await registry.bind(a, declared: req("test.sensitive"), grant: grant([]))
        await assertThrows(.notGranted("test.sensitive")) { try await registry.acquire("test.sensitive", for: a) }
        await registry.bind(a, declared: req("test.sensitive"), grant: grant(["test.sensitive"]))
        try await registry.acquire("test.sensitive", for: a)
        let result = try await registry.invoke("test.sensitive", method: "x", arguments: .null, from: a)
        XCTAssertEqual(result, .string("ok"))
    }

    func testNilPermissionNeedsNoGrantAndErrorsPropagate() async throws {
        let registry = WidgetCapabilityRegistry()
        await registry.register(OpenCapability())
        let a = instance(1)
        await registry.bind(a, declared: req("test.open"), grant: nil)
        try await registry.acquire("test.open", for: a)
        let echoed = try await registry.invoke("test.open", method: "echo", arguments: .number(7), from: a)
        XCTAssertEqual(echoed, .number(7))
        await assertThrows(.unknownMethod("nope")) { _ = try await registry.invoke("test.open", method: "nope", arguments: .null, from: a) }
    }

    func testInvokeWithoutAcquireOrRegistrationIsUnavailable() async {
        let registry = WidgetCapabilityRegistry()
        await registry.register(OpenCapability())
        let a = instance(1)
        await registry.bind(a, declared: req("test.open") + req("test.missing"), grant: nil)
        await assertThrows(.unavailable("test.open")) { _ = try await registry.invoke("test.open", method: "echo", arguments: .null, from: a) }
        await assertThrows(.unavailable("test.missing")) { _ = try await registry.invoke("test.missing", method: "echo", arguments: .null, from: a) }
    }

    func testSupportsRequiresSufficientVersion() async {
        let registry = WidgetCapabilityRegistry()
        await registry.register(OpenCapability())
        let supportsV1 = await registry.supports(WidgetCapabilityRequirement(name: "test.open", version: 1))
        let supportsV2 = await registry.supports(WidgetCapabilityRequirement(name: "test.open", version: 2))
        let supportsUnknown = await registry.supports(WidgetCapabilityRequirement(name: "nope", version: 1))
        XCTAssertTrue(supportsV1)
        XCTAssertFalse(supportsV2)
        XCTAssertFalse(supportsUnknown)
    }

    // MARK: Host features

    func testHostFeatureHoldKeepsCapabilityRunningAfterLastInstanceReleases() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = OpenCapability()
        await registry.register(cap)
        let a = instance(1)
        await registry.bind(a, declared: req("test.open"), grant: nil)
        try await registry.acquire("test.open", for: a)
        try await registry.acquire("test.open", forHostFeature: "commandPalette")
        try await registry.acquire("test.open", forHostFeature: "commandPalette")
        XCTAssertEqual(cap.startCount, 1)

        await registry.unbind(a)
        XCTAssertEqual(cap.stopCount, 0, "the host feature still needs it")

        await registry.release("test.open", forHostFeature: "commandPalette")
        XCTAssertEqual(cap.stopCount, 1, "the last consumer left")
        await assertThrows(.unavailable("test.missing")) { try await registry.acquire("test.missing", forHostFeature: "x") }
    }

    func testHostFeatureHoldIsNotPausedWhileDashboardHidden() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = DashboardOnlyCapability()
        await registry.register(cap)
        let a = instance(1)
        await registry.bind(a, declared: req("test.dashboard"), grant: nil)
        try await registry.acquire("test.dashboard", for: a)
        try await registry.acquire("test.dashboard", forHostFeature: "persistentPlayer")

        await registry.setActive(false)
        XCTAssertEqual(cap.stopCount, 0, "a host feature keeps it running while the dashboard is hidden")

        await registry.release("test.dashboard", forHostFeature: "persistentPlayer")
        XCTAssertEqual(cap.stopCount, 1, "only the paused instance is left")

        // Acquired while hidden by a host feature: starts at once.
        try await registry.acquire("test.dashboard", forHostFeature: "persistentPlayer")
        XCTAssertEqual(cap.startCount, 2)
    }

    // MARK: User action gate

    func testUserActionMethodRejectedFromTimer() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = UserActionCapability()
        await registry.register(cap)
        let a = instance(1)
        await registry.bind(a, declared: req(UserActionCapability.name), grant: nil)
        try await registry.acquire(UserActionCapability.name, for: a)
        await assertThrows(.requiresUserAction) {
            _ = try await registry.invoke(UserActionCapability.name, method: "open", arguments: .null, from: a)
        }

        // Through the runtime: a timer is not a user action.
        let log = LockedBox<[String]>([])
        let runtime = WidgetScriptRuntime(
            envelope: RuntimeTestEnvelope.make(script: """
            widget.every(2, function () { host.call("test.user-action", "open", {}); });
            """, capabilities: [UserActionCapability.name]),
            instance: a,
            settings: [:],
            bridge: RegistryBridge(registry: registry, instance: a),
            trust: .community,
            log: { line in log.mutate { $0.append(line) } }
        )
        addTeardownBlock { await runtime.stop() }
        await runtime.start()
        let deadline = Date().addingTimeInterval(4)
        while !log.value.contains(where: { $0.contains("requiresUserAction") }), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(log.value.contains { $0.contains("host.call test.user-action.open rejected: requiresUserAction") }, "\(log.value)")
        XCTAssertEqual(cap.openCount, 0)
    }

    func testUnavailableRejectionIsNotLoggedWhilePausedButIsOtherwise() async throws {
        let registry = WidgetCapabilityRegistry()
        let a = instance(1)
        // Declared but not registered: every call fails with `.unavailable`, as for a paused capability.
        await registry.bind(a, declared: req(UserActionCapability.name), grant: nil)
        let log = LockedBox<[String]>([])
        let runtime = WidgetScriptRuntime(
            envelope: RuntimeTestEnvelope.make(script: """
            widget.onAction(function () { host.call("test.user-action", "open", {}); });
            """, capabilities: [UserActionCapability.name]),
            instance: a,
            settings: [:],
            bridge: RegistryBridge(registry: registry, instance: a),
            trust: .community,
            log: { line in log.mutate { $0.append(line) } }
        )
        addTeardownBlock { await runtime.stop() }
        await runtime.start()
        await runtime.setHidden(true)
        await runtime.send(action: "go", payload: .null)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(log.value.contains { $0.contains("rejected") }, "\(log.value)")

        await runtime.setHidden(false)
        await runtime.send(action: "go", payload: .null)
        let deadline = Date().addingTimeInterval(10)
        while !log.value.contains(where: { $0.contains("unavailable") }), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(log.value.contains { $0.contains("rejected: unavailable") }, "\(log.value)")
    }

    func testUserActionMethodAcceptedWithinOneSecondOfAction() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = UserActionCapability()
        await registry.register(cap)
        let a = instance(1)
        await registry.bind(a, declared: req(UserActionCapability.name), grant: nil)
        try await registry.acquire(UserActionCapability.name, for: a)
        let direct = try await registry.invoke(UserActionCapability.name, method: "open", arguments: .null, from: a, userInitiated: true)
        XCTAssertEqual(direct, .bool(true))

        let runtime = WidgetScriptRuntime(
            envelope: RuntimeTestEnvelope.make(script: """
            widget.onAction(function (name) {
              host.call("test.user-action", "open", {}).then(function () { widget.setState({ opened: true }); });
            });
            """, capabilities: [UserActionCapability.name]),
            instance: a,
            settings: [:],
            bridge: RegistryBridge(registry: registry, instance: a),
            trust: .community
        )
        let recorder = UpdateRecorder(stream: runtime.updates)
        addTeardownBlock { await runtime.stop() }
        await runtime.start()
        await runtime.send(action: "open", payload: .null)
        let opened = await recorder.waitFor { $0.state["opened"] == true }
        XCTAssertNotNil(opened)
        XCTAssertEqual(cap.openCount, 2)
    }

    func testHiddenDashboardHidesHostHeldCapabilityFromInstances() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = DashboardOnlyCapability()
        await registry.register(cap)
        let a = instance(1)
        await registry.bind(a, declared: req("test.dashboard"), grant: nil)
        try await registry.acquire("test.dashboard", for: a)
        try await registry.acquire("test.dashboard", forHostFeature: "persistentPlayer")

        await registry.setActive(false)
        XCTAssertEqual(cap.stopCount, 0, "the host feature keeps the service running")
        await assertThrows(.unavailable("test.dashboard")) {
            _ = try await registry.invoke("test.dashboard", method: "echo", arguments: .null, from: a)
        }

        await registry.setActive(true)
        let echoed = try await registry.invoke("test.dashboard", method: "echo", arguments: .string("x"), from: a)
        XCTAssertEqual(echoed, .string("x"))
    }

    func testUserActionWindowExpiresOneSecondAfterAction() async throws {
        let clock = FakeClock(Date(timeIntervalSince1970: 1_000_000))
        let bridge = FakeBridge()
        let runtime = WidgetScriptRuntime(
            envelope: RuntimeTestEnvelope.make(script: """
            widget.onAction(function (name) { host.call("test.events", name, {}); });
            host.on("test.events", "tick", function (p) { host.call("test.events", p.method, {}); });
            """, capabilities: ["test.events"]),
            instance: instance(1),
            settings: [:],
            bridge: bridge,
            trust: .community,
            clock: { clock.now }
        )
        addTeardownBlock { await runtime.stop() }
        await runtime.start()
        await runtime.send(action: "fromAction", payload: .null)
        clock.advance(0.9)
        await runtime.deliverEvent(capability: "test.events", event: "tick", payload: ["method": "withinWindow"])
        clock.advance(0.2)
        await runtime.deliverEvent(capability: "test.events", event: "tick", payload: ["method": "afterWindow"])
        let deadline = Date().addingTimeInterval(2)
        while bridge.capabilityCalls.count < 3, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        let calls = Dictionary(uniqueKeysWithValues: bridge.capabilityCalls.map { ($0.method, $0.userInitiated) })
        XCTAssertEqual(calls, ["fromAction": true, "withinWindow": true, "afterWindow": false])
    }

    func testSettingsChangeCountsAsAUserAction() async throws {
        let bridge = FakeBridge()
        let runtime = WidgetScriptRuntime(
            envelope: RuntimeTestEnvelope.make(script: """
            host.call("test.events", "atStart", {});
            widget.onSettings(function () { host.call("test.events", "afterSettings", {}); });
            """, capabilities: ["test.events"]),
            instance: instance(1),
            settings: [:],
            bridge: bridge,
            trust: .community
        )
        addTeardownBlock { await runtime.stop() }
        await runtime.start()
        await runtime.updateSettings(["mode": "b"])
        let deadline = Date().addingTimeInterval(2)
        while bridge.capabilityCalls.count < 2, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        let calls = Dictionary(uniqueKeysWithValues: bridge.capabilityCalls.map { ($0.method, $0.userInitiated) })
        XCTAssertEqual(calls, ["atStart": false, "afterSettings": true])
    }

    // MARK: Phase 1 follow-ups

    func testGrantChangeRebindsInstance() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = CountingSensitiveCapability()
        await registry.register(cap)
        let a = instance(1)
        let name = CountingSensitiveCapability.name
        await registry.bind(a, declared: req(name), grant: grant([name]))
        try await registry.acquire(name, for: a)
        XCTAssertEqual(cap.startCount, 1)

        // Rebinding with the same grant keeps the acquisition.
        await registry.bind(a, declared: req(name), grant: grant([name]))
        XCTAssertEqual(cap.stopCount, 0)
        let ok = try await registry.invoke(name, method: "x", arguments: .null, from: a)
        XCTAssertEqual(ok, .string("ok"))

        // The user revoked the grant: the instance loses the capability and it stops.
        await registry.bind(a, declared: req(name), grant: grant([]))
        XCTAssertEqual(cap.stopCount, 1)
        await assertThrows(.notGranted(name)) { _ = try await registry.invoke(name, method: "x", arguments: .null, from: a) }
    }

    func testStoppingCapabilityRejectsCallsBeforeStopFinishes() async throws {
        let registry = WidgetCapabilityRegistry()
        let cap = GatedDashboardCapability()
        await registry.register(cap)
        let a = instance(1)
        await registry.bind(a, declared: req(GatedDashboardCapability.name), grant: nil)
        try await registry.acquire(GatedDashboardCapability.name, for: a)
        // The dashboard hides: the instance stays a consumer while the capability stops.
        let hide = Task { await registry.setActive(false) }
        await cap.waitForStop()
        await assertThrows(.unavailable(GatedDashboardCapability.name)) {
            _ = try await registry.invoke(GatedDashboardCapability.name, method: "x", arguments: .null, from: a)
        }
        XCTAssertEqual(cap.invokeCount, 0, "no call reaches a capability that is shutting down")
        cap.finishStop()
        await hide.value
    }

    func testRebindDuringUnbindKeepsTheNewAcquisition() async throws {
        let (registry, cap, ids) = await gatedSetup(1)
        let first = Task { try await registry.acquire("test.gated", for: ids[0]) }
        await cap.resumeStart()
        try await first.value
        let unbind = Task { await registry.unbind(ids[0]) }
        while cap.stopCount == 0 { await Task.yield() }
        // The host re-places the instance while the old binding is still being released.
        await registry.bind(ids[0], declared: req("test.gated"), grant: nil)
        let reacquire = Task { try await registry.acquire("test.gated", for: ids[0]) }
        await cap.resumeStop()
        await cap.resumeStart()
        await unbind.value
        try await reacquire.value
        XCTAssertTrue(cap.isStarted)
        let value = try await registry.invoke("test.gated", method: "x", arguments: .null, from: ids[0])
        XCTAssertEqual(value, .bool(true))
    }

    func testRejectedHostCallIsLoggedToConsole() async throws {
        let log = LockedBox<[String]>([])
        let bridge = FakeBridge()
        bridge.failure = .unavailable("system.health")
        let runtime = WidgetScriptRuntime(
            envelope: RuntimeTestEnvelope.make(script: """
            function refresh() { host.call("system.health", "read", {}).then(function (v) { widget.setState(v); }).catch(function () {}); }
            refresh();
            """, capabilities: ["system.health"]),
            instance: instance(1),
            settings: [:],
            bridge: bridge,
            trust: .community,
            log: { line in log.mutate { $0.append(line) } }
        )
        addTeardownBlock { await runtime.stop() }
        await runtime.start()
        let deadline = Date().addingTimeInterval(2)
        while log.value.isEmpty, Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(log.value, ["[community.example.events] host.call system.health.read rejected: unavailable(\"system.health\")"])
    }

    private func gatedSetup(_ n: Int = 2) async -> (WidgetCapabilityRegistry, GatedCapability, [WidgetInstanceID]) {
        let registry = WidgetCapabilityRegistry()
        let cap = GatedCapability()
        await registry.register(cap)
        let ids = (1...n).map { instance($0) }
        for id in ids { await registry.bind(id, declared: req("test.gated"), grant: nil) }
        return (registry, cap, ids)
    }

    func testConcurrentAcquiresBothWaitForSingleStart() async throws {
        let (registry, cap, ids) = await gatedSetup()
        let first = Task { try await registry.acquire("test.gated", for: ids[0]); return cap.isStarted }
        let second = Task { try await registry.acquire("test.gated", for: ids[1]); return cap.isStarted }
        await cap.resumeStart()
        let results = [try await first.value, try await second.value]
        XCTAssertEqual(results, [true, true])
        XCTAssertEqual(cap.startCount, 1)
        XCTAssertEqual(cap.stopCount, 0)
    }

    func testReleaseDuringStartEndsStopped() async throws {
        let (registry, cap, ids) = await gatedSetup(1)
        let acquire = Task { try await registry.acquire("test.gated", for: ids[0]) }
        while cap.startCount == 0 { await Task.yield() }
        let release = Task { await registry.release("test.gated", for: ids[0]) }
        await cap.resumeStart()
        await cap.resumeStop()
        try await acquire.value
        await release.value
        XCTAssertFalse(cap.isStarted)
        XCTAssertEqual(cap.startCount, 1)
        XCTAssertEqual(cap.stopCount, 1)
        XCTAssertFalse(cap.sawOverlap)
    }

    func testAcquireDuringStopRestartsAfterStopFinishes() async throws {
        let (registry, cap, ids) = await gatedSetup()
        let first = Task { try await registry.acquire("test.gated", for: ids[0]) }
        await cap.resumeStart()
        try await first.value
        let release = Task { await registry.release("test.gated", for: ids[0]) }
        while cap.stopCount == 0 { await Task.yield() }
        let reacquire = Task { try await registry.acquire("test.gated", for: ids[1]) }
        await cap.resumeStop()
        await cap.resumeStart()
        await release.value
        try await reacquire.value
        XCTAssertTrue(cap.isStarted)
        XCTAssertEqual(cap.startCount, 2)
        XCTAssertEqual(cap.stopCount, 1)
        XCTAssertFalse(cap.sawOverlap)
        let value = try await registry.invoke("test.gated", method: "x", arguments: .null, from: ids[1])
        XCTAssertEqual(value, .bool(true))
    }

    func testAcquireRacingUnbindLeavesNoStaleConsumer() async throws {
        let (registry, cap, ids) = await gatedSetup(1)
        let first = Task { try await registry.acquire("test.gated", for: ids[0]) }
        await cap.resumeStart()
        try await first.value
        let unbind = Task { await registry.unbind(ids[0]) }
        while cap.stopCount == 0 { await Task.yield() }
        // Binding is already gone, so a concurrent acquire cannot register a consumer.
        await assertThrows(.notDeclared("test.gated")) { try await registry.acquire("test.gated", for: ids[0]) }
        await cap.resumeStop()
        await unbind.value
        XCTAssertFalse(cap.isStarted)
        XCTAssertEqual(cap.stopCount, 1)
    }

    private func assertThrows(_ expected: WidgetCapabilityError, _ body: () async throws -> Void, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await body()
            XCTFail("expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, expected, file: file, line: line)
        }
    }
}
