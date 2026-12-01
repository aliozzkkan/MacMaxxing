import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
private final class FakeRecorderControl: ScreenRecorderControlling {
    var state: ScreenRecorderState = .idle
    var lastFile: URL?
    var targetSummary = ""
    var countdownRemaining = 0
    var isSupported = true
    var unsupportedNote = "Ekran kaydı için macOS 15 gerekir"
    var options = ScreenRecordingOptions()
    var defaultTarget = "display"
    var files: [ScreenRecordingFile] = []
    var recordingStart: Date?
    private(set) var started: [ScreenRecordingTarget] = []
    private(set) var stopCount = 0
    private(set) var cancelCount = 0
    private(set) var opened: [URL] = []
    private(set) var revealed: [URL] = []
    private(set) var shelved: [URL] = []
    private(set) var handler: (@MainActor () -> Void)?

    func elapsed(at date: Date) -> TimeInterval {
        guard case .recording(let startedAt) = state else { return 0 }
        return max(0, date.timeIntervalSince(startedAt))
    }

    func start(_ target: ScreenRecordingTarget) { started.append(target) }
    func stop() { stopCount += 1 }
    func cancel() { cancelCount += 1 }
    func recordings(limit: Int) -> [ScreenRecordingFile] { Array(files.sorted { $0.date > $1.date }.prefix(limit)) }
    func details(of url: URL) async -> ScreenRecordingFile? { files.first { $0.url == url } }
    func open(_ url: URL) { opened.append(url) }
    func reveal(_ url: URL) { revealed.append(url) }
    func addToShelf(_ url: URL) { shelved.append(url) }

    func observe(_ handler: @escaping @MainActor () -> Void) -> AnyObject {
        self.handler = handler
        return NSObject()
    }

    func fire() { handler?() }
}

private final class RecordingSink: WidgetCapabilityEventSink, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [JSONValue] = []
    var payloads: [JSONValue] { lock.withLock { stored } }

    func emit(_ capability: String, event: String, payload: JSONValue) {
        guard capability == ScreenRecorderCapability.name, event == "changed" else { return }
        lock.withLock { stored.append(payload) }
    }
}

/// The `screen.recorder` capability with a fake recorder: no test starts a real recording.
@MainActor
final class ScreenRecorderCapabilityTests: LocalizedTestCase {
    private static let packageID = WidgetPackageID(rawValue: "app.macmaxxing.screen-recorder")
    private nonisolated static let noon = Date(timeIntervalSince1970: 1_800_000_000)

    private func instance() -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(uuidString: "00000000-0000-0000-0000-0000000000E1")!, widget: .package(Self.packageID))
    }

    private func file(_ name: String, age: TimeInterval = 5, bytes: Int64 = 4_000_000, duration: TimeInterval? = 83) -> ScreenRecordingFile {
        ScreenRecordingFile(url: URL(fileURLWithPath: "/tmp/macmaxxing-test/\(name).mov"),
                            date: Self.noon.addingTimeInterval(-age), bytes: bytes, duration: duration)
    }

    private func make(_ control: FakeRecorderControl, tick: TimeInterval = 1) -> ScreenRecorderCapability {
        ScreenRecorderCapability(control: control, tickInterval: tick, now: { Self.noon })
    }

    private func bound(_ capability: ScreenRecorderCapability) async throws -> (WidgetCapabilityRegistry, WidgetInstanceID) {
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let id = instance()
        let grant = WidgetPackageGrant(packageID: Self.packageID, version: "1.0.0", capabilities: [ScreenRecorderCapability.name],
                                       networkHosts: [], grantedAt: Date())
        await registry.bind(id, declared: [WidgetCapabilityRequirement(name: ScreenRecorderCapability.name, version: 1)], grant: grant)
        try await registry.acquire(ScreenRecorderCapability.name, for: id)
        return (registry, id)
    }

    private func call(_ capability: ScreenRecorderCapability, _ method: String, _ arguments: JSONValue = .null) async throws -> JSONValue {
        try await capability.invoke(method: method, arguments: arguments)
    }

    func testEveryActionNeedsAUserActionButReadingDoesNot() async throws {
        let control = FakeRecorderControl()
        control.lastFile = file("a").url
        let (registry, id) = try await bound(make(control))
        for method in ["start", "stop", "cancel", "dismissResult", "revealLast", "openLast", "addLastToShelf", "configure"] {
            do {
                _ = try await registry.invoke(ScreenRecorderCapability.name, method: method, arguments: .object([:]), from: id)
                XCTFail("\(method) must need a user action")
            } catch let error as WidgetCapabilityError {
                XCTAssertEqual(error, .requiresUserAction, method)
            }
        }
        XCTAssertTrue(control.started.isEmpty)
        XCTAssertEqual(control.stopCount + control.cancelCount, 0)
        XCTAssertTrue(control.opened.isEmpty && control.revealed.isEmpty && control.shelved.isEmpty)
        for method in ["status", "recent"] {
            _ = try await registry.invoke(ScreenRecorderCapability.name, method: method, arguments: .null, from: id)
        }
        XCTAssertEqual(ScreenRecorderCapability.permission, .screenRecording)
    }

    func testStartMapsTargetsAndFallsBackToTheDefault() async throws {
        let control = FakeRecorderControl()
        let capability = make(control)
        for (name, expected) in [("display", ScreenRecordingTarget.display(nil)), ("window", .window), ("area", .area)] {
            _ = try await call(capability, "start", .object(["target": .string(name)]))
            XCTAssertEqual(control.started.last, expected, name)
        }
        control.defaultTarget = "area"
        _ = try await call(capability, "start", .object([:]))
        XCTAssertEqual(control.started.last, .area)
        let count = control.started.count
        do {
            _ = try await call(capability, "start", .object(["target": .string("camera")]))
            XCTFail("unknown target must be rejected")
        } catch is OfficialStatusCapabilityError {}
        XCTAssertEqual(control.started.count, count)
    }

    func testUnsupportedMacOSNeverStartsAndReportsTheRequirement() async throws {
        let control = FakeRecorderControl()
        control.isSupported = false
        let capability = make(control)
        let status = try await call(capability, "start", .object(["target": .string("display")]))
        XCTAssertTrue(control.started.isEmpty)
        XCTAssertEqual(status["supported"], .bool(false))
        XCTAssertEqual(status["state"], .string("unavailable"))
        XCTAssertEqual(status["note"], .string("Ekran kaydı için macOS 15 gerekir"))
    }

    func testStatusFollowsTheRecorderStates() async throws {
        let control = FakeRecorderControl()
        let capability = make(control)

        var status = try await call(capability, "status")
        XCTAssertEqual(status["state"], .string("idle"))
        XCTAssertEqual(status["startedAt"], .null)
        XCTAssertEqual(status["last"], .null)

        control.state = .preparing
        control.countdownRemaining = 2
        control.targetSummary = "Tüm ekran"
        status = try await call(capability, "status")
        XCTAssertEqual(status["state"], .string("preparing"))
        XCTAssertEqual(status["countdown"], .number(2))
        XCTAssertEqual(status["target"], .string("Tüm ekran"))

        control.state = .recording(startedAt: Self.noon.addingTimeInterval(-754))
        status = try await call(capability, "status")
        XCTAssertEqual(status["state"], .string("recording"))
        XCTAssertEqual(status["elapsedSeconds"], .number(754))
        XCTAssertEqual(status["elapsedText"], .string("12:34"))
        XCTAssertEqual(status["startedAt"], .number(Self.noon.timeIntervalSince1970 - 754))

        control.state = .finishing
        status = try await call(capability, "status")
        XCTAssertEqual(status["state"], .string("finishing"))

        control.state = .failed("Ekran kaydı izni verilmemiş.")
        status = try await call(capability, "status")
        XCTAssertEqual(status["state"], .string("failed"))
        XCTAssertEqual(status["error"], .string("Ekran kaydı izni verilmemiş."))
    }

    func testStatusReportsOptionsAndTheLastRecording() async throws {
        let control = FakeRecorderControl()
        let recording = file("Ekran Kaydı 2026-11-05", bytes: 4_500_000, duration: 83)
        control.files = [recording]
        control.lastFile = recording.url
        control.state = .finished(recording.url)
        control.options.systemAudio = true
        let status = try await call(make(control), "status")
        XCTAssertEqual(status["state"], .string("finished"))
        XCTAssertEqual(status["options"]?["systemAudio"], .bool(true))
        XCTAssertEqual(status["options"]?["microphone"], .bool(false))
        XCTAssertEqual(status["options"]?["countdown"], .bool(true))
        XCTAssertEqual(status["last"]?["name"], .string("Ekran Kaydı 2026-11-05"))
        XCTAssertEqual(status["last"]?["fileName"], .string("Ekran Kaydı 2026-11-05.mov"))
        XCTAssertEqual(status["last"]?["durationText"], .string("1:23"))
        XCTAssertEqual(status["last"]?["bytes"], .number(4_500_000))
        XCTAssertFalse(status["last"]?["sizeText"]?.stringValue?.isEmpty ?? true)
    }

    func testFinishedResultFadesAfterAWhileAndCanBeDismissed() async throws {
        let control = FakeRecorderControl()
        let fresh = file("fresh", age: 10)
        control.files = [fresh]
        control.lastFile = fresh.url
        control.state = .finished(fresh.url)
        let capability = make(control)
        var status = try await call(capability, "status")
        XCTAssertEqual(status["state"], .string("finished"))

        status = try await call(capability, "dismissResult")
        XCTAssertEqual(status["state"], .string("idle"))
        XCTAssertNotEqual(status["last"], .null, "the last recording is still known")

        // A new recording is not covered by the old dismissal.
        let second = file("second", age: 2)
        control.files.append(second)
        control.lastFile = second.url
        control.state = .finished(second.url)
        status = try await call(capability, "status")
        XCTAssertEqual(status["state"], .string("finished"))

        let old = file("old", age: ScreenRecorderCapability.finishedWindow + 5)
        control.files = [old]
        control.lastFile = old.url
        control.state = .finished(old.url)
        status = try await make(control).invoke(method: "status", arguments: .null)
        XCTAssertEqual(status["state"], .string("idle"))
    }

    func testConfigureWritesTheSharedOptionsAndTarget() async throws {
        let control = FakeRecorderControl()
        let capability = make(control)
        let status = try await call(capability, "configure", .object([
            "defaultTarget": .string("window"), "systemAudio": .bool(true), "microphone": .bool(true), "countdown": .bool(false)
        ]))
        XCTAssertEqual(control.defaultTarget, "window")
        XCTAssertTrue(control.options.systemAudio)
        XCTAssertTrue(control.options.microphone)
        XCTAssertFalse(control.options.countdown)
        XCTAssertTrue(control.options.showsCursor, "options the widget does not own stay as they were")
        XCTAssertEqual(status["defaultTarget"], .string("window"))
        XCTAssertEqual(status["options"]?["countdown"], .bool(false))
        do {
            _ = try await call(capability, "configure", .object(["defaultTarget": .string("camera")]))
            XCTFail("unknown target must be rejected")
        } catch is OfficialStatusCapabilityError {}
        XCTAssertEqual(control.defaultTarget, "window")
    }

    func testStopAndCancelReachTheRecorder() async throws {
        let control = FakeRecorderControl()
        let capability = make(control)
        _ = try await call(capability, "stop")
        _ = try await call(capability, "cancel")
        XCTAssertEqual(control.stopCount, 1)
        XCTAssertEqual(control.cancelCount, 1)
    }

    func testLastRecordingActionsUseTheLastOrANamedFile() async throws {
        let control = FakeRecorderControl()
        let latest = file("latest", age: 1)
        let older = file("older", age: 500)
        control.files = [latest, older]
        control.lastFile = latest.url
        let capability = make(control)

        _ = try await call(capability, "openLast")
        _ = try await call(capability, "revealLast")
        _ = try await call(capability, "addLastToShelf")
        XCTAssertEqual(control.opened, [latest.url])
        XCTAssertEqual(control.revealed, [latest.url])
        XCTAssertEqual(control.shelved, [latest.url])

        _ = try await call(capability, "openLast", .object(["name": .string("older.mov")]))
        XCTAssertEqual(control.opened.last, older.url)

        do {
            _ = try await call(capability, "openLast", .object(["name": .string("../../etc/passwd")]))
            XCTFail("only files of the recording folder can be named")
        } catch is OfficialStatusCapabilityError {}
        XCTAssertEqual(control.opened.count, 2)

        control.lastFile = nil
        control.files = []
        let nothing = try await call(capability, "openLast")
        XCTAssertEqual(nothing["ok"], .bool(false))
    }

    func testRecentListsNewestFirstWithinTheLimit() async throws {
        let control = FakeRecorderControl()
        control.files = (0..<8).map { file("rec \($0)", age: Double($0) * 100) }
        let capability = make(control)
        let payload = try await call(capability, "recent", .object(["limit": .number(3)]))
        guard case .array(let rows)? = payload["recordings"] else { return XCTFail("no list") }
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(rows.first?["id"], .string("rec 0.mov"))
        XCTAssertEqual(rows.first?["title"], .string("rec 0"))
        XCTAssertFalse(rows.first?["detail"]?.stringValue?.isEmpty ?? true)
        let all = try await call(capability, "recent")
        guard case .array(let defaults)? = all["recordings"] else { return XCTFail("no list") }
        XCTAssertEqual(defaults.count, 5)
    }

    func testStateChangesAreReportedAndTheTickRunsOnlyWhileRecording() async throws {
        let control = FakeRecorderControl()
        let sink = RecordingSink()
        let capability = make(control, tick: 0.02)
        capability.attach(events: sink)
        await capability.start()
        XCTAssertNotNil(control.handler)

        control.state = .preparing
        control.fire()
        try await waitUntil { sink.payloads.count >= 1 }
        XCTAssertEqual(sink.payloads.last?["state"], .string("preparing"))
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(sink.payloads.count, 1, "no tick before recording")

        control.state = .recording(startedAt: Self.noon.addingTimeInterval(-3))
        control.fire()
        try await waitUntil { sink.payloads.count >= 4 }
        XCTAssertEqual(sink.payloads.last?["state"], .string("recording"))

        control.state = .finishing
        control.fire()
        try await waitUntil { sink.payloads.last?["state"] == .string("finishing") }
        try await Task.sleep(for: .milliseconds(60))
        let settled = sink.payloads.count
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(sink.payloads.count, settled, "the tick stops with the recording")

        await capability.stop()
        control.state = .recording(startedAt: Self.noon)
        control.fire()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(sink.payloads.count, settled, "a stopped capability reports nothing")
    }

    private func waitUntil(_ condition: @escaping () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition(), "condition not met in time")
    }
}
