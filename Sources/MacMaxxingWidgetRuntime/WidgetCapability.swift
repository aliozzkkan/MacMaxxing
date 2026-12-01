import Foundation
import MacMaxxingCore

/// A host-provided service a widget package can use through `WidgetHostBridge`.
public protocol WidgetCapability: AnyObject, Sendable {
    static var name: String { get }
    static var version: Int { get }
    /// The consent category. `nil` means the capability needs no user grant.
    static var permission: WidgetPackageCapability? { get }
    /// True for capabilities that only serve what the dashboard shows (spec §5.4), such as
    /// sampling for a card: the registry stops them while the dashboard is hidden. Default false,
    /// so a capability that must keep working in the background (for example a clipboard monitor)
    /// is never paused by accident.
    static var runsOnlyWhileDashboardVisible: Bool { get }
    /// Methods that only run while a user action is handled (opening URLs, destructive changes).
    /// A call from a background timer is rejected with `.requiresUserAction`. Default: none.
    static var userActionMethods: Set<String> { get }

    /// Called once on `register`: where the capability reports changes as events. Default: ignored.
    func attach(events: any WidgetCapabilityEventSink)
    func start() async
    func stop() async
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue
    /// A call on behalf of one placed instance. Defaults to `invoke(method:arguments:)`;
    /// capabilities that keep per-instance choices (for example an opt-in) implement it.
    func invoke(method: String, arguments: JSONValue, from instance: WidgetInstanceID) async throws -> JSONValue
    /// The instance stopped using the capability (removed, or its package stopped). Default: nothing.
    func instanceReleased(_ instance: WidgetInstanceID) async
}

public extension WidgetCapability {
    static var runsOnlyWhileDashboardVisible: Bool { false }
    static var userActionMethods: Set<String> { [] }

    func attach(events: any WidgetCapabilityEventSink) {}

    func invoke(method: String, arguments: JSONValue, from instance: WidgetInstanceID) async throws -> JSONValue {
        try await invoke(method: method, arguments: arguments)
    }

    func instanceReleased(_ instance: WidgetInstanceID) async {}
}

public enum WidgetCapabilityError: Error, Equatable {
    case notDeclared(String)
    case notGranted(String)
    case unavailable(String)
    case unknownMethod(String)
    /// The method only runs while a user action is handled (see `userActionMethods`).
    case requiresUserAction
}

/// Registers capabilities, ref-counts their consumers and gates calls on the
/// package's declared capabilities and the user's grant.
///
/// Consumers are placed instances (bound, declared, granted) and host features (for example the
/// command palette reading clipboard history), so a capability keeps running for the host after
/// its last widget was removed. Capability events reach the instances that acquired it.
public actor WidgetCapabilityRegistry {
    private struct Binding {
        let declared: Set<String>
        let grant: WidgetPackageGrant?
    }

    private enum Consumer: Hashable {
        case instance(WidgetInstanceID)
        case hostFeature(String)
    }

    private var capabilities: [String: any WidgetCapability] = [:]
    private var bindings: [WidgetInstanceID: Binding] = [:]
    private var consumers: [String: Set<Consumer>] = [:]
    /// Capabilities whose `start()` has completed (and whose `stop()` has not begun).
    private var started: Set<String> = []
    /// False while the dashboard is hidden: dashboard-only capabilities stop for their instances.
    private var isActive = true
    /// The in-flight start/stop for a capability; transitions never overlap.
    private var transitions: [String: Task<Void, Never>] = [:]
    private let events: WidgetCapabilityEventCoalescer

    public init() {
        events = WidgetCapabilityEventCoalescer()
    }

    init(eventInterval: TimeInterval) {
        events = WidgetCapabilityEventCoalescer(interval: eventInterval)
    }

    /// Registering a second, different object under an existing name is a programmer error:
    /// release must always stop the same object that was started.
    public func register(_ capability: any WidgetCapability) {
        let name = type(of: capability).name
        if let existing = capabilities[name] {
            precondition(existing === capability, "Widget capability \(name) is already registered")
            return
        }
        capabilities[name] = capability
        capability.attach(events: events)
        publishPaused()
    }

    /// Receives every capability event once per consuming instance: (instance, capability, event,
    /// payload). Coalesced per (instance, capability, event): the latest payload wins, at most one
    /// delivery per 250 ms. Called on a background queue.
    public nonisolated func setEventHandler(
        _ handler: @escaping @Sendable (WidgetInstanceID, String, String, JSONValue) -> Void
    ) {
        events.setHandler(handler)
    }

    public func supports(_ requirement: WidgetCapabilityRequirement) -> Bool {
        guard let capability = capabilities[requirement.name] else { return false }
        return type(of: capability).version >= requirement.version
    }

    /// The consent category of every registered capability that needs a user grant.
    public func permissionCategories() -> [String: WidgetPackageCapability] {
        capabilities.compactMapValues { type(of: $0).permission }
    }

    /// Records what an instance's package declared and what the user granted. Capabilities the
    /// instance acquired that the new record no longer authorizes (a revoked grant, a package
    /// update that dropped a declaration) are released; the others stay acquired.
    public func bind(_ instance: WidgetInstanceID, declared: [WidgetCapabilityRequirement], grant: WidgetPackageGrant?) async {
        bindings[instance] = Binding(declared: Set(declared.map(\.name)), grant: grant)
        let acquired = consumers.filter { $0.value.contains(.instance(instance)) }.keys.sorted()
        for name in acquired where (try? authorized(name, for: instance)) == nil {
            await release(name, for: instance)
        }
    }

    /// Releases everything the instance acquired and forgets its binding.
    /// The binding is removed first so a concurrent acquire cannot slip in while releasing; a
    /// rebind that arrives while this is releasing keeps what it acquires.
    public func unbind(_ instance: WidgetInstanceID) async {
        bindings[instance] = nil
        let names = consumers.filter { $0.value.contains(.instance(instance)) }.keys.sorted()
        for name in names {
            guard bindings[instance] == nil else { return }
            await release(name, for: instance)
        }
    }

    /// Registers the instance as a consumer and waits until any in-flight start/stop transition
    /// has settled. Usually the capability is started on return, but not always: while the
    /// registry is inactive a `runsOnlyWhileDashboardVisible` capability stays stopped, and a
    /// release (or unbind) that runs while the start is in flight can leave it stopped again.
    /// Callers must not assume it is running; `invoke` fails with `.unavailable` in those cases.
    /// Acquiring twice for one instance counts once.
    public func acquire(_ name: String, for instance: WidgetInstanceID) async throws {
        _ = try authorized(name, for: instance)
        add(.instance(instance), to: name)
        await settle(name)
    }

    /// Stops the capability when the last consumer leaves. No-op if the instance never acquired it.
    public func release(_ name: String, for instance: WidgetInstanceID) async {
        guard remove(.instance(instance), from: name) else { return }
        await capabilities[name]?.instanceReleased(instance)
        await settle(name)
    }

    /// A host feature (not a widget) that needs the capability running, for example the command
    /// palette's clipboard history. It counts as a consumer, needs no binding or grant, and is not
    /// paused while the dashboard is hidden. Acquiring twice for one feature counts once.
    public func acquire(_ name: String, forHostFeature feature: String) async throws {
        guard capabilities[name] != nil else { throw WidgetCapabilityError.unavailable(name) }
        add(.hostFeature(feature), to: name)
        await settle(name)
    }

    /// The host feature no longer needs the capability; it stops when no consumer is left.
    public func release(_ name: String, forHostFeature feature: String) async {
        guard remove(.hostFeature(feature), from: name) else { return }
        await settle(name)
    }

    /// Spec §5.4: capabilities run only for visible widgets. While inactive (the dashboard is
    /// hidden) every capability with `runsOnlyWhileDashboardVisible` stops unless a host feature
    /// holds it; consumers and bindings are kept. Instance calls fail with `.unavailable` and its
    /// events are dropped while hidden, also when a host feature keeps it running (Ruling P2-R3). Capabilities with consumers restart when the registry becomes active again.
    public func setActive(_ active: Bool) async {
        guard active != isActive else { return }
        isActive = active
        publishPaused()
        for name in Array(capabilities.keys).sorted() {
            await settle(name)
        }
    }

    public var active: Bool { isActive }

    /// True when `method` of `name` only runs while a user action is handled. Callers check it
    /// before acquiring, so a rejected background call does not start the capability.
    public func requiresUserAction(_ name: String, method: String) -> Bool {
        capabilities[name].map { type(of: $0).userActionMethods.contains(method) } ?? false
    }

    /// Ruling P2-R3: while the dashboard is hidden, widgets do not see dashboard-only
    /// capabilities, even when a host feature keeps one running.
    private func isPausedForInstances(_ name: String) -> Bool {
        !isActive && (capabilities[name].map { type(of: $0).runsOnlyWhileDashboardVisible } ?? false)
    }

    private func publishPaused() {
        events.setPaused(Set(capabilities.keys.filter(isPausedForInstances)))
    }

    private func add(_ consumer: Consumer, to name: String) {
        consumers[name, default: []].insert(consumer)
        publishConsumers(of: name)
    }

    private func remove(_ consumer: Consumer, from name: String) -> Bool {
        guard var current = consumers[name], current.remove(consumer) != nil else { return false }
        consumers[name] = current.isEmpty ? nil : current
        publishConsumers(of: name)
        return true
    }

    private func publishConsumers(of name: String) {
        let instances = Set((consumers[name] ?? []).compactMap { consumer -> WidgetInstanceID? in
            if case .instance(let id) = consumer { return id }
            return nil
        })
        events.setConsumers(instances, for: name)
    }

    /// Drives the capability toward "started iff it has consumers that want it running", one
    /// transition at a time, and returns once that state holds. Waiters share the in-flight
    /// transition. A stopping capability leaves `started` before `stop()` runs, so no call
    /// reaches it while it shuts down.
    private func settle(_ name: String) async {
        while true {
            if let running = transitions[name] {
                await running.value
                continue
            }
            let pausable = capabilities[name].map { type(of: $0).runsOnlyWhileDashboardVisible } ?? false
            let current = consumers[name] ?? []
            let heldByHost = current.contains { if case .hostFeature = $0 { return true } else { return false } }
            let heldByInstance = current.contains { if case .instance = $0 { return true } else { return false } }
            let wantStarted = heldByHost || (heldByInstance && (isActive || !pausable))
            guard wantStarted != started.contains(name), let capability = capabilities[name] else { return }
            if !wantStarted { started.remove(name) }
            transitions[name] = Task {
                if wantStarted {
                    await capability.start()
                    self.started.insert(name)
                } else {
                    await capability.stop()
                }
                self.transitions[name] = nil
            }
        }
    }

    /// The instance must have called `acquire` first; otherwise the call fails with `.unavailable`.
    /// `userInitiated` is true while a user action of the instance is handled; methods listed in
    /// the capability's `userActionMethods` fail with `.requiresUserAction` otherwise.
    /// Errors thrown by the capability propagate unchanged.
    public func invoke(
        _ name: String,
        method: String,
        arguments: JSONValue,
        from instance: WidgetInstanceID,
        userInitiated: Bool = false
    ) async throws -> JSONValue {
        let capability = try authorized(name, for: instance)
        guard consumers[name]?.contains(.instance(instance)) == true, started.contains(name),
              !isPausedForInstances(name) else {
            throw WidgetCapabilityError.unavailable(name)
        }
        if !userInitiated, type(of: capability).userActionMethods.contains(method) {
            throw WidgetCapabilityError.requiresUserAction
        }
        return try await capability.invoke(method: method, arguments: arguments, from: instance)
    }

    private func authorized(_ name: String, for instance: WidgetInstanceID) throws -> any WidgetCapability {
        guard let binding = bindings[instance], binding.declared.contains(name) else {
            throw WidgetCapabilityError.notDeclared(name)
        }
        guard let capability = capabilities[name] else {
            throw WidgetCapabilityError.unavailable(name)
        }
        if type(of: capability).permission != nil,
           binding.grant?.capabilities.contains(name) != true {
            throw WidgetCapabilityError.notGranted(name)
        }
        return capability
    }
}
