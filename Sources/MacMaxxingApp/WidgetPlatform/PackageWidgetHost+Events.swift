import Foundation
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime

/// Capability events waiting for one instance's script. One latest-wins slot per
/// (capability, event) and at most one delivery in flight, so a slow handler never builds a
/// backlog and user actions only ever wait for the single event being handled.
struct PackageEventQueue {
    struct Key: Hashable {
        let capability: String
        let event: String
    }

    private(set) var pending: [Key: JSONValue] = [:]
    private var order: [Key] = []
    var inFlight = false

    var pendingCount: Int { pending.count }

    mutating func store(_ payload: JSONValue, for key: Key) {
        if pending.updateValue(payload, forKey: key) == nil { order.append(key) }
    }

    /// The oldest waiting event with its latest payload.
    mutating func next() -> (Key, JSONValue)? {
        guard !order.isEmpty else { return nil }
        let key = order.removeFirst()
        guard let payload = pending.removeValue(forKey: key) else { return nil }
        return (key, payload)
    }
}

/// Capability events and content handles for running package instances.
extension PackageWidgetHost {
    /// Routes coalesced capability events from the registry to the instance's script.
    func connectCapabilityEvents() {
        registry.setEventHandler { [weak self] instance, capability, event, payload in
            // The main queue keeps the coalescer's delivery order (a Task per event would not).
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.deliverEvent(capability: capability, event: event, payload: payload, to: instance)
                }
            }
        }
    }

    /// Delivers now when nothing is in flight for the instance; otherwise the event replaces the
    /// waiting payload of the same (capability, event). Events for stopped instances are dropped.
    func deliverEvent(capability: String, event: String, payload: JSONValue, to id: WidgetInstanceID) {
        guard let instance = instances[id], instance.runtime != nil else { return }
        let key = PackageEventQueue.Key(capability: capability, event: event)
        if instance.events.inFlight {
            instance.events.store(payload, for: key)
        } else {
            dispatchEvent(key, payload: payload, to: id, instance: instance)
        }
    }

    /// Events waiting (not in flight) for the instance (tests and diagnostics).
    func pendingEventCount(for id: WidgetInstanceID) -> Int {
        instances[id]?.events.pendingCount ?? 0
    }

    private func dispatchEvent(_ key: PackageEventQueue.Key, payload: JSONValue, to id: WidgetInstanceID, instance: Instance) {
        guard let runtime = instance.runtime else { return }
        instance.events.inFlight = true
        let step = enqueue(id) {
            await runtime.deliverEvent(capability: key.capability, event: key.event, payload: payload)
        }
        Task { @MainActor [weak self] in
            await step.value
            guard let self, self.instances[id] === instance else { return }
            instance.events.inFlight = false
            if let (next, nextPayload) = instance.events.next() {
                self.dispatchEvent(next, payload: nextPayload, to: id, instance: instance)
            }
        }
    }

    /// The content resolver an instance's views get: only handles the instance owns or that a
    /// capability it declares registered.
    func contentResolver(for id: WidgetInstanceID) -> any WidgetContentResolving {
        let capabilities = Set(instances[id]?.envelope.manifest.capabilities.map(\.name) ?? [])
        return content.resolver(for: id, capabilities: capabilities)
    }

    /// A stopped instance's content handles stop resolving.
    func instanceStopped(_ id: WidgetInstanceID) {
        content.revoke(owner: .instance(id))
    }
}
