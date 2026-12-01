import Foundation

/// Bir widget veri kaynağının başarısızlığını diğer widgetlardan ayırır.
public struct WidgetRefreshOutcome<Value: Sendable>: Sendable {
    public enum Source: Sendable, Equatable {
        case fresh
        case retainedAfterFailure
    }

    public let value: Value
    public let source: Source

    public init(value: Value, source: Source) {
        self.value = value
        self.source = source
    }
}

public enum WidgetRefreshBoundary {
    public static func read<Value: Sendable>(
        previous: Value,
        enabled: Bool,
        timeoutSeconds: Double,
        sourceID: String? = nil,
        operation: @Sendable @escaping () throws -> Value
    ) async -> WidgetRefreshOutcome<Value> {
        guard enabled else {
            return WidgetRefreshOutcome(value: previous, source: .fresh)
        }

        return await read(
            previous: previous,
            timeoutSeconds: timeoutSeconds,
            sourceID: sourceID,
            operation: operation
        )
    }

    public static func read<Value: Sendable>(
        previous: Value,
        timeoutSeconds: Double,
        sourceID: String? = nil,
        operation: @Sendable @escaping () throws -> Value
    ) async -> WidgetRefreshOutcome<Value> {
        precondition(timeoutSeconds > 0, "Widget timeout sifirdan buyuk olmali")
        let gate = WidgetRefreshContinuationGate<Value>()
        let work: Task<WidgetRefreshAnyValue, Error>
        if let sourceID {
            work = await WidgetRefreshWorkRegistry.shared.acquire(
                key: sourceID + ":" + String(reflecting: Value.self), operation: operation)
        } else {
            work = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let value = try operation()
                try Task.checkCancellation()
                return WidgetRefreshAnyValue(value)
            }
        }

        return await withCheckedContinuation { continuation in
            Task.detached(priority: .userInitiated) {
                let outcome: WidgetRefreshOutcome<Value>
                do {
                    let result = try await work.value
                    if let value = result.value as? Value {
                        outcome = WidgetRefreshOutcome(value: value, source: .fresh)
                    } else {
                        outcome = WidgetRefreshOutcome(value: previous, source: .retainedAfterFailure)
                    }
                } catch {
                    outcome = WidgetRefreshOutcome(value: previous, source: .retainedAfterFailure)
                }
                if await gate.claim() {
                    continuation.resume(returning: outcome)
                }
            }

            Task.detached(priority: .utility) {
                try? await Task.sleep(for: .seconds(timeoutSeconds))
                if await gate.claim() {
                    work.cancel()
                    continuation.resume(returning: WidgetRefreshOutcome(
                        value: previous,
                        source: .retainedAfterFailure
                    ))
                }
            }
        }
    }

    public static func read<Value: Sendable>(
        previous: Value,
        operation: @Sendable @escaping () throws -> Value
    ) async -> WidgetRefreshOutcome<Value> {
        await Task.detached(priority: .userInitiated) {
            do {
                return WidgetRefreshOutcome(value: try operation(), source: .fresh)
            } catch {
                return WidgetRefreshOutcome(value: previous, source: .retainedAfterFailure)
            }
        }.value
    }

    public static func read<Value: Sendable>(
        previous: Value,
        operation: @Sendable @escaping () async throws -> Value
    ) async -> WidgetRefreshOutcome<Value> {
        do {
            return WidgetRefreshOutcome(value: try await operation(), source: .fresh)
        } catch {
            return WidgetRefreshOutcome(value: previous, source: .retainedAfterFailure)
        }
    }
}

private struct WidgetRefreshAnyValue: @unchecked Sendable {
    let value: Any
    init<Value: Sendable>(_ value: Value) { self.value = value }
}

/// A timed-out synchronous reader may still be finishing a system call. Keep
/// at most one such operation per source until it actually returns.
private actor WidgetRefreshWorkRegistry {
    static let shared = WidgetRefreshWorkRegistry()
    private struct Entry { let ticket: UUID; let task: Task<WidgetRefreshAnyValue, Error> }
    private var entries: [String: Entry] = [:]

    func acquire<Value: Sendable>(key: String, operation: @escaping @Sendable () throws -> Value) -> Task<WidgetRefreshAnyValue, Error> {
        if let entry = entries[key] { return entry.task }
        let ticket = UUID()
        let task = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let value = try operation()
            try Task.checkCancellation()
            return WidgetRefreshAnyValue(value)
        }
        entries[key] = Entry(ticket: ticket, task: task)
        Task {
            _ = await task.result
            if entries[key]?.ticket == ticket { entries.removeValue(forKey: key) }
        }
        return task
    }
}

private actor WidgetRefreshContinuationGate<Value: Sendable> {
    private var isClaimed = false

    func claim() -> Bool {
        guard !isClaimed else { return false }
        isClaimed = true
        return true
    }
}
