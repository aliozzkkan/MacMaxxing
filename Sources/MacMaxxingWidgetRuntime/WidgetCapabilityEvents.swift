import Foundation
import MacMaxxingCore
import os

/// Where a capability reports that its data changed (for example a new clipboard item or a
/// media track change). `emit` never blocks: delivery to scripts is asynchronous and coalesced.
public protocol WidgetCapabilityEventSink: Sendable {
    func emit(_ capability: String, event: String, payload: JSONValue)
}

/// Fans capability events out to the instances that acquired the capability, coalesced per
/// (instance, capability, event): the latest payload wins and each key is delivered at most once
/// per `interval`. The first event of a quiet key goes out at once; later ones wait for the
/// interval to pass and then deliver only the newest payload.
///
/// Lock-protected so `emit` can be called synchronously from any thread; the registry keeps the
/// consumer list here in step with its own bookkeeping.
final class WidgetCapabilityEventCoalescer: WidgetCapabilityEventSink, @unchecked Sendable {
    typealias Handler = @Sendable (WidgetInstanceID, String, String, JSONValue) -> Void

    private struct Key: Hashable {
        let instance: WidgetInstanceID
        let capability: String
        let event: String
    }

    private struct Slot {
        var lastDelivery: Date?
        var pending: JSONValue?
        var flushScheduled = false
    }

    private struct State {
        var handler: Handler?
        var consumers: [String: Set<WidgetInstanceID>] = [:]
        var slots: [Key: Slot] = [:]
        /// Capabilities whose events widgets do not see right now (dashboard hidden).
        var paused: Set<String> = []
    }

    static let defaultInterval: TimeInterval = 0.25

    private let interval: TimeInterval
    private let queue = DispatchQueue(label: "widget-capability-events", qos: .utility)
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(interval: TimeInterval = WidgetCapabilityEventCoalescer.defaultInterval) {
        self.interval = interval
    }

    func setHandler(_ handler: @escaping Handler) {
        state.withLock { $0.handler = handler }
    }

    /// The instances currently consuming `capability`. Slots of instances that left are dropped,
    /// so a pending event never reaches an instance that released the capability.
    func setConsumers(_ instances: Set<WidgetInstanceID>, for capability: String) {
        state.withLock { state in
            state.consumers[capability] = instances.isEmpty ? nil : instances
            state.slots = state.slots.filter { $0.key.capability != capability || instances.contains($0.key.instance) }
        }
    }

    /// Events of paused capabilities are dropped (scripts refresh on `onVisible`), and so are
    /// payloads still waiting for their interval.
    func setPaused(_ capabilities: Set<String>) {
        state.withLock { state in
            state.paused = capabilities
            state.slots = state.slots.filter { !capabilities.contains($0.key.capability) }
        }
    }

    func emit(_ capability: String, event: String, payload: JSONValue) {
        let now = Date()
        let (immediate, scheduled) = state.withLock { state -> ([(Key, Handler)], [(Key, TimeInterval)]) in
            var immediate: [(Key, Handler)] = []
            var scheduled: [(Key, TimeInterval)] = []
            guard let handler = state.handler, !state.paused.contains(capability),
                  let instances = state.consumers[capability] else { return ([], []) }
            for instance in instances {
                let key = Key(instance: instance, capability: capability, event: event)
                var slot = state.slots[key] ?? Slot()
                if let last = slot.lastDelivery, now.timeIntervalSince(last) < interval {
                    slot.pending = payload
                    if !slot.flushScheduled {
                        slot.flushScheduled = true
                        scheduled.append((key, interval - now.timeIntervalSince(last)))
                    }
                } else {
                    slot.lastDelivery = now
                    slot.pending = nil
                    immediate.append((key, handler))
                }
                state.slots[key] = slot
            }
            return (immediate, scheduled)
        }
        for (key, handler) in immediate {
            queue.async { handler(key.instance, key.capability, key.event, payload) }
        }
        for (key, delay) in scheduled {
            queue.asyncAfter(deadline: .now() + max(0, delay)) { [weak self] in self?.flush(key) }
        }
    }

    private func flush(_ key: Key) {
        let delivery: (Handler, JSONValue)? = state.withLock { state in
            guard var slot = state.slots[key] else { return nil }
            slot.flushScheduled = false
            defer { state.slots[key] = slot }
            guard let payload = slot.pending, let handler = state.handler else { return nil }
            slot.pending = nil
            slot.lastDelivery = Date()
            return (handler, payload)
        }
        if let (handler, payload) = delivery {
            handler(key.instance, key.capability, key.event, payload)
        }
    }
}
