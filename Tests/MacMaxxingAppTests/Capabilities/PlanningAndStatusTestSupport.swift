import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// Records the URLs a capability asked to open.
final class RecordingURLOpener: ExternalURLOpening, @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []

    var opened: [URL] { lock.withLock { urls } }

    func open(_ url: URL) async -> Bool {
        lock.withLock { urls.append(url) }
        return true
    }
}

/// A scripted process runner: no test starts a real process.
final class ScriptedProcessRunner: ProcessRunning, @unchecked Sendable {
    typealias Handler = @Sendable (_ executable: String, _ arguments: [String]) -> String?

    private let lock = NSLock()
    private var handler: Handler
    private var recorded: [[String]] = []

    init(_ handler: @escaping Handler) {
        self.handler = handler
    }

    var calls: [[String]] { lock.withLock { recorded } }

    func replace(_ handler: @escaping Handler) {
        lock.withLock { self.handler = handler }
    }

    func run(_ executablePath: String, arguments: [String], timeout: TimeInterval) async -> String? {
        let current = lock.withLock { () -> Handler in
            recorded.append([executablePath] + arguments)
            return handler
        }
        return current(executablePath, arguments)
    }
}

/// Collects capability events.
final class RecordingCapabilityEventSink: WidgetCapabilityEventSink, @unchecked Sendable {
    struct Event: Equatable {
        let capability: String
        let event: String
        let payload: JSONValue
    }

    private let lock = NSLock()
    private var recorded: [Event] = []

    var events: [Event] { lock.withLock { recorded } }

    func emit(_ capability: String, event: String, payload: JSONValue) {
        lock.withLock { recorded.append(Event(capability: capability, event: event, payload: payload)) }
    }
}

/// One placed instance bound to a registry the way the package host does it.
struct StatusCapabilityHarness {
    let registry = WidgetCapabilityRegistry()
    let instance: WidgetInstanceID
    let packageID: WidgetPackageID

    init(capability: any WidgetCapability, packageID: String) async throws {
        self.packageID = WidgetPackageID(rawValue: packageID)
        instance = WidgetInstanceID(pageID: UUID(), widget: .package(self.packageID))
        let name = type(of: capability).name
        await registry.register(capability)
        let grant = WidgetPackageGrant(
            packageID: self.packageID, version: "2.0.0", capabilities: [name], networkHosts: [], grantedAt: Date()
        )
        await registry.bind(instance, declared: [WidgetCapabilityRequirement(name: name, version: 1)], grant: grant)
        try await registry.acquire(name, for: instance)
    }

    func call(
        _ name: String, _ method: String, _ arguments: JSONValue = .object([:]), userInitiated: Bool = false
    ) async throws -> JSONValue {
        try await registry.invoke(name, method: method, arguments: arguments, from: instance, userInitiated: userInitiated)
    }

    /// Asserts that a call from a timer (no user action) is refused.
    func assertTimerCallIsRejected(
        _ name: String, _ method: String, _ arguments: JSONValue = .object([:]),
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        do {
            _ = try await call(name, method, arguments)
            XCTFail("\(name).\(method) ran without a user action", file: file, line: line)
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .requiresUserAction, file: file, line: line)
        } catch {
            XCTFail("unexpected error \(error)", file: file, line: line)
        }
    }
}

/// Polls `condition` for up to `seconds`.
func pollUntilTrue(_ seconds: TimeInterval = 3, _ condition: @Sendable () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
    return condition()
}
