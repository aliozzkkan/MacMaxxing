import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// Runs one child process. Capabilities take this protocol so tests never start a real process.
/// `nil` means the command could not run, timed out or exited non-zero.
protocol ProcessRunning: Sendable {
    func run(_ executablePath: String, arguments: [String], timeout: TimeInterval) async -> String?
}

struct SystemProcessRunner: ProcessRunning {
    func run(_ executablePath: String, arguments: [String], timeout: TimeInterval) async -> String? {
        await Task.detached(priority: .utility) {
            ProcessCommandRunner.run(executablePath: executablePath, arguments: arguments, timeoutSeconds: timeout)
        }.value
    }
}

/// Opens a URL in the user's default app. Tests record the URLs instead.
protocol ExternalURLOpening: Sendable {
    @discardableResult func open(_ url: URL) async -> Bool
}

struct WorkspaceURLOpener: ExternalURLOpening {
    func open(_ url: URL) async -> Bool {
        await MainActor.run { NSWorkspace.shared.open(url) }
    }
}

enum OfficialStatusCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)
    case unknownItem

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let detail): return detail
        case .unknownItem: return "Unknown item id"
        }
    }
}

enum OfficialStatusJSON {
    /// An integer argument clamped to `range`; a missing value takes `default`, a non-number throws.
    static func clampedInteger(
        _ arguments: JSONValue, key: String, default defaultValue: Int, range: ClosedRange<Int>
    ) throws -> Int {
        guard let value = arguments[key], value != .null else { return defaultValue }
        guard case .number(let number) = value, number.isFinite else {
            throw OfficialStatusCapabilityError.invalidArguments("\(key) must be a number")
        }
        let rounded = Int(max(min(number.rounded(), Double(range.upperBound)), Double(range.lowerBound)))
        return rounded
    }

    static func bool(_ arguments: JSONValue, key: String, default defaultValue: Bool) throws -> Bool {
        guard let value = arguments[key], value != .null else { return defaultValue }
        guard case .bool(let flag) = value else {
            throw OfficialStatusCapabilityError.invalidArguments("\(key) must be true or false")
        }
        return flag
    }

    static func requiredString(_ arguments: JSONValue, key: String) throws -> String {
        guard let text = arguments[key]?.stringValue, !text.isEmpty else {
            throw OfficialStatusCapabilityError.invalidArguments("\(key) must be a non-empty string")
        }
        return text
    }

    static func number(_ date: Date) -> JSONValue { .number(date.timeIntervalSince1970.rounded()) }
}

/// Where a capability event stream is paused or resumed: a one-slot mutable holder.
final class EventSinkHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var sink: (any WidgetCapabilityEventSink)?

    func set(_ sink: any WidgetCapabilityEventSink) { lock.withLock { self.sink = sink } }
    func emit(_ capability: String, event: String, payload: JSONValue) {
        let current = lock.withLock { sink }
        current?.emit(capability, event: event, payload: payload)
    }
}
