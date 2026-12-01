import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
private final class FakeCameraControl: CameraStudioControlling {
    var authorization: CameraAuthorization = .notDetermined
    var isRecording = false
    private(set) var requestCount = 0
    private(set) var openCount = 0
    private(set) var recordCount = 0
    private(set) var settingsCount = 0

    func requestAccess() async { requestCount += 1 }
    func openPrivacySettings() { settingsCount += 1 }
    func openStudio() { openCount += 1 }
    func startRecording() { recordCount += 1 }
}

@MainActor
private final class FakeTeleprompterControl: TeleprompterControlling {
    var status = TeleprompterStatus(wordCount: 0, preview: "", running: false, finished: false)
    private(set) var calls: [String] = []

    func openEditor() { calls.append("openEditor") }
    func start() { calls.append("start") }
    func stop() { calls.append("stop") }
}

/// The Camera and Teleprompter capabilities: the windows stay in the host, the capabilities
/// only report state and run the user's open/start actions.
@MainActor
final class WindowCapabilityTests: LocalizedTestCase {
    private static let packageID = WidgetPackageID(rawValue: "app.macmaxxing.camera")

    private func instance() -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!, widget: .package(Self.packageID))
    }

    private func grant(_ names: String...) -> WidgetPackageGrant {
        WidgetPackageGrant(packageID: Self.packageID, version: "2.0.0", capabilities: Set(names), networkHosts: [], grantedAt: Date())
    }

    private func bound(_ capability: some WidgetCapability, name: String) async throws -> (WidgetCapabilityRegistry, WidgetInstanceID) {
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let id = instance()
        await registry.bind(id, declared: [WidgetCapabilityRequirement(name: name, version: 1)], grant: grant(name))
        try await registry.acquire(name, for: id)
        return (registry, id)
    }

    func testOpenStudioFromTimerIsRejected() async throws {
        let control = FakeCameraControl()
        let (registry, id) = try await bound(CameraStudioCapability(control: control), name: CameraStudioCapability.name)

        for method in ["openStudio", "startRecording", "requestAccess", "openPrivacySettings"] {
            do {
                _ = try await registry.invoke(CameraStudioCapability.name, method: method, arguments: .null, from: id)
                XCTFail("\(method) must need a user action")
            } catch let error as WidgetCapabilityError {
                XCTAssertEqual(error, .requiresUserAction, method)
            }
        }
        XCTAssertEqual(control.openCount, 0)
        XCTAssertEqual(control.recordCount, 0)
        XCTAssertEqual(control.requestCount, 0)
        XCTAssertEqual(control.settingsCount, 0)

        _ = try await registry.invoke(CameraStudioCapability.name, method: "openStudio", arguments: .null, from: id, userInitiated: true)
        XCTAssertEqual(control.openCount, 1)

        _ = try await registry.invoke(CameraStudioCapability.name, method: "openPrivacySettings", arguments: .null, from: id, userInitiated: true)
        XCTAssertEqual(control.settingsCount, 1)
    }

    func testStatusReportsPermissionWithoutPrompting() async throws {
        let control = FakeCameraControl()
        let (registry, id) = try await bound(CameraStudioCapability(control: control), name: CameraStudioCapability.name)

        for (authorization, expected) in [(CameraAuthorization.notDetermined, "notDetermined"), (.authorized, "authorized"), (.denied, "denied")] {
            control.authorization = authorization
            let status = try await registry.invoke(CameraStudioCapability.name, method: "status", arguments: .null, from: id)
            XCTAssertEqual(status["permission"], .string(expected))
            XCTAssertEqual(status["recording"], .bool(false))
        }
        XCTAssertEqual(control.requestCount, 0, "reading the status never asks for access")

        control.isRecording = true
        let recording = try await registry.invoke(CameraStudioCapability.name, method: "status", arguments: .null, from: id)
        XCTAssertEqual(recording["recording"], .bool(true))
    }

    func testTeleprompterActionsNeedAUserAction() async throws {
        let control = FakeTeleprompterControl()
        let (registry, id) = try await bound(TeleprompterCapability(control: control), name: TeleprompterCapability.name)

        for method in ["openEditor", "start", "stop"] {
            do {
                _ = try await registry.invoke(TeleprompterCapability.name, method: method, arguments: .null, from: id)
                XCTFail("\(method) must need a user action")
            } catch let error as WidgetCapabilityError {
                XCTAssertEqual(error, .requiresUserAction, method)
            }
        }
        XCTAssertTrue(control.calls.isEmpty)
        _ = try await registry.invoke(TeleprompterCapability.name, method: "start", arguments: .null, from: id, userInitiated: true)
        XCTAssertEqual(control.calls, ["start"])
    }

    func testTeleprompterStatusReflectsWindowSnapshot() async throws {
        let suite = "window-capability-\(UUID())"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = TeleprompterWindowController(defaults: defaults)
        controller.model.script = "bir iki üç dört"
        let capability = TeleprompterCapability(control: LiveTeleprompterControl(controller: { controller }, openEditor: {}))

        let ready = try await capability.invoke(method: "status", arguments: .null)
        XCTAssertEqual(ready["wordCount"], .number(4))
        XCTAssertEqual(ready["preview"], .string("bir iki üç dört"))
        XCTAssertEqual(ready["running"], .bool(false))
        XCTAssertEqual(ready["finished"], .bool(false))

        controller.model.isRunning = true
        let running = try await capability.invoke(method: "status", arguments: .null)
        XCTAssertEqual(running["running"], .bool(true))

        controller.model.isRunning = false
        controller.model.isFinished = true
        let finished = try await capability.invoke(method: "status", arguments: .null)
        XCTAssertEqual(finished["finished"], .bool(true))
    }
}
