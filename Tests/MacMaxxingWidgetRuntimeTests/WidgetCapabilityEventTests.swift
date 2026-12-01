import Foundation
import MacMaxxingCore
@testable import MacMaxxingWidgetRuntime
import XCTest

/// Keeps the sink the registry attaches, so tests can emit events like a real capability.
final class EmittingCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.events"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    private let sink = LockedBox<(any WidgetCapabilityEventSink)?>(nil)

    func attach(events: any WidgetCapabilityEventSink) { sink.mutate { $0 = events } }
    func start() async {}
    func stop() async {}
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .null }

    func emit(_ event: String, _ payload: JSONValue) {
        sink.value?.emit(Self.name, event: event, payload: payload)
    }
}

/// Dashboard-only and emitting; a host feature can keep it running while hidden.
final class PausableEmittingCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.pausable-events"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let runsOnlyWhileDashboardVisible = true
    private let sink = LockedBox<(any WidgetCapabilityEventSink)?>(nil)

    func attach(events: any WidgetCapabilityEventSink) { sink.mutate { $0 = events } }
    func start() async {}
    func stop() async {}
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .null }
    func emit(_ n: Int) { sink.value?.emit(Self.name, event: "changed", payload: .number(Double(n))) }
}

/// A bridge that routes capability calls through a real registry, like the app's host bridge.
final class RegistryBridge: WidgetHostBridge, @unchecked Sendable {
    let registry: WidgetCapabilityRegistry
    let instance: WidgetInstanceID

    init(registry: WidgetCapabilityRegistry, instance: WidgetInstanceID) {
        self.registry = registry
        self.instance = instance
    }

    func callCapability(_ name: String, method: String, arguments: JSONValue, userInitiated: Bool) async throws -> JSONValue {
        if !userInitiated, await registry.requiresUserAction(name, method: method) {
            throw WidgetCapabilityError.requiresUserAction
        }
        try await registry.acquire(name, for: instance)
        return try await registry.invoke(name, method: method, arguments: arguments, from: instance, userInitiated: userInitiated)
    }

    func fetch(_ request: WidgetFetchRequest) async throws -> WidgetFetchResponse {
        throw WidgetCapabilityError.unavailable("fetch")
    }

    func loadStorage() -> JSONValue { .null }
    func saveStorage(_ value: JSONValue) throws {}
}

enum RuntimeTestEnvelope {
    static func make(id: String = "community.example.events", script: String, capabilities: [String]) -> WidgetPackageEnvelope {
        let sizes: [AppWidgetSize] = [.twoByThree, .twoByFour]
        let node = WidgetViewNode.text("{{state.a}}", style: .value)
        return WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: id),
                version: "1.0.0",
                author: WidgetPackageAuthor(name: "Example"),
                presentation: WidgetPackagePresentation(
                    title: "Olay",
                    summary: "Olay denemesi.",
                    category: "Sistem",
                    systemImageName: "bolt",
                    defaultSize: sizes[0],
                    allowedSizes: sizes
                ),
                capabilities: capabilities.map { WidgetCapabilityRequirement(name: $0, version: 1) }
            ),
            views: Dictionary(uniqueKeysWithValues: sizes.map { ($0.rawValue, node) }),
            script: script
        )
    }
}

final class WidgetCapabilityEventTests: XCTestCase {
    private func instance(_ n: Int) -> WidgetInstanceID {
        WidgetInstanceID(
            pageID: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!,
            widget: .package(WidgetPackageID(rawValue: "com.example.events"))
        )
    }

    private let declared = [WidgetCapabilityRequirement(name: EmittingCapability.name, version: 1)]

    func testEventReachesOnlyInstancesThatAcquiredCapability() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = EmittingCapability()
        await registry.register(capability)
        let received = LockedBox<[(WidgetInstanceID, String, String, JSONValue)]>([])
        registry.setEventHandler { id, name, event, payload in received.mutate { $0.append((id, name, event, payload)) } }
        let a = instance(1), b = instance(2)
        await registry.bind(a, declared: declared, grant: nil)
        await registry.bind(b, declared: declared, grant: nil)
        try await registry.acquire(EmittingCapability.name, for: a)

        capability.emit("changed", ["n": 1])
        try await waitUntil { received.value.count == 1 }
        try await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertEqual(received.value.count, 1)
        XCTAssertEqual(received.value.first?.0, a)
        XCTAssertEqual(received.value.first?.1, EmittingCapability.name)
        XCTAssertEqual(received.value.first?.2, "changed")
        XCTAssertEqual(received.value.first?.3, ["n": 1])

        // After release nothing reaches the instance any more.
        await registry.release(EmittingCapability.name, for: a)
        capability.emit("changed", ["n": 2])
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertEqual(received.value.count, 1)
    }

    func testEventsAreCoalescedToFourPerSecond() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = EmittingCapability()
        await registry.register(capability)
        let received = LockedBox<[JSONValue]>([])
        registry.setEventHandler { _, _, _, payload in received.mutate { $0.append(payload) } }
        let a = instance(1)
        await registry.bind(a, declared: declared, grant: nil)
        try await registry.acquire(EmittingCapability.name, for: a)

        let began = Date()
        for n in 0..<40 {
            capability.emit("tick", .number(Double(n)))
            let next = began.addingTimeInterval(Double(n + 1) * 0.025)
            let wait = next.timeIntervalSinceNow
            if wait > 0 { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
        }
        // The rate limit is per wall-clock second, so measure how long the emits really took:
        // a loaded CI runner can stretch the nominal one second and legitimately allow more deliveries.
        let elapsed = Date().timeIntervalSince(began)
        let allowed = Int((elapsed * 4).rounded(.up)) + 1
        // Let the trailing delivery go out.
        try await Task.sleep(nanoseconds: 400_000_000)

        XCTAssertLessThanOrEqual(received.value.count, allowed, "\(received.value.count) deliveries for 40 emits in \(elapsed) s")
        XCTAssertGreaterThanOrEqual(received.value.count, 2)
        XCTAssertEqual(received.value.last, .number(39), "the latest payload is delivered")
    }

    func testEventsOfDashboardOnlyCapabilityAreDroppedWhileHidden() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = PausableEmittingCapability()
        await registry.register(capability)
        let received = LockedBox<[JSONValue]>([])
        registry.setEventHandler { _, _, _, payload in received.mutate { $0.append(payload) } }
        let a = instance(1)
        await registry.bind(a, declared: [WidgetCapabilityRequirement(name: PausableEmittingCapability.name, version: 1)], grant: nil)
        try await registry.acquire(PausableEmittingCapability.name, for: a)
        try await registry.acquire(PausableEmittingCapability.name, forHostFeature: "host")

        await registry.setActive(false)
        capability.emit(1)
        try await Task.sleep(nanoseconds: 350_000_000)
        XCTAssertTrue(received.value.isEmpty, "widgets see nothing while the dashboard is hidden")

        await registry.setActive(true)
        capability.emit(2)
        try await waitUntil { received.value == [.number(2)] }
        XCTAssertEqual(received.value, [.number(2)])
    }

    func testHostOnForUndeclaredCapabilityThrowsInScript() async throws {
        let envelope = RuntimeTestEnvelope.make(script: """
        var error = null;
        try { host.on("test.undeclared", "changed", function () {}); } catch (e) { error = e.message; }
        host.on("test.events", "changed", function (payload) { widget.setState({ error: error, got: payload.n }); });
        widget.setState({ error: error });
        """, capabilities: [EmittingCapability.name])
        let runtime = WidgetScriptRuntime(
            envelope: envelope,
            instance: instance(1),
            settings: [:],
            bridge: FakeBridge(),
            trust: .community
        )
        let recorder = UpdateRecorder(stream: runtime.updates)
        addTeardownBlock { await runtime.stop() }
        await runtime.start()

        let started = await recorder.waitFor { $0.state["error"] != nil }
        XCTAssertEqual(started?.state["error"], "capability not declared: test.undeclared")

        await runtime.deliverEvent(capability: EmittingCapability.name, event: "changed", payload: ["n": 7])
        let delivered = await recorder.waitFor { $0.state["got"] == 7 }
        XCTAssertNotNil(delivered)
        XCTAssertEqual(delivered?.status, .running)

        // Events nobody listens to are ignored.
        await runtime.deliverEvent(capability: EmittingCapability.name, event: "other", payload: ["n": 8])
        await recorder.settle()
        XCTAssertEqual(recorder.updates.last?.state["got"], 7)
    }

    private func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
    }
}
