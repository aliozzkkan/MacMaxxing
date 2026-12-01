import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
@testable import MacMaxxingWidgetRuntime
import XCTest

private final class HostEventCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.host-events"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    private let lock = NSLock()
    private var sink: (any WidgetCapabilityEventSink)?

    func attach(events: any WidgetCapabilityEventSink) { lock.withLock { sink = events } }
    func start() async {}
    func stop() async {}
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .null }
    func emit(_ payload: JSONValue, event: String = "changed") { lock.withLock { sink }?.emit(Self.name, event: event, payload: payload) }
}

/// `open` only runs for user actions; counts starts.
private final class GatedOpenCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.gated-open"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let userActionMethods: Set<String> = ["open"]
    private let lock = NSLock()
    private var starts = 0
    var startCount: Int { lock.withLock { starts } }
    func start() async { lock.withLock { starts += 1 } }
    func stop() async {}
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .bool(true) }
}

/// The host routes capability events to the scripts of instances that use the capability, and
/// revokes an instance's content handles when it stops.
@MainActor
final class PackageWidgetHostEventTests: XCTestCase {
    func testCapabilityEventReachesThePlacedScriptAndContentIsRevokedOnRemoval() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = HostEventCapability()
        await registry.register(capability)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HostEvents-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let host = PackageWidgetHost(
            registry: registry,
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: PackageWidgetStorage(directory: directory),
            languages: { ["tr"] }
        )
        let envelope = PackageWidgetTestFixture.envelope(
            script: """
            host.on("test.host-events", "changed", function (payload) { widget.setState({ summary: payload.text }); });
            host.call("test.host-events", "subscribe", {}).then(function () { widget.setState({ summary: "ready" }); });
            """,
            capabilities: [WidgetCapabilityRequirement(name: HostEventCapability.name, version: 1)]
        )
        let page = PackageWidgetTestFixture.page(widgets: [.package(PackageWidgetTestFixture.packageID)])
        let instance = WidgetInstanceID(pageID: page.id, widget: .package(PackageWidgetTestFixture.packageID))
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        try await waitUntil { host.tiles[instance]?.state["summary"] == .string("ready") }

        capability.emit(.object(["text": .string("yeni veri")]))
        try await waitUntil { host.tiles[instance]?.state["summary"] == .string("yeni veri") }
        XCTAssertEqual(host.tiles[instance]?.state["summary"], .string("yeni veri"))

        let handle = host.content.register(.text("x"), owner: .instance(instance))
        XCTAssertEqual(host.content.text(for: handle), "x")
        host.sync(pages: [PackageWidgetTestFixture.page(id: page.id, widgets: [])], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        XCTAssertNil(host.content.text(for: handle), "a removed instance's handles stop resolving")
        await host.waitForLifecycle()
    }

    func testSlowHandlerKeepsOneLatestPayloadPerEventAndActionsStayPrompt() async throws {
        // A fast coalescer interval floods the host with two event names.
        let registry = WidgetCapabilityRegistry(eventInterval: 0.005)
        let capability = HostEventCapability()
        await registry.register(capability)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HostEventBacklog-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let host = PackageWidgetHost(
            registry: registry,
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: PackageWidgetStorage(directory: directory),
            languages: { ["tr"] }
        )
        let envelope = PackageWidgetTestFixture.envelope(
            script: """
            function busy() { var t = Date.now(); while (Date.now() - t < 200) {} }
            host.on("test.host-events", "a", function (p) { busy(); widget.setState({ summary: "a" + p.n, status: widget.storage.get() }); });
            host.on("test.host-events", "b", function (p) { busy(); widget.setState({ summary: "b" + p.n }); });
            widget.onAction(function (name) { widget.setState({ status: name }); });
            host.call("test.host-events", "subscribe", {}).then(function () { widget.setState({ summary: "ready" }); });
            """,
            capabilities: [WidgetCapabilityRequirement(name: HostEventCapability.name, version: 1)]
        )
        let page = PackageWidgetTestFixture.page(widgets: [.package(PackageWidgetTestFixture.packageID)])
        let instance = WidgetInstanceID(pageID: page.id, widget: .package(PackageWidgetTestFixture.packageID))
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        try await waitUntil { host.tiles[instance]?.state["summary"] == .string("ready") }

        var maximumPending = 0
        for n in 0..<60 {
            capability.emit(.object(["n": .number(Double(n))]), event: n % 2 == 0 ? "a" : "b")
            try await Task.sleep(nanoseconds: 10_000_000)
            maximumPending = max(maximumPending, host.pendingEventCount(for: instance))
        }
        XCTAssertLessThanOrEqual(maximumPending, 2, "one waiting slot per event name")

        let sent = Date()
        host.send("tapped", payload: .null, to: instance)
        try await waitUntil { host.tiles[instance]?.state["status"] == .string("tapped") }
        XCTAssertEqual(host.tiles[instance]?.state["status"], .string("tapped"))
        XCTAssertLessThan(Date().timeIntervalSince(sent), 0.9, "an action waits at most for the event in flight")

        // The newest payload of each event is what the script sees last.
        try await waitUntil { host.tiles[instance]?.state["summary"] == .string("b59") || host.tiles[instance]?.state["summary"] == .string("a58") }
        try await waitUntil { host.pendingEventCount(for: instance) == 0 }
        let last = host.tiles[instance]?.state["summary"]
        XCTAssertTrue(last == .string("b59") || last == .string("a58"), "\(String(describing: last))")
        host.stopAll()
        await host.waitForLifecycle()
    }

    func testRejectedBackgroundCallDoesNotStartTheCapability() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = GatedOpenCapability()
        await registry.register(capability)
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(PackageWidgetTestFixture.packageID))
        await registry.bind(instance, declared: [WidgetCapabilityRequirement(name: GatedOpenCapability.name, version: 1)], grant: nil)
        let bridge = PackageWidgetBridge(
            instance: instance,
            registry: registry,
            network: URLSessionPackageWidgetNetwork(),
            storage: PackageWidgetStorage(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            approvedHosts: { [] }
        )
        do {
            _ = try await bridge.callCapability(GatedOpenCapability.name, method: "open", arguments: .null, userInitiated: false)
            XCTFail("a background call must be rejected")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction)
        }
        XCTAssertEqual(capability.startCount, 0, "rejected before acquiring")
        let opened = try await bridge.callCapability(GatedOpenCapability.name, method: "open", arguments: .null, userInitiated: true)
        XCTAssertEqual(opened, .bool(true))
        XCTAssertEqual(capability.startCount, 1)
    }

    func testRelocationMovesStorageOnlyAfterTheOldInstanceStopped() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("HostRelocation-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let storage = PackageWidgetStorage(directory: directory)
        let host = PackageWidgetHost(
            registry: WidgetCapabilityRegistry(),
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: storage,
            languages: { ["tr"] }
        )
        // The script writes storage on every timer tick: after relocation nothing may reach the old key.
        let envelope = PackageWidgetTestFixture.envelope(script: """
        var n = 0;
        widget.storage.set({ n: n });
        widget.every(2, function () { n += 1; widget.storage.set({ n: n }); });
        widget.setState({ summary: "ready" });
        """)
        let widget = DashboardWidgetID.package(PackageWidgetTestFixture.packageID)
        let pageA = PackageWidgetTestFixture.page(widgets: [widget])
        let pageB = PackageWidgetTestFixture.page(widgets: [])
        let from = WidgetInstanceID(pageID: pageA.id, widget: widget)
        let to = WidgetInstanceID(pageID: pageB.id, widget: widget)
        let record = PackageWidgetTestFixture.record(envelope)
        host.sync(pages: [pageA, pageB], records: [record], settings: [:])
        try await waitUntil { host.tiles[from]?.state["summary"] == .string("ready") }
        try storage.save(.object(["stale": .bool(true)]), for: to)

        host.relocate([PackageInstanceRelocation.Move(from: from, to: to)])
        var movedA = pageA, movedB = pageB
        movedA.visibleWidgets = []
        movedB.visibleWidgets = [widget]
        host.sync(pages: [movedA, movedB], records: [record], settings: [:])
        await host.waitForLifecycle()
        try await Task.sleep(nanoseconds: 2_500_000_000)

        XCTAssertEqual(storage.load(for: from), .null, "the stopped instance wrote nothing afterwards")
        XCTAssertNotEqual(storage.load(for: to), .object(["stale": .bool(true)]), "the old instance's storage replaced the stale file")
        host.stopAll()
        await host.waitForLifecycle()
    }

    func testResetDropsAppearanceAndPackageSettingsTogether() {
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(PackageWidgetTestFixture.packageID))
        let other = WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "com.example.other")))
        var appearance = WidgetPreferences()
        appearance.textOptions[WidgetAppearancePreferences.surfaceColorKey] = "FF0000"
        var preferences: [DashboardWidgetID: WidgetPreferences] = [instance.widget: appearance, other.widget: appearance]
        var settings: [String: [String: JSONValue]] = [instance.storageKey: ["mode": .string("b")], other.storageKey: ["mode": .string("c")]]
        PackageWidgetSettings.resetting(instance, preferences: &preferences, settings: &settings)
        XCTAssertNil(preferences[instance.widget])
        XCTAssertNil(settings[instance.storageKey])
        XCTAssertEqual(preferences[other.widget], appearance)
        XCTAssertEqual(settings[other.storageKey], ["mode": .string("c")])
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
    }
}
