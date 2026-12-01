import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// Holds the event sink the registry hands a capability in `attach(events:)`, so host code
/// (window controllers, services) can report changes from any thread.
final class CapabilityEventRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var sink: (any WidgetCapabilityEventSink)?

    func attach(_ sink: any WidgetCapabilityEventSink) {
        lock.withLock { self.sink = sink }
    }

    func emit(_ capability: String, _ event: String, _ payload: JSONValue) {
        let sink = lock.withLock { self.sink }
        sink?.emit(capability, event: event, payload: payload)
    }
}
