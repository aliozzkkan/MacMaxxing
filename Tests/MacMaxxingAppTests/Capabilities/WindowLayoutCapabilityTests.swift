import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
private final class FakeWindowLayoutControl: WindowLayoutControlling {
    var isTrusted = true
    var isFeatureEnabled = false
    var targetAppName: String? = "Safari"
    var gap = 0.0
    var result = WindowSnapResult.done
    private(set) var performed: [WindowSnapAction] = []
    private(set) var explanationCount = 0
    private(set) var beginCount = 0
    private(set) var endCount = 0
    private(set) var frontmostHandler: (@MainActor () -> Void)?

    func perform(_ action: WindowSnapAction) -> WindowSnapResult {
        performed.append(action)
        return isTrusted ? result : .permissionRequired
    }

    func presentAccessExplanation() { explanationCount += 1 }
    func beginTracking() { beginCount += 1 }
    func endTracking() { endCount += 1 }
    func startObserving(_ handler: @escaping @MainActor () -> Void) { frontmostHandler = handler }
    func stopObserving() { frontmostHandler = nil }
}

private final class CapturingSink: WidgetCapabilityEventSink, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [(capability: String, event: String, payload: JSONValue)] = []

    var events: [(capability: String, event: String, payload: JSONValue)] { lock.withLock { stored } }

    func emit(_ capability: String, event: String, payload: JSONValue) {
        lock.withLock { stored.append((capability, event, payload)) }
    }
}

/// The `window.layout` capability with a fake control: no test moves a real window.
@MainActor
final class WindowLayoutCapabilityTests: LocalizedTestCase {
    private static let packageID = WidgetPackageID(rawValue: "app.macmaxxing.window-layout")

    private func instance() -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!, widget: .package(Self.packageID))
    }

    private func bound(_ control: FakeWindowLayoutControl) async throws -> (WidgetCapabilityRegistry, WidgetInstanceID) {
        let registry = WidgetCapabilityRegistry()
        await registry.register(WindowLayoutCapability(control: control))
        let id = instance()
        let grant = WidgetPackageGrant(packageID: Self.packageID, version: "1.0.0", capabilities: [WindowLayoutCapability.name],
                                       networkHosts: [], grantedAt: Date())
        await registry.bind(id, declared: [WidgetCapabilityRequirement(name: WindowLayoutCapability.name, version: 1)], grant: grant)
        try await registry.acquire(WindowLayoutCapability.name, for: id)
        return (registry, id)
    }

    func testMovingAWindowNeedsAUserAction() async throws {
        let control = FakeWindowLayoutControl()
        let (registry, id) = try await bound(control)
        for method in ["perform", "requestAccess", "configure"] {
            do {
                _ = try await registry.invoke(WindowLayoutCapability.name, method: method,
                                              arguments: .object(["action": .string("maximize"), "gap": .number(4)]), from: id)
                XCTFail("\(method) must need a user action")
            } catch let error as WidgetCapabilityError {
                XCTAssertEqual(error, .requiresUserAction, method)
            }
        }
        XCTAssertTrue(control.performed.isEmpty)
        XCTAssertEqual(control.explanationCount, 0)
        XCTAssertEqual(control.gap, 0)
        _ = try await registry.invoke(WindowLayoutCapability.name, method: "status", arguments: .null, from: id)
    }

    func testPerformRunsTheActionEvenWhenTheHotkeyFeatureIsOff() async throws {
        let control = FakeWindowLayoutControl()
        XCTAssertFalse(control.isFeatureEnabled)
        let (registry, id) = try await bound(control)

        let done = try await registry.invoke(WindowLayoutCapability.name, method: "perform",
                                             arguments: .object(["action": .string("leftHalf")]), from: id, userInitiated: true)
        XCTAssertEqual(control.performed, [.leftHalf])
        XCTAssertEqual(done["result"], .string("done"))
        XCTAssertEqual(done["status"]?["featureEnabled"], .bool(false))

        for (result, name) in [(WindowSnapResult.noWindow, "noWindow"), (.notResizable, "notResizable")] {
            control.result = result
            let reply = try await registry.invoke(WindowLayoutCapability.name, method: "perform",
                                                  arguments: .object(["action": .string("maximize")]), from: id, userInitiated: true)
            XCTAssertEqual(reply["result"], .string(name))
        }

        control.isTrusted = false
        let denied = try await registry.invoke(WindowLayoutCapability.name, method: "perform",
                                               arguments: .object(["action": .string("center")]), from: id, userInitiated: true)
        XCTAssertEqual(denied["result"], .string("permissionRequired"))
        XCTAssertEqual(denied["status"]?["trusted"], .bool(false))
    }

    func testUnknownActionIsRejectedWithoutMovingAnything() async throws {
        let control = FakeWindowLayoutControl()
        let (registry, id) = try await bound(control)
        for arguments in [JSONValue.null, .object([:]), .object(["action": .string("explode")]), .object(["action": .number(3)])] {
            do {
                _ = try await registry.invoke(WindowLayoutCapability.name, method: "perform", arguments: arguments, from: id, userInitiated: true)
                XCTFail("must reject \(arguments)")
            } catch let error as OfficialStatusCapabilityError {
                guard case .invalidArguments = error else { return XCTFail("\(error)") }
            }
        }
        XCTAssertTrue(control.performed.isEmpty)
    }

    func testStatusReportsPermissionTargetAndGap() async throws {
        let control = FakeWindowLayoutControl()
        control.gap = 8
        let (registry, id) = try await bound(control)

        let ready = try await registry.invoke(WindowLayoutCapability.name, method: "status", arguments: .null, from: id)
        XCTAssertEqual(ready["trusted"], .bool(true))
        XCTAssertEqual(ready["targetApp"], .string("Safari"))
        XCTAssertEqual(ready["gap"], .number(8))
        XCTAssertEqual(ready["gapOptions"], .array([0, 4, 8, 12].map { .number($0) }))

        control.isTrusted = false
        control.targetAppName = nil
        let blocked = try await registry.invoke(WindowLayoutCapability.name, method: "status", arguments: .null, from: id)
        XCTAssertEqual(blocked["trusted"], .bool(false))
        XCTAssertEqual(blocked["targetApp"], .null)
    }

    func testActionsListEveryLayoutWithTitlesAndSymbols() async throws {
        let control = FakeWindowLayoutControl()
        let (registry, id) = try await bound(control)
        let payload = try await registry.invoke(WindowLayoutCapability.name, method: "actions", arguments: .null, from: id)
        guard case .array(let actions)? = payload["actions"] else { return XCTFail("no actions") }
        XCTAssertEqual(actions.count, WindowSnapAction.allCases.count)
        XCTAssertEqual(Set(actions.compactMap { $0["id"]?.stringValue }), Set(WindowSnapAction.allCases.map(\.rawValue)))
        for action in actions {
            for key in ["title", "shortTitle", "symbol", "group"] {
                XCTAssertFalse(action[key]?.stringValue?.isEmpty ?? true, "\(String(describing: action["id"])) \(key)")
            }
        }
        // The two display moves need different glyphs on buttons.
        let next = actions.first { $0["id"] == .string("nextDisplay") }?["symbol"]
        let previous = actions.first { $0["id"] == .string("previousDisplay") }?["symbol"]
        XCTAssertNotEqual(next, previous)
    }

    func testConfigureSnapsTheGapToAnOffer() async throws {
        let control = FakeWindowLayoutControl()
        let (registry, id) = try await bound(control)
        let status = try await registry.invoke(WindowLayoutCapability.name, method: "configure",
                                               arguments: .object(["gap": .number(9.4)]), from: id, userInitiated: true)
        XCTAssertEqual(control.gap, 8)
        XCTAssertEqual(status["gap"], .number(8))
        XCTAssertEqual(WindowLayoutCapability.nearestGap(100), 12)
        XCTAssertEqual(WindowLayoutCapability.nearestGap(-5), 0)
        do {
            _ = try await registry.invoke(WindowLayoutCapability.name, method: "configure", arguments: .object([:]), from: id, userInitiated: true)
            XCTFail("configure needs a gap")
        } catch is OfficialStatusCapabilityError {}
    }

    func testRequestAccessExplainsOnlyWhenAccessIsMissing() async throws {
        let control = FakeWindowLayoutControl()
        let (registry, id) = try await bound(control)
        _ = try await registry.invoke(WindowLayoutCapability.name, method: "requestAccess", arguments: .null, from: id, userInitiated: true)
        XCTAssertEqual(control.explanationCount, 0)
        control.isTrusted = false
        _ = try await registry.invoke(WindowLayoutCapability.name, method: "requestAccess", arguments: .null, from: id, userInitiated: true)
        XCTAssertEqual(control.explanationCount, 1)
    }

    func testTrackingFollowsTheDashboardAndReportsFrontmostChanges() async throws {
        let control = FakeWindowLayoutControl()
        let sink = CapturingSink()
        let capability = WindowLayoutCapability(control: control)
        capability.attach(events: sink)

        await capability.start()
        await capability.start()
        XCTAssertEqual(control.beginCount, 1, "starting twice tracks once")
        let handler = try XCTUnwrap(control.frontmostHandler)

        control.targetAppName = "Xcode"
        handler()
        let deadline = Date().addingTimeInterval(2)
        while sink.events.isEmpty, Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        let event = try XCTUnwrap(sink.events.first)
        XCTAssertEqual(event.capability, WindowLayoutCapability.name)
        XCTAssertEqual(event.event, "changed")
        XCTAssertEqual(event.payload["targetApp"], .string("Xcode"))

        await capability.stop()
        await capability.stop()
        XCTAssertEqual(control.endCount, 1)
        XCTAssertNil(control.frontmostHandler)
        XCTAssertTrue(WindowLayoutCapability.runsOnlyWhileDashboardVisible)
    }

    func testHidingTheDashboardStopsTracking() async throws {
        let control = FakeWindowLayoutControl()
        let (registry, _) = try await bound(control)
        XCTAssertEqual(control.beginCount, 1)
        await registry.setActive(false)
        XCTAssertEqual(control.endCount, 1)
        await registry.setActive(true)
        XCTAssertEqual(control.beginCount, 2)
    }

    func testPermissionCategoryIsAccessibility() {
        XCTAssertEqual(WindowLayoutCapability.permission, .accessibility)
    }
}
