import Foundation
import MacMaxxingNetworkGuardShared
import NetworkExtension
import os
import SystemExtensions

private let engineLog = Logger(subsystem: "com.local.MacMaxxing", category: "NetworkGuard")

/// Serializes the engine's async operations: activation, configuration and rule pushes never
/// interleave, even though each one awaits the system.
private actor AsyncGate {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if busy {
            await withCheckedContinuation { waiters.append($0) }
        } else {
            busy = true
        }
    }

    func signal() {
        if waiters.isEmpty {
            busy = false
        } else {
            waiters.removeFirst().resume()
        }
    }
}

/// Resumes a continuation at most once, whichever callback arrives first.
private final class OnceResumer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        let pending = lock.withLock { () -> CheckedContinuation<Value, Never>? in
            defer { continuation = nil }
            return continuation
        }
        pending?.resume(returning: value)
    }
}

/// Receives the system's answers to one activation or properties request.
private final class ExtensionRequestDelegate: NSObject, OSSystemExtensionRequestDelegate, @unchecked Sendable {
    var onNeedsApproval: @Sendable () -> Void = {}
    var onFinished: @Sendable () -> Void = {}
    var onFailed: @Sendable (Error) -> Void = { _ in }
    var onProperties: @Sendable ([OSSystemExtensionProperties]) -> Void = { _ in }

    func request(_ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension ext: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        onNeedsApproval()
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        onFinished()
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        onFailed(error)
    }

    func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        onProperties(properties)
    }
}

/// The NetworkExtension configuration objects, touched on the main actor only (they are not
/// `Sendable`); every call suspends instead of blocking.
@MainActor
private enum NetworkExtensionConfiguration {
    static func filterEnabled() async -> Bool {
        let manager = NEFilterManager.shared()
        do { try await manager.loadFromPreferences() } catch { return false }
        return manager.isEnabled && manager.providerConfiguration != nil
    }

    static func setFilter(enabled: Bool) async throws {
        let manager = NEFilterManager.shared()
        try await manager.loadFromPreferences()
        if enabled {
            let configuration = NEFilterProviderConfiguration()
            configuration.filterSockets = true
            configuration.filterPackets = false
            configuration.filterDataProviderBundleIdentifier = NetworkGuardIdentifiers.extensionBundleIdentifier
            manager.providerConfiguration = configuration
            manager.localizedDescription = "MacMaxxing"
        }
        manager.isEnabled = enabled
        try await manager.saveToPreferences()
    }

    private static func proxyManager() async throws -> NETransparentProxyManager {
        let managers = try await NETransparentProxyManager.loadAllFromPreferences()
        return managers.first ?? NETransparentProxyManager()
    }

    private static func isRunning(_ status: NEVPNStatus) -> Bool {
        status == .connected || status == .connecting || status == .reasserting
    }

    static func proxyRunning() async -> Bool {
        guard let manager = try? await proxyManager() else { return false }
        return manager.isEnabled && isRunning(manager.connection.status)
    }

    /// Starts or stops the transparent proxy; returns whether it runs afterwards.
    static func setProxy(running: Bool) async throws -> Bool {
        let manager = try await proxyManager()
        if running {
            let configuration = NETunnelProviderProtocol()
            configuration.providerBundleIdentifier = NetworkGuardIdentifiers.extensionBundleIdentifier
            configuration.serverAddress = "MacMaxxing"
            manager.protocolConfiguration = configuration
            manager.localizedDescription = "MacMaxxing"
            manager.isEnabled = true
            try await manager.saveToPreferences()
            try await manager.loadFromPreferences()
            if !isRunning(manager.connection.status) {
                try manager.connection.startVPNTunnel()
            }
            return true
        }
        guard manager.protocolConfiguration != nil else { return false }
        manager.connection.stopVPNTunnel()
        manager.isEnabled = false
        try await manager.saveToPreferences()
        return false
    }
}

/// The real engine: activates the Network Guard system extension, configures its filter and
/// transparent proxy and sends it the rules over XPC. Builds without Network Extension signing
/// do not embed the extension; the engine then reports `unavailable`.
final class NetworkGuardEngine: NetworkGuardEngineControlling, @unchecked Sendable {
    private enum ExtensionState: Equatable {
        case unknown, notInstalled, awaitingApproval, enabled
    }

    private struct Snapshot {
        var extensionState = ExtensionState.unknown
        var filterEnabled = false
        var proxyRunning = false
        var rules = NetworkGuardRules()
        var handler: (@Sendable (NetworkGuardEngineState) -> Void)?
        var xpc: NSXPCConnection?
        var activation: ExtensionRequestDelegate?
        var query: ExtensionRequestDelegate?
        var lastReported: NetworkGuardEngineState?
    }

    private enum ActivationOutcome: Sendable {
        case finished, needsApproval, failed
    }

    private let lock = NSLock()
    private var snapshot = Snapshot()
    private let gate = AsyncGate()
    private let requestQueue = DispatchQueue(label: "com.local.MacMaxxing.network-guard.requests")
    private let extensionBundle: Bundle?
    private let machServiceName: String?

    init(appBundle: Bundle = .main) {
        let embedded = NetworkGuardIdentifiers.embeddedExtension(in: appBundle)
        extensionBundle = embedded
        machServiceName = NetworkGuardIdentifiers.machServiceName(in: embedded?.infoDictionary)
    }

    var isAvailable: Bool { extensionBundle != nil }

    var state: NetworkGuardEngineState {
        lock.withLock { Self.map(snapshot, available: isAvailable) }
    }

    func setStateHandler(_ handler: @escaping @Sendable (NetworkGuardEngineState) -> Void) {
        lock.withLock { snapshot.handler = handler }
    }

    // MARK: NetworkGuardEngineControlling

    func refresh() async -> NetworkGuardEngineState {
        guard isAvailable else { return .unavailable }
        return await serialized {
            let found = await self.queryExtension()
            self.mutate { $0.extensionState = found }
            if found == .enabled {
                let filter = await NetworkExtensionConfiguration.filterEnabled()
                let proxy = await NetworkExtensionConfiguration.proxyRunning()
                self.mutate { $0.filterEnabled = filter; $0.proxyRunning = proxy }
                await self.reconcile()
            }
            return self.state
        }
    }

    func enable() async -> NetworkGuardEngineState {
        guard isAvailable else { return .unavailable }
        return await serialized {
            switch await self.activate() {
            case .finished:
                await self.completeActivation()
            case .needsApproval:
                self.mutate { $0.extensionState = .awaitingApproval }
            case .failed:
                self.mutate { $0.extensionState = .notInstalled }
            }
            return self.state
        }
    }

    func apply(_ rules: NetworkGuardRules) async {
        mutate { $0.rules = rules }
        guard isAvailable else { return }
        await serialized { await self.reconcile() }
    }

    // MARK: Steps (run inside `serialized`)

    private func serialized<T: Sendable>(_ operation: @Sendable () async -> T) async -> T {
        await gate.wait()
        let result = await operation()
        await gate.signal()
        return result
    }

    /// The extension is running: switch the filter on and bring everything in line with the rules.
    private func completeActivation() async {
        mutate { $0.extensionState = .enabled }
        do {
            try await NetworkExtensionConfiguration.setFilter(enabled: true)
            mutate { $0.filterEnabled = true }
        } catch {
            engineLog.error("Filter configuration failed: \(error.localizedDescription, privacy: .public)")
            mutate { $0.filterEnabled = false }
        }
        await reconcile()
    }

    /// Starts or stops the proxy to match the rules, then sends the rules to the extension.
    private func reconcile() async {
        let (extensionState, filter, rules) = lock.withLock { (snapshot.extensionState, snapshot.filterEnabled, snapshot.rules) }
        guard extensionState == .enabled, filter else { return }
        let running = lock.withLock { snapshot.proxyRunning }
        if rules.needsProxy != running {
            do {
                let nowRunning = try await NetworkExtensionConfiguration.setProxy(running: rules.needsProxy)
                mutate { $0.proxyRunning = nowRunning }
            } catch {
                engineLog.error("Proxy configuration failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        _ = await pushRules(rules)
    }

    // MARK: System extension requests

    private func queryExtension() async -> ExtensionState {
        await withCheckedContinuation { (continuation: CheckedContinuation<ExtensionState, Never>) in
            let once = OnceResumer(continuation)
            let delegate = ExtensionRequestDelegate()
            delegate.onProperties = { properties in
                let ours = properties.filter { !$0.isUninstalling }
                if ours.contains(where: { $0.isEnabled && !$0.isAwaitingUserApproval }) {
                    once.resume(.enabled)
                } else if ours.contains(where: \.isAwaitingUserApproval) {
                    once.resume(.awaitingApproval)
                } else {
                    once.resume(.notInstalled)
                }
            }
            delegate.onFailed = { _ in once.resume(.notInstalled) }
            // The request keeps its delegate weakly; keep it alive until it answers or times out.
            lock.withLock { snapshot.query = delegate }
            let request = OSSystemExtensionRequest.propertiesRequest(
                forExtensionWithIdentifier: NetworkGuardIdentifiers.extensionBundleIdentifier, queue: requestQueue
            )
            request.delegate = delegate
            OSSystemExtensionManager.shared.submitRequest(request)
            requestQueue.asyncAfter(deadline: .now() + 10) { once.resume(.unknown) }
        }
    }

    /// Submits the activation request. Returns at the first answer: finished, needs approval or
    /// failed. After an approval request the delegate stays alive and finishes the setup when the
    /// user approves.
    private func activate() async -> ActivationOutcome {
        await withCheckedContinuation { (continuation: CheckedContinuation<ActivationOutcome, Never>) in
            let once = OnceResumer(continuation)
            let delegate = ExtensionRequestDelegate()
            delegate.onNeedsApproval = { once.resume(.needsApproval) }
            delegate.onFinished = { [weak self] in
                once.resume(.finished)
                // A finish after the call returned (the user approved later) completes the setup.
                self?.lateFinish()
            }
            delegate.onFailed = { [weak self] error in
                engineLog.error("Activation failed: \(error.localizedDescription, privacy: .public)")
                once.resume(.failed)
                self?.mutate { $0.activation = nil }
            }
            lock.withLock { snapshot.activation = delegate }
            let request = OSSystemExtensionRequest.activationRequest(
                forExtensionWithIdentifier: NetworkGuardIdentifiers.extensionBundleIdentifier, queue: requestQueue
            )
            request.delegate = delegate
            OSSystemExtensionManager.shared.submitRequest(request)
            requestQueue.asyncAfter(deadline: .now() + 120) { once.resume(.failed) }
        }
    }

    /// `didFinish` arrived. If `enable()` is still waiting it completes the setup itself; this
    /// covers the approval path, where `enable()` already returned `needsApproval`.
    private func lateFinish() {
        guard lock.withLock({ snapshot.extensionState == .awaitingApproval }) else { return }
        Task { [self] in
            await serialized { await self.completeActivation() }
        }
    }

    // MARK: XPC

    private func connection() -> NSXPCConnection? {
        lock.withLock {
            if let existing = snapshot.xpc { return existing }
            guard let machServiceName else { return nil }
            let connection = NSXPCConnection(machServiceName: machServiceName, options: [])
            connection.remoteObjectInterface = NSXPCInterface(with: NetworkGuardXPC.self)
            connection.invalidationHandler = { [weak self] in self?.dropConnection() }
            connection.interruptionHandler = { [weak self] in self?.dropConnection() }
            connection.resume()
            snapshot.xpc = connection
            return connection
        }
    }

    private func dropConnection() {
        let old = lock.withLock { () -> NSXPCConnection? in
            defer { snapshot.xpc = nil }
            return snapshot.xpc
        }
        old?.invalidationHandler = nil
        old?.interruptionHandler = nil
        old?.invalidate()
    }

    private func pushRules(_ rules: NetworkGuardRules, attempts: Int = 3) async -> Bool {
        guard let data = try? rules.encoded() else { return false }
        for attempt in 0..<attempts {
            if attempt > 0 { try? await Task.sleep(for: .seconds(Double(attempt))) }
            if await send(data) { return true }
            dropConnection()
        }
        return false
    }

    private func send(_ data: Data) async -> Bool {
        guard let connection = connection() else { return false }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = OnceResumer(continuation)
            let proxy = connection.remoteObjectProxyWithErrorHandler { _ in once.resume(false) }
            guard let remote = proxy as? NetworkGuardXPC else { return once.resume(false) }
            remote.updateRules(data) { accepted in once.resume(accepted) }
            requestQueue.asyncAfter(deadline: .now() + 5) { once.resume(false) }
        }
    }

    // MARK: State

    private static func map(_ snapshot: Snapshot, available: Bool) -> NetworkGuardEngineState {
        guard available else { return .unavailable }
        switch snapshot.extensionState {
        case .awaitingApproval: return .needsApproval
        case .unknown, .notInstalled: return .disabled
        case .enabled:
            guard snapshot.filterEnabled else { return .disabled }
            if snapshot.rules.needsProxy, !snapshot.proxyRunning { return .disabled }
            return .ready
        }
    }

    private func mutate(_ change: (inout Snapshot) -> Void) {
        let (handler, changedTo) = lock.withLock { () -> ((@Sendable (NetworkGuardEngineState) -> Void)?, NetworkGuardEngineState?) in
            change(&snapshot)
            let now = Self.map(snapshot, available: isAvailable)
            guard now != snapshot.lastReported else { return (nil, nil) }
            snapshot.lastReported = now
            return (snapshot.handler, now)
        }
        if let handler, let changedTo { handler(changedTo) }
    }
}
