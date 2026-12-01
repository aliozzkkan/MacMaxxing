import Foundation
import JavaScriptCore
import MacMaxxingCore
import os

// MARK: - Public API

/// What the host lends a widget script. Everything the script can reach outside its own
/// context goes through this bridge; tokens and other secrets stay on the host side.
public protocol WidgetHostBridge: Sendable {
    /// `userInitiated` is true for calls the script starts within
    /// `WidgetScriptEngine.userActionWindow` after a view action was delivered to it.
    func callCapability(_ name: String, method: String, arguments: JSONValue, userInitiated: Bool) async throws -> JSONValue
    /// Only called after the runtime has checked the request is `https` to a declared host.
    func fetch(_ request: WidgetFetchRequest) async throws -> WidgetFetchResponse
    func loadStorage() -> JSONValue
    func saveStorage(_ value: JSONValue) throws
}

public struct WidgetFetchRequest: Sendable, Equatable {
    public let url: URL
    public let method: String
    public let headers: [String: String]
    public let body: String?
    /// A connected account the host should authenticate the request with; the script never sees the token.
    public let account: String?

    public init(url: URL, method: String = "GET", headers: [String: String] = [:], body: String? = nil, account: String? = nil) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
        self.account = account
    }
}

public struct WidgetFetchResponse: Sendable, Equatable {
    public let status: Int
    public let body: String

    public init(status: Int, body: String) {
        self.status = status
        self.body = body
    }
}

public enum WidgetRuntimeStatus: Equatable, Sendable {
    case starting
    case running
    case failed(String)
    /// The widget is paused until `until`; `reason` says why (repeated failures or a memory spike).
    case suspended(until: Date, reason: WidgetSuspensionReason = .failures)
}

public enum WidgetSuspensionReason: Equatable, Sendable {
    /// Too many failed calls within `WidgetRuntimeLimits.failureWindow`.
    case failures
    /// A call grew the process footprint past the watchdog's limit.
    case memory
}

/// How far the host trusts a package's script. Decided by the host (from the signed catalog / registry),
/// never derived from the package identifier. `.community` scripts always run under the execution time
/// limiter (and do not run at all when it is unavailable); `.official` scripts may run without it.
public enum WidgetScriptTrust: Sendable {
    case official
    case community
}

public struct WidgetRuntimeUpdate: Sendable, Equatable {
    public let state: JSONValue
    public let status: WidgetRuntimeStatus

    public init(state: JSONValue, status: WidgetRuntimeStatus) {
        self.state = state
        self.status = status
    }
}

public struct WidgetRuntimeLimits: Sendable, Equatable {
    public var callMilliseconds: Int
    public var startMilliseconds: Int
    public var maximumStateBytes: Int
    public var maximumStorageBytes: Int
    public var failureWindow: TimeInterval
    public var failureLimit: Int
    public var suspension: TimeInterval
    /// Community scripts: total script execution time allowed per `cpuWindow` (0 disables the budget).
    public var cpuBudgetMilliseconds: Int
    public var cpuWindow: TimeInterval
    /// Community scripts: `host.fetch` requests allowed per minute (0 disables the limit).
    public var fetchRequestsPerMinute: Int
    /// Community scripts: this many suspensions within `suspensionEscalationWindow` keep the instance failed
    /// until it is restarted (0 disables the escalation).
    public var suspensionEscalationCount: Int
    public var suspensionEscalationWindow: TimeInterval

    public static let `default` = WidgetRuntimeLimits()

    public init(
        callMilliseconds: Int = 250,
        startMilliseconds: Int = 1_000,
        maximumStateBytes: Int = 262_144,
        maximumStorageBytes: Int = 1_048_576,
        failureWindow: TimeInterval = 600,
        failureLimit: Int = 3,
        suspension: TimeInterval = 600,
        cpuBudgetMilliseconds: Int = 2_000,
        cpuWindow: TimeInterval = 10,
        fetchRequestsPerMinute: Int = 30,
        suspensionEscalationCount: Int = 3,
        suspensionEscalationWindow: TimeInterval = 3_600
    ) {
        self.callMilliseconds = callMilliseconds
        self.startMilliseconds = startMilliseconds
        self.maximumStateBytes = maximumStateBytes
        self.maximumStorageBytes = maximumStorageBytes
        self.failureWindow = failureWindow
        self.failureLimit = failureLimit
        self.suspension = suspension
        self.cpuBudgetMilliseconds = cpuBudgetMilliseconds
        self.cpuWindow = cpuWindow
        self.fetchRequestsPerMinute = fetchRequestsPerMinute
        self.suspensionEscalationCount = suspensionEscalationCount
        self.suspensionEscalationWindow = suspensionEscalationWindow
    }
}

/// One sandboxed JavaScript runtime per placed package widget.
///
/// The script runs in its own `JSContextGroup`/`JSContext` on a dedicated serial queue, never on the
/// main thread. Its only globals beyond standard ECMAScript are `widget`, `host` and `console.log`.
/// Every update (new state or status change) is published on `updates`.
///
/// Script API: `widget.setState(obj)`, `widget.onAction(fn(name, payload))`,
/// `widget.onSettings(fn(settings))`, `widget.onVisible(fn())` (the dashboard was shown again —
/// capabilities only run while it is visible, so refresh and re-send opt-ins here),
/// `widget.every(seconds, fn)`, `widget.settings`, `widget.storage.get()/set(value)`,
/// `host.call(name, method, args) → Promise`, `host.fetch(url, options) → Promise`,
/// `host.on(capability, event, fn(payload))` (declared capabilities only; one handler per event),
/// `console.log`. A rejected `host.call`/`host.fetch` is also written to the log, so a script that
/// ignores the rejection does not fail silently.
public actor WidgetScriptRuntime {
    public nonisolated let updates: AsyncStream<WidgetRuntimeUpdate>
    private let engine: WidgetScriptEngine

    public init(
        envelope: WidgetPackageEnvelope,
        instance: WidgetInstanceID,
        settings: [String: JSONValue],
        bridge: WidgetHostBridge,
        trust: WidgetScriptTrust,
        limits: WidgetRuntimeLimits = .default,
        clock: @escaping @Sendable () -> Date = Date.init,
        limiter: WidgetExecutionLimiter = .system,
        watchdog: WidgetMemoryWatchdog? = nil,
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        let (stream, continuation) = AsyncStream.makeStream(
            of: WidgetRuntimeUpdate.self,
            bufferingPolicy: .bufferingNewest(64)
        )
        updates = stream
        engine = WidgetScriptEngine(
            envelope: envelope,
            instance: instance,
            settings: settings,
            bridge: bridge,
            trust: trust,
            limits: limits,
            clock: clock,
            limiter: limiter,
            watchdog: watchdog,
            log: log,
            continuation: continuation
        )
    }

    /// Dry-run support: runs every `widget.every` callback once (without waiting for its interval).
    /// Returns once the `host.call` / `host.fetch` promises those callbacks started have settled (and their
    /// `.then` chains ran), so a dry run sees what the script does with the answers; gives up after 2 s.
    func runTimerCallbacksOnce() async {
        let engine = engine
        await engine.perform { engine.runTimerCallbacksOnce() }
        let deadline = Date().addingTimeInterval(2)
        while Date() < deadline, await engine.measure({ engine.pendingRequestCount }) > 0 {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// Dry-run support: timings and state size measured so far.
    func measurements() async -> WidgetScriptMeasurements {
        let engine = engine
        return await engine.measure { engine.measurements() }
    }

    /// Runs the script's top level (≤ `startMilliseconds`). Returns once it has finished or failed.
    public func start() async {
        let engine = engine
        await engine.perform { engine.start() }
    }

    /// Delivers a view action (button, toggle, …) to the script's `widget.onAction` handler.
    public func send(action: String, payload: JSONValue) async {
        let engine = engine
        await engine.perform { engine.deliverAction(action, payload: payload) }
    }

    /// Delivers a capability event to the script's `host.on(capability, event, fn)` handler.
    public func deliverEvent(capability: String, event: String, payload: JSONValue) async {
        let engine = engine
        await engine.perform { engine.deliverEvent(capability: capability, event: event, payload: payload) }
    }

    /// Replaces the instance settings (merged over the manifest defaults) and calls `widget.onSettings`.
    public func updateSettings(_ settings: [String: JSONValue]) async {
        let engine = engine
        await engine.perform { engine.deliverSettings(settings) }
    }

    /// The dashboard became visible again: calls the script's `widget.onVisible` handler, so it can
    /// refresh at once and re-send anything a hidden dashboard made fail (capabilities only run
    /// while it is visible). Not called for the initial start.
    public func notifyVisible() async {
        let engine = engine
        await engine.perform { engine.deliverVisible() }
    }

    /// Pauses (`true`) or resumes (`false`) the script's own `widget.every` timers while the dashboard is
    /// hidden. A paused script does not run at all; resuming restarts every interval (no burst of missed
    /// ticks) and, for a script without an `onVisible` handler, runs each timer callback once so it
    /// refreshes at once. Capability event delivery is not affected.
    public func setHidden(_ hidden: Bool) async {
        let engine = engine
        await engine.perform { engine.setTimersPaused(hidden) }
    }

    /// Cancels timers, drops the context and finishes `updates`. Nothing in the script runs afterwards.
    public func stop() {
        engine.stop()
    }
}

// MARK: - Engine

/// Holds the `JSContext` and everything the script touches.
///
/// `@unchecked Sendable` because JavaScriptCore objects are not Sendable: every mutable member is
/// confined to `queue`, and all entry points (`perform`, timers, promise settlement) run there.
/// Only `stopped`, `termination`, `inFlight` and the immutable configuration are touched from other threads.
final class WidgetScriptEngine: @unchecked Sendable {
    private let envelope: WidgetPackageEnvelope
    private let bridge: WidgetHostBridge
    private let instance: WidgetInstanceID
    private let trust: WidgetScriptTrust
    private let watchdog: WidgetMemoryWatchdog?
    private let limits: WidgetRuntimeLimits
    private let clock: @Sendable () -> Date
    private let limiter: WidgetExecutionLimiter
    private let log: @Sendable (String) -> Void
    private let continuation: AsyncStream<WidgetRuntimeUpdate>.Continuation
    private let queue: DispatchQueue
    private let allowedHosts: Set<String>
    private let declaredCapabilities: Set<String>
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    private let termination = TerminationFlag()
    /// Set by the memory watchdog (from its own thread) when a call grew the footprint past the limit.
    private let memoryExceeded = OSAllocatedUnfairLock(initialState: false)
    /// The context group of the call in progress; lets the watchdog cut that call short.
    private let activeGroup = OSAllocatedUnfairLock<GroupBox?>(initialState: nil)
    /// In-flight `host.call` / `host.fetch` work, cancelled by `stop()`.
    private let inFlight = OSAllocatedUnfairLock<[UUID: Task<Void, Never>]>(initialState: [:])

    private static let maximumTimers = 16
    /// Script-controlled text (log lines, error messages) is cut to this many UTF-8 bytes.
    static let maximumMessageBytes = 4_096
    static let maximumLogLinesPerEntry = 20
    /// Upper bound for one `host.fetch` request (url + headers + body) or `host.call` (name + method + arguments).
    static let maximumRequestBytes = 1_048_576
    static let maximumPendingRequests = 8
    static let maximumEventHandlers = 32
    /// Capability calls started this long after a delivered view action count as user-initiated.
    static let userActionWindow: TimeInterval = 1

    /// The only globals a script sees: ECMAScript built-ins plus `widget`, `host` and `console`
    /// (installed afterwards). Anything else JavaScriptCore exposes — notably `WebAssembly`, whose
    /// compiled loops ignore the execution time limit — is deleted before the script runs.
    static let allowedBuiltinGlobals: Set<String> = [
        "undefined", "NaN", "Infinity", "globalThis", "eval", "isNaN", "isFinite", "parseInt", "parseFloat",
        "escape", "unescape", "decodeURI", "decodeURIComponent", "encodeURI", "encodeURIComponent",
        "Object", "Function", "Array", "String", "Number", "Boolean", "Symbol", "BigInt", "Date", "RegExp",
        "Math", "JSON", "Reflect", "Proxy", "Promise", "Map", "Set", "WeakMap", "WeakSet", "WeakRef",
        "FinalizationRegistry", "Iterator", "Intl",
        "Error", "AggregateError", "EvalError", "RangeError", "ReferenceError", "SyntaxError", "TypeError", "URIError",
        "ArrayBuffer", "DataView", "Int8Array", "Uint8Array", "Uint8ClampedArray", "Int16Array", "Uint16Array",
        "Int32Array", "Uint32Array", "Float16Array", "Float32Array", "Float64Array", "BigInt64Array", "BigUint64Array"
    ]
    private static let minimumTimerSeconds = 2.0

    // Queue-confined.
    private var group: JSContextGroupRef?
    private var context: JSContext?
    private var stringify: JSValue?
    private var parse: JSValue?
    private var actionHandler: JSValue?
    private var settingsHandler: JSValue?
    private var visibleHandler: JSValue?
    /// `host.on` handlers keyed by capability and event.
    private var eventHandlers: [EventKey: JSValue] = [:]
    private var lastActionAt: Date?
    private var timers: [DispatchSourceTimer] = []
    private var timerHandlers: [QueueConfined<JSValue>] = []
    private var timerIntervals: [Double] = []
    /// True while the timers are suspended (the dashboard is hidden). New timers then stay inactive.
    private var timersPaused = false
    private var inEntry = false
    private var pendingRejection: String?
    private var loadMilliseconds = 0
    private var maxCallMilliseconds = 0
    private var settings: [String: JSONValue]
    private var state: JSONValue = .object([:])
    private var status: WidgetRuntimeStatus = .starting
    private var failures: [Date] = []
    private var started = false
    private var violation: String?
    private var stateChanged = false
    private var logLinesThisEntry = 0
    private var pendingRequests = 0
    /// Community scripts: recent call durations (rolling CPU budget), suspension times (escalation) and
    /// the `host.fetch` token bucket. Queue-confined.
    private var cpuSamples: [CPUSample] = []
    private var suspensionDates: [Date] = []
    private var fetchTokens: Double = 0
    private var fetchRefilledAt: UInt64 = 0
    /// Set once repeated suspensions escalate: the instance stays failed until it is restarted.
    private var locked = false

    init(
        envelope: WidgetPackageEnvelope,
        instance: WidgetInstanceID,
        settings: [String: JSONValue],
        bridge: WidgetHostBridge,
        trust: WidgetScriptTrust,
        limits: WidgetRuntimeLimits,
        clock: @escaping @Sendable () -> Date,
        limiter: WidgetExecutionLimiter,
        watchdog: WidgetMemoryWatchdog?,
        log: @escaping @Sendable (String) -> Void,
        continuation: AsyncStream<WidgetRuntimeUpdate>.Continuation
    ) {
        self.envelope = envelope
        self.bridge = bridge
        self.instance = instance
        self.trust = trust
        self.watchdog = watchdog
        self.limits = limits
        self.clock = clock
        self.limiter = limiter
        self.log = log
        self.continuation = continuation
        self.settings = envelope.manifest.defaultSettings.merging(settings) { _, new in new }
        self.allowedHosts = Set(envelope.manifest.allowedNetworkHosts.map { $0.lowercased() })
        self.declaredCapabilities = Set(envelope.manifest.capabilities.map(\.name))
        self.queue = DispatchQueue(label: "widget-runtime.\(instance.storageKey)", qos: .utility)
        self.fetchTokens = Double(limits.fetchRequestsPerMinute)
        self.fetchRefilledAt = DispatchTime.now().uptimeNanoseconds
        watchdog?.setHandler(for: instance) { [weak self] in self?.memoryLimitExceeded() }
    }

    deinit {
        resumeSuspendedTimers()
        timers.forEach { $0.cancel() }
        if let group { JSContextGroupRelease(group) }
    }

    private var isStopped: Bool { stopped.withLock { $0 } }

    func measure<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { (done: CheckedContinuation<T, Never>) in
            queue.async { done.resume(returning: work()) }
        }
    }

    func perform(_ work: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            queue.async {
                work()
                done.resume()
            }
        }
    }

    func stop() {
        stopped.withLock { $0 = true }
        let tasks = inFlight.withLock { tasks in
            defer { tasks.removeAll() }
            return Array(tasks.values)
        }
        tasks.forEach { $0.cancel() }
        watchdog?.setHandler(for: instance, nil)
        continuation.finish()
        queue.async { [self] in teardown() }
    }

    // MARK: Entry points (on queue)

    func start() {
        guard !isStopped, !started else { return }
        started = true
        publish()

        guard let script = envelope.script else {
            // Scriptless (upgraded v1) envelopes: the host feeds their state separately.
            status = .running
            publish()
            return
        }
        guard limiter.isAvailable || trust == .official else {
            status = .failed("runtime unavailable")
            publish()
            return
        }
        guard makeContext() else {
            status = .failed("runtime unavailable")
            publish()
            return
        }
        let sourceURL = URL(string: "widget://\(envelope.manifest.id.rawValue)/script.js")
        runEntry(milliseconds: limits.startMilliseconds, isLoad: true) { context in
            _ = context.evaluateScript(script, withSourceURL: sourceURL)
        }
    }

    func deliverAction(_ name: String, payload: JSONValue) {
        guard let handler = actionHandler else { return }
        lastActionAt = clock()
        runEntry(milliseconds: limits.callMilliseconds) { [self] _ in
            _ = handler.call(withArguments: [name, jsArgument(payload)])
        }
    }

    func deliverSettings(_ newSettings: [String: JSONValue]) {
        settings = envelope.manifest.defaultSettings.merging(newSettings) { _, new in new }
        guard let handler = settingsHandler else { return }
        // A settings change is the user editing the widget's settings (the host delivers it only
        // when the resolved settings differ), so a `configure`-style call from the handler counts
        // as a user action.
        lastActionAt = clock()
        runEntry(milliseconds: limits.callMilliseconds) { [self] _ in
            _ = handler.call(withArguments: [jsArgument(.object(settings))])
        }
    }

    func deliverEvent(capability: String, event: String, payload: JSONValue) {
        guard let handler = eventHandlers[EventKey(capability: capability, event: event)] else { return }
        runEntry(milliseconds: limits.callMilliseconds) { [self] _ in
            _ = handler.call(withArguments: [jsArgument(payload)])
        }
    }

    func runTimerCallbacksOnce() {
        for callback in timerHandlers {
            runEntry(milliseconds: limits.callMilliseconds) { _ in
                _ = callback.value.call(withArguments: [])
            }
        }
    }

    var pendingRequestCount: Int { pendingRequests }

    func measurements() -> WidgetScriptMeasurements {
        WidgetScriptMeasurements(
            loadMilliseconds: loadMilliseconds,
            maxCallMilliseconds: maxCallMilliseconds,
            stateBytes: Self.encodedSize(of: state)
        )
    }

    /// Suspends or resumes every `widget.every` timer. Queue-confined. A suspended or never-activated
    /// source is resumed exactly once before it is cancelled (see `resumeSuspendedTimers`).
    func setTimersPaused(_ paused: Bool) {
        guard !isStopped, paused != timersPaused else { return }
        timersPaused = paused
        if paused {
            timers.forEach { $0.suspend() }
            return
        }
        for (timer, interval) in zip(timers, timerIntervals) {
            timer.schedule(deadline: .now() + interval, repeating: interval, leeway: Self.timerLeeway(interval))
            timer.resume()
        }
        // Capabilities are running again; a script that does not listen for `onVisible` would otherwise
        // show stale state until its next tick.
        if visibleHandler == nil { runTimerCallbacksOnce() }
    }

    /// Brings every timer back to the active state so it can be cancelled and released safely.
    private func resumeSuspendedTimers() {
        guard timersPaused else { return }
        timersPaused = false
        timers.forEach { $0.resume() }
    }

    private static func timerLeeway(_ interval: Double) -> DispatchTimeInterval {
        .milliseconds(Int(min(interval * 0.1, 1.0) * 1000))
    }

    func deliverVisible() {
        guard let handler = visibleHandler else { return }
        runEntry(milliseconds: limits.callMilliseconds) { _ in
            _ = handler.call(withArguments: [])
        }
    }

    // MARK: Running script code

    /// Every call into JavaScript goes through here: it applies the time limit and turns timeouts,
    /// host-limit violations and uncaught exceptions into a failure, then publishes what changed.
    private func runEntry(milliseconds: Int, isLoad: Bool = false, _ body: (JSContext) -> Void) {
        guard !isStopped, !locked, let context, let group else { return }
        let previousStatus = status
        if case .suspended(let until, _) = status {
            guard clock() >= until else { return }
            status = .running
        }

        violation = nil
        logLinesThisEntry = 0
        stateChanged = false
        termination.reset()
        memoryExceeded.withLock { $0 = false }
        pendingRejection = nil
        context.exception = nil
        limiter.apply(seconds: Double(milliseconds) / 1_000, to: group, flag: termination)

        let began = DispatchTime.now()
        let groupBox = GroupBox(group)
        activeGroup.withLock { $0 = groupBox }
        watchdog?.callWillBegin(instance)
        inEntry = true
        body(context)
        inEntry = false
        watchdog?.callDidEnd(instance)
        activeGroup.withLock { $0 = nil }
        let elapsedNanoseconds = DispatchTime.now().uptimeNanoseconds - began.uptimeNanoseconds
        let elapsed = Int(elapsedNanoseconds / 1_000_000)
        if isLoad { loadMilliseconds = elapsed } else { maxCallMilliseconds = max(maxCallMilliseconds, elapsed) }

        let overMemory = memoryExceeded.withLock { $0 }
        let overBudget = isLoad ? false : noteCPUUsage(elapsedNanoseconds)
        let failure: String?
        if overMemory {
            failure = Self.memoryFailure
        } else if termination.isRaised {
            failure = "time limit exceeded"
        } else if let violation {
            failure = violation
        } else if let exception = context.exception {
            failure = Self.message(of: exception)
        } else if let rejection = pendingRejection {
            failure = rejection
        } else if trust == .community, elapsed > 2 * milliseconds {
            // JavaScriptCore cannot interrupt a running regular expression (catastrophic backtracking):
            // the limit only takes effect once it returns. A call that ran far past its budget still fails.
            failure = "time limit exceeded"
        } else if overBudget {
            failure = Self.cpuBudgetFailure
        } else {
            failure = nil
        }
        context.exception = nil
        pendingRejection = nil

        if let failure {
            recordFailure(failure, memory: overMemory)
        } else {
            status = .running
        }
        if stateChanged || status != previousStatus {
            publish()
        }
    }

    static let memoryFailure = "memory limit exceeded"
    static let cpuBudgetFailure = "cpu budget exceeded"

    /// Adds one call to the rolling CPU budget and reports whether the window's total went over it.
    /// Community scripts only; a script that keeps its queue busy with many just-in-limit timers fails here.
    private func noteCPUUsage(_ nanoseconds: UInt64) -> Bool {
        guard trust == .community, limits.cpuBudgetMilliseconds > 0, limits.cpuWindow > 0 else { return false }
        let now = DispatchTime.now().uptimeNanoseconds
        let window = UInt64(limits.cpuWindow * 1_000_000_000)
        cpuSamples.removeAll { now &- $0.finishedAt > window }
        cpuSamples.append(CPUSample(finishedAt: now, nanoseconds: nanoseconds))
        var total: UInt64 = 0
        for sample in cpuSamples { total &+= sample.nanoseconds }
        guard total > UInt64(limits.cpuBudgetMilliseconds) * 1_000_000 else { return false }
        cpuSamples.removeAll()
        return true
    }

    /// Token bucket for `host.fetch` (community scripts): `fetchRequestsPerMinute` requests per minute.
    private func consumeFetchToken() -> Bool {
        guard trust == .community, limits.fetchRequestsPerMinute > 0 else { return true }
        let capacity = Double(limits.fetchRequestsPerMinute)
        let now = DispatchTime.now().uptimeNanoseconds
        let seconds = Double(now &- fetchRefilledAt) / 1_000_000_000
        fetchRefilledAt = now
        fetchTokens = min(capacity, fetchTokens + seconds * capacity / 60)
        guard fetchTokens >= 1 else { return false }
        fetchTokens -= 1
        return true
    }

    /// Counts a suspension; repeated ones keep the instance failed instead of letting it resume and repeat.
    private func escalateIfRepeated(at now: Date, message: String) {
        guard trust == .community, limits.suspensionEscalationCount > 0 else { return }
        suspensionDates = suspensionDates.filter { now.timeIntervalSince($0) < limits.suspensionEscalationWindow }
        suspensionDates.append(now)
        guard suspensionDates.count >= limits.suspensionEscalationCount else { return }
        locked = true
        status = .failed(message)
    }

    /// Called from the watchdog's thread (or the end of a call) when this instance's call grew the footprint too far.
    private func memoryLimitExceeded() {
        memoryExceeded.withLock { $0 = true }
        // Reuse the time-limit termination path to stop the call that is still running.
        activeGroup.withLock { group in
            if let box = group { limiter.apply(seconds: 0.001, to: box.group, flag: termination) }
        }
    }

    private func recordFailure(_ message: String, memory: Bool = false) {
        let now = clock()
        failures = failures.filter { now.timeIntervalSince($0) < limits.failureWindow }
        failures.append(now)
        log("[\(envelope.manifest.id.rawValue)] script failed: \(message)")
        if memory {
            failures.removeAll()
            status = .suspended(until: now.addingTimeInterval(limits.suspension), reason: .memory)
            escalateIfRepeated(at: now, message: message)
        } else if failures.count >= limits.failureLimit {
            failures.removeAll()
            status = .suspended(until: now.addingTimeInterval(limits.suspension))
            escalateIfRepeated(at: now, message: message)
        } else {
            status = .failed(message)
        }
    }

    private func publish() {
        guard !isStopped else { return }
        continuation.yield(WidgetRuntimeUpdate(state: state, status: status))
    }

    private func teardown() {
        resumeSuspendedTimers()
        timers.forEach { $0.cancel() }
        timers.removeAll()
        timerHandlers.removeAll()
        timerIntervals.removeAll()
        actionHandler = nil
        settingsHandler = nil
        visibleHandler = nil
        eventHandlers.removeAll()
        stringify = nil
        parse = nil
        context = nil
        if let group {
            JSContextGroupRelease(group)
            self.group = nil
        }
    }

    // MARK: Context setup

    private func makeContext() -> Bool {
        let group = JSContextGroupCreate()
        let globalRef = JSGlobalContextCreateInGroup(group, nil)
        guard let group, let globalRef, let context = JSContext(jsGlobalContextRef: globalRef) else {
            if let globalRef { JSGlobalContextRelease(globalRef) }
            if let group { JSContextGroupRelease(group) }
            return false
        }
        JSGlobalContextRelease(globalRef)
        context.name = envelope.manifest.id.rawValue
        self.group = group
        self.context = context

        // Captured before the script runs so it cannot swap them out under the host.
        stringify = context.evaluateScript("JSON.stringify")
        parse = context.evaluateScript("JSON.parse")

        removeNonStandardGlobals(from: context)
        if trust == .community { installAllocationGuards(in: context) }
        installWidget(in: context)
        installHost(in: context)
        installConsole(in: context)
        installRejectionTracking(in: context)
        return true
    }

    private func removeNonStandardGlobals(from context: JSContext) {
        guard let global = context.globalObject,
              let names = context.evaluateScript("Object.getOwnPropertyNames(globalThis)")?.toArray() as? [String]
        else { return }
        for name in names where !Self.allowedBuiltinGlobals.contains(name) {
            global.deleteProperty(name as NSString)
        }
        context.exception = nil
    }

    /// Native built-ins can allocate gigabytes in one call, before the memory watchdog or the time limit can
    /// interrupt them. For community scripts these constructors and methods refuse oversized requests.
    private func installAllocationGuards(in context: JSContext) {
        _ = context.evaluateScript(Self.allocationGuardSource)
        context.exception = nil
    }

    static let allocationGuardSource = #"""
    (function (g) {
      "use strict";
      var MAX_BYTES = 16777216, MAX_ELEMENTS = 4194304, MAX_CHARS = 4194304;
      var RangeErr = g.RangeError, ProxyCtor = g.Proxy, define = g.Object.defineProperty;
      var construct = g.Reflect.construct, apply = g.Reflect.apply;
      var trunc = g.Math.trunc, max = g.Math.max, min = g.Math.min, toText = g.String;
      function refuse() { throw new RangeErr("allocation too large"); }
      function install(target, name, value) {
        define(target, name, { value: value, writable: true, enumerable: false, configurable: true });
      }
      function guardClass(name, inspect, inspectCall) {
        var original = g[name];
        if (typeof original !== "function") return;
        var handler = {
          construct: function (target, args, newTarget) {
            inspect(args, target);
            return construct(target, args, newTarget);
          }
        };
        if (inspectCall) {
          handler.apply = function (target, thisArg, args) {
            inspectCall(args);
            return apply(target, thisArg, args);
          };
        }
        var guarded = new ProxyCtor(original, handler);
        install(g, name, guarded);
        install(original.prototype, "constructor", guarded);
      }
      guardClass("ArrayBuffer", function (args) {
        if (+args[0] > MAX_BYTES) refuse();
        var options = args[1];
        if (options !== null && typeof options === "object" && +options.maxByteLength > MAX_BYTES) refuse();
      });
      var typedNames = ["Int8Array", "Uint8Array", "Uint8ClampedArray", "Int16Array", "Uint16Array", "Int32Array",
        "Uint32Array", "Float16Array", "Float32Array", "Float64Array", "BigInt64Array", "BigUint64Array"];
      typedNames.forEach(function (name) {
        guardClass(name, function (args, target) {
          var first = args[0];
          var width = target.BYTES_PER_ELEMENT;
          if (first !== null && (typeof first === "object" || typeof first === "function")) {
            if (+first.length * width > MAX_BYTES) refuse();
          } else if (+first * width > MAX_BYTES) {
            refuse();
          }
        });
      });
      guardClass("Array", function (args) {
        if (args.length === 1 && typeof args[0] === "number" && args[0] > MAX_ELEMENTS) refuse();
      }, function (args) {
        if (args.length === 1 && typeof args[0] === "number" && args[0] > MAX_ELEMENTS) refuse();
      });
      try { delete g.SharedArrayBuffer; } catch (e) {}

      var stringProto = g.String.prototype;
      var originalRepeat = stringProto.repeat;
      install(stringProto, "repeat", function repeat(count) {
        var text = this == null ? this : toText(this);
        var times = +count;
        if (text != null && times > 0 && text.length * times > MAX_CHARS) refuse();
        return apply(originalRepeat, text, [times]);
      });
      ["padStart", "padEnd"].forEach(function (name) {
        var original = stringProto[name];
        var guarded = name === "padStart"
          ? function padStart(maxLength, fillString) {
              if (+maxLength > MAX_CHARS) refuse();
              return apply(original, this, arguments);
            }
          : function padEnd(maxLength, fillString) {
              if (+maxLength > MAX_CHARS) refuse();
              return apply(original, this, arguments);
            };
        install(stringProto, name, guarded);
      });

      var arrayProto = g.Array.prototype;
      var originalFill = arrayProto.fill;
      function relative(value, length) {
        var n = trunc(+value) || 0;
        return n < 0 ? max(length + n, 0) : min(n, length);
      }
      install(arrayProto, "fill", function fill(value) {
        var length = trunc(+this.length) || 0;
        length = min(max(length, 0), 9007199254740991);
        var start = relative(arguments[1], length);
        var end = arguments[2] === undefined ? length : relative(arguments[2], length);
        if (end - start > MAX_ELEMENTS) refuse();
        return apply(originalFill, this, arguments);
      });
      var originalJoin = arrayProto.join;
      install(arrayProto, "join", function join(separator) {
        var count = trunc(+this.length) || 0;
        var width = separator === undefined ? 1 : toText(separator).length;
        if (count > 1 && width * (count - 1) > MAX_CHARS) refuse();
        return apply(originalJoin, this, arguments);
      });
    })(globalThis);
    """#

    private func installWidget(in context: JSContext) {
        guard let widget = JSValue(newObjectIn: context), let storage = JSValue(newObjectIn: context) else { return }

        let setState: @convention(block) (JSValue) -> Void = { [weak self] value in
            self?.setState(value)
        }
        let onAction: @convention(block) (JSValue) -> Void = { [weak self] handler in
            self?.actionHandler = Self.isFunction(handler) ? handler : nil
        }
        let onSettings: @convention(block) (JSValue) -> Void = { [weak self] handler in
            self?.settingsHandler = Self.isFunction(handler) ? handler : nil
        }
        let onVisible: @convention(block) (JSValue) -> Void = { [weak self] handler in
            self?.visibleHandler = Self.isFunction(handler) ? handler : nil
        }
        let every: @convention(block) (JSValue, JSValue) -> Void = { [weak self] seconds, handler in
            self?.addTimer(seconds: seconds, handler: handler)
        }
        let readSettings: @convention(block) () -> JSValue? = { [weak self] in
            guard let self else { return nil }
            return makeJS(.object(settings))
        }
        let storageGet: @convention(block) () -> JSValue? = { [weak self] in
            guard let self else { return nil }
            return makeJS(bridge.loadStorage())
        }
        let storageSet: @convention(block) (JSValue) -> Void = { [weak self] value in
            self?.saveStorage(value)
        }

        widget.setObject(setState, forKeyedSubscript: "setState" as NSString)
        widget.setObject(onAction, forKeyedSubscript: "onAction" as NSString)
        widget.setObject(onSettings, forKeyedSubscript: "onSettings" as NSString)
        widget.setObject(onVisible, forKeyedSubscript: "onVisible" as NSString)
        widget.setObject(every, forKeyedSubscript: "every" as NSString)
        storage.setObject(storageGet, forKeyedSubscript: "get" as NSString)
        storage.setObject(storageSet, forKeyedSubscript: "set" as NSString)
        widget.setObject(storage, forKeyedSubscript: "storage" as NSString)
        // `widget.settings` is a live, read-only view of the current settings.
        widget.defineProperty("settings" as NSString, descriptor: [
            JSPropertyDescriptorGetKey: JSValue(object: readSettings, in: context) as Any,
            JSPropertyDescriptorEnumerableKey: true
        ])
        context.setObject(widget, forKeyedSubscript: "widget" as NSString)
    }

    private func installHost(in context: JSContext) {
        guard let host = JSValue(newObjectIn: context) else { return }
        let call: @convention(block) (JSValue, JSValue, JSValue) -> JSValue? = { [weak self] name, method, arguments in
            self?.callCapability(name: name, method: method, arguments: arguments)
        }
        let fetch: @convention(block) (JSValue, JSValue) -> JSValue? = { [weak self] url, options in
            self?.fetch(url: url, options: options)
        }
        let on: @convention(block) (JSValue, JSValue, JSValue) -> Void = { [weak self] capability, event, handler in
            self?.addEventHandler(capability: capability, event: event, handler: handler)
        }
        host.setObject(call, forKeyedSubscript: "call" as NSString)
        host.setObject(fetch, forKeyedSubscript: "fetch" as NSString)
        host.setObject(on, forKeyedSubscript: "on" as NSString)
        context.setObject(host, forKeyedSubscript: "host" as NSString)
    }

    /// Counts promise rejections nobody handled (also a throw inside a `.then` callback) as failures.
    /// Uses JavaScriptCore's unhandled-rejection hook, looked up at runtime; without it they stay uncounted.
    private func installRejectionTracking(in context: JSContext) {
        guard let setCallback = SystemRejectionHook.function else { return }
        // JavaScriptCore calls the hook with (promise, reason); the reason is the second argument.
        let track: @convention(block) (JSValue, JSValue) -> Void = { [weak self] _, reason in
            self?.noteUnhandledRejection(reason)
        }
        guard let function = JSValue(object: track, in: context) else { return }
        var exception: JSValueRef?
        setCallback(context.jsGlobalContextRef, function.jsValueRef, &exception)
    }

    private func noteUnhandledRejection(_ reason: JSValue) {
        var text = "rejection"
        if reason.isObject, let message = reason.objectForKeyedSubscript("message"), message.isString {
            text = message.toString() ?? text
        } else if let described = reason.toString() {
            text = described
        }
        context?.exception = nil
        let message = Self.truncated("unhandled promise rejection: \(text)")
        if inEntry {
            if pendingRejection == nil { pendingRejection = message }
        } else if !isStopped {
            recordFailure(message)
            publish()
        }
    }

    private func installConsole(in context: JSContext) {
        guard let console = JSValue(newObjectIn: context) else { return }
        let logLine: @convention(block) () -> Void = { [weak self] in
            guard let self else { return }
            let arguments = (JSContext.currentArguments() as? [JSValue]) ?? []
            logLinesThisEntry += 1
            guard logLinesThisEntry <= Self.maximumLogLinesPerEntry else { return }
            log(Self.truncated(arguments.map(describe).joined(separator: " ")))
        }
        console.setObject(logLine, forKeyedSubscript: "log" as NSString)
        // Replaces JavaScriptCore's built-in console (which reaches the Web Inspector) entirely.
        context.setObject(console, forKeyedSubscript: "console" as NSString)
    }

    // MARK: widget.*

    private func setState(_ value: JSValue) {
        guard let json = makeJSON(value) else { return }
        guard case .object = json else {
            throwInScript("state must be an object")
            return
        }
        guard Self.encodedSize(of: json) <= limits.maximumStateBytes else {
            violate("state too large")
            return
        }
        if json != state {
            state = json
            stateChanged = true
        }
    }

    private func saveStorage(_ value: JSValue) {
        guard let json = makeJSON(value) else { return }
        guard Self.encodedSize(of: json) <= limits.maximumStorageBytes else {
            violate("storage too large")
            return
        }
        do {
            try bridge.saveStorage(json)
        } catch {
            throwInScript("storage unavailable: \(error.localizedDescription)")
        }
    }

    private func addTimer(seconds: JSValue, handler: JSValue) {
        guard Self.isFunction(handler) else {
            throwInScript("widget.every needs a function")
            return
        }
        guard timers.count < Self.maximumTimers else {
            throwInScript("too many timers")
            return
        }
        let requested = seconds.toDouble()
        let interval = requested.isFinite ? max(Self.minimumTimerSeconds, requested) : Self.minimumTimerSeconds
        let callback = QueueConfined(handler)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: Self.timerLeeway(interval))
        timer.setEventHandler { [weak self] in
            guard let self, !timersPaused else { return }
            runEntry(milliseconds: limits.callMilliseconds) { _ in
                _ = callback.value.call(withArguments: [])
            }
        }
        timers.append(timer)
        timerHandlers.append(callback)
        timerIntervals.append(interval)
        if !timersPaused { timer.resume() }
    }

    // MARK: host.*

    private func callCapability(name: JSValue, method: JSValue, arguments: JSValue) -> JSValue? {
        guard name.isString, method.isString else {
            return rejectedPromise("host.call needs a capability name and method")
        }
        let capability = name.toString() ?? ""
        let methodName = method.toString() ?? ""
        guard declaredCapabilities.contains(capability) else {
            return rejectedPromise("capability not declared: \(Self.truncated(capability))")
        }
        let payload = arguments.isUndefined ? .null : (makeJSON(arguments) ?? .null)
        let size = capability.utf8.count + methodName.utf8.count + Self.encodedSize(of: payload)
        guard size <= Self.maximumRequestBytes else {
            return rejectedPromise("arguments too large")
        }
        let bridge = bridge
        let userInitiated = lastActionAt.map { clock().timeIntervalSince($0) <= Self.userActionWindow } ?? false
        return promise(label: "host.call \(Self.truncated(capability)).\(Self.truncated(methodName))") {
            try await bridge.callCapability(capability, method: methodName, arguments: payload, userInitiated: userInitiated)
        }
    }

    private func addEventHandler(capability: JSValue, event: JSValue, handler: JSValue) {
        guard capability.isString, event.isString, Self.isFunction(handler),
              let name = capability.toString(), let eventName = event.toString() else {
            throwInScript("host.on needs a capability name, an event name and a function")
            return
        }
        guard declaredCapabilities.contains(name) else {
            throwInScript("capability not declared: \(Self.truncated(name))")
            return
        }
        let key = EventKey(capability: name, event: eventName)
        guard eventHandlers[key] != nil || eventHandlers.count < Self.maximumEventHandlers else {
            throwInScript("too many event handlers")
            return
        }
        eventHandlers[key] = handler
    }

    private func fetch(url: JSValue, options: JSValue) -> JSValue? {
        guard url.isString, let address = url.toString() else {
            return rejectedPromise("invalid url")
        }
        guard address.utf8.count <= Self.maximumRequestBytes else {
            return rejectedPromise("request too large")
        }
        guard let target = URL(string: address) else {
            return rejectedPromise("invalid url")
        }
        guard target.scheme?.lowercased() == "https" else {
            return rejectedPromise("only https requests are allowed")
        }
        guard let host = target.host?.lowercased(), allowedHosts.contains(host) else {
            return rejectedPromise("host not allowed: \(Self.truncated(target.host ?? ""))")
        }
        if let port = target.port, port != 443 {
            return rejectedPromise("only the default https port is allowed")
        }

        var method = "GET"
        var headers: [String: String] = [:]
        var body: String?
        var account: String?
        if options.isObject {
            if let value = options.objectForKeyedSubscript("method"), value.isString {
                method = value.toString().uppercased()
            }
            if let value = options.objectForKeyedSubscript("headers"), value.isObject {
                guard case .object(let fields)? = makeJSON(value) else {
                    return rejectedPromise("headers must be an object of strings")
                }
                for (key, field) in fields {
                    guard let text = field.stringValue else {
                        return rejectedPromise("headers must be an object of strings")
                    }
                    headers[key] = text
                }
            }
            if let value = options.objectForKeyedSubscript("body"), value.isString {
                body = value.toString()
            }
            if let value = options.objectForKeyedSubscript("account"), value.isString {
                account = value.toString()
            }
        }

        // Summed in steps: as one expression the Xcode 26.3 type checker gives up on it (CI).
        var size: Int = address.utf8.count + method.utf8.count
        size += body?.utf8.count ?? 0
        size += account?.utf8.count ?? 0
        for (key, value) in headers { size += key.utf8.count + value.utf8.count }
        guard size <= Self.maximumRequestBytes else {
            return rejectedPromise("request too large")
        }
        guard consumeFetchToken() else {
            return rejectedPromise("too many requests")
        }
        let request = WidgetFetchRequest(url: target, method: method, headers: headers, body: body, account: account)
        let bridge = bridge
        return promise(label: "host.fetch \(Self.truncated(target.host ?? ""))") {
            let response = try await bridge.fetch(request)
            return .object(["status": .number(Double(response.status)), "body": .string(response.body)])
        }
    }

    /// A promise settled on the engine queue once `work` finishes. Its callbacks run under the call limit.
    private func promise(label: String, _ work: @escaping @Sendable () async throws -> JSONValue) -> JSValue? {
        guard let context else { return nil }
        guard pendingRequests < Self.maximumPendingRequests else {
            return rejectedPromise("too many pending requests")
        }
        var settle: (resolve: JSValue, reject: JSValue)?
        let promise = JSValue(newPromiseIn: context) { resolve, reject in
            if let resolve, let reject { settle = (resolve, reject) }
        }
        guard let settle else { return promise }
        pendingRequests += 1
        let handlers = QueueConfined(settle)
        let id = UUID()
        // Registered under the lock before the task can finish and deregister itself.
        inFlight.withLock { tasks in
            tasks[id] = Task { [weak self] in
                let result: Result<JSONValue, any Error>
                do {
                    result = .success(try await work())
                } catch {
                    result = .failure(error)
                }
                guard let self else { return }
                _ = self.inFlight.withLock { $0.removeValue(forKey: id) }
                self.queue.async { [weak self] in
                    self?.settle(handlers.value, label: label, with: result)
                }
            }
        }
        // stop() may have drained the table just before this request was added.
        if isStopped {
            inFlight.withLock { $0.removeValue(forKey: id) }?.cancel()
        }
        return promise
    }

    private func settle(
        _ handlers: (resolve: JSValue, reject: JSValue),
        label: String,
        with result: Result<JSONValue, any Error>
    ) {
        pendingRequests -= 1
        if case .failure(let error) = result, !isStopped, !(timersPaused && Self.isUnavailable(error)) {
            log("[\(envelope.manifest.id.rawValue)] \(label) rejected: \(Self.truncated(Self.describe(error)))")
        }
        runEntry(milliseconds: limits.callMilliseconds) { [self] context in
            switch result {
            case .success(let value):
                _ = handlers.resolve.call(withArguments: [jsArgument(value)])
            case .failure(let error):
                let reason = JSValue(newErrorFromMessage: Self.truncated(error.localizedDescription), in: context)
                _ = handlers.reject.call(withArguments: [reason as Any])
            }
        }
    }

    private func rejectedPromise(_ message: String) -> JSValue? {
        guard let context else { return nil }
        let reason = JSValue(newErrorFromMessage: message, in: context)
        return JSValue(newPromiseRejectedWithReason: reason as Any, in: context)
    }

    // MARK: Conversion and errors

    /// JS → JSON through the original `JSON.stringify`, so the result is exactly what JSON can carry.
    /// Returns nil (with the script's exception left pending) when the value cannot be serialised.
    private func makeJSON(_ value: JSValue) -> JSONValue? {
        guard let stringify, let encoded = stringify.call(withArguments: [value]) else { return nil }
        guard context?.exception == nil else { return nil }
        guard encoded.isString, let text = encoded.toString() else {
            throwInScript("value is not JSON-serialisable")
            return nil
        }
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else {
            throwInScript("value is not JSON-serialisable")
            return nil
        }
        return json
    }

    /// JSON → JS through the original `JSON.parse`.
    private func makeJS(_ value: JSONValue) -> JSValue? {
        guard let parse, let data = try? JSONEncoder().encode(value) else { return nil }
        return parse.call(withArguments: [String(decoding: data, as: UTF8.self)])
    }

    /// A call argument; JSON `null` when the value cannot be converted.
    private func jsArgument(_ value: JSONValue) -> Any {
        makeJS(value) ?? NSNull()
    }

    private func describe(_ value: JSValue) -> String {
        if value.isString { return value.toString() ?? "" }
        if let stringify, let text = stringify.call(withArguments: [value]), text.isString {
            return text.toString() ?? ""
        }
        context?.exception = nil
        return value.toString() ?? ""
    }

    /// A host limit was broken: the entry fails with `message` even if the script catches the error.
    private func violate(_ message: String) {
        violation = message
        throwInScript(message)
    }

    private func throwInScript(_ message: String) {
        guard let context else { return }
        context.exception = JSValue(newErrorFromMessage: message, in: context)
    }

    private static func isFunction(_ value: JSValue) -> Bool {
        guard value.isObject, let context = value.context else { return false }
        return JSObjectIsFunction(context.jsGlobalContextRef, value.jsValueRef)
    }

    private static func message(of exception: JSValue) -> String {
        if exception.isObject,
           let message = exception.objectForKeyedSubscript("message"),
           message.isString,
           let text = message.toString() {
            return truncated(text)
        }
        return truncated(exception.toString() ?? "script error")
    }

    /// Cuts script-controlled text to `maximumMessageBytes` UTF-8 bytes on a character boundary.
    static func truncated(_ text: String) -> String {
        guard text.utf8.count > maximumMessageBytes else { return text }
        let marker = "…"
        var result = ""
        var bytes = 0
        for character in text {
            let length = character.utf8.count
            guard bytes + length <= maximumMessageBytes - marker.utf8.count else { break }
            result.append(character)
            bytes += length
        }
        return result + marker
    }

    /// A capability that is not running (paused while the dashboard is hidden): expected, not worth a log line.
    private static func isUnavailable(_ error: any Error) -> Bool {
        guard let error = error as? WidgetCapabilityError, case .unavailable = error else { return false }
        return true
    }

    private static func describe(_ error: any Error) -> String {
        if let error = error as? WidgetCapabilityError { return String(describing: error) }
        return error.localizedDescription
    }

    private static func encodedSize(of value: JSONValue) -> Int {
        (try? JSONEncoder().encode(value).count) ?? .max
    }
}

private struct CPUSample {
    let finishedAt: UInt64
    let nanoseconds: UInt64
}

private struct EventKey: Hashable {
    let capability: String
    let event: String
}

/// Carries a JavaScriptCore value across a `Sendable` boundary. Only ever read on the engine queue.
private final class QueueConfined<Value>: @unchecked Sendable {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

struct WidgetScriptMeasurements: Sendable {
    let loadMilliseconds: Int
    let maxCallMilliseconds: Int
    let stateBytes: Int
}

/// `JSGlobalContextSetUnhandledRejectionCallback` is exported by JavaScriptCore but is not in the public headers.
private enum SystemRejectionHook {
    typealias SetCallback = @convention(c) (JSGlobalContextRef?, JSObjectRef?, UnsafeMutablePointer<JSValueRef?>?) -> Void

    static let function: SetCallback? = {
        let name = "JSGlobalContextSetUnhandledRejectionCallback"
        let image = dlopen("/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore", RTLD_NOW)
        let symbol = image.flatMap { dlsym($0, name) }
            ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) // RTLD_DEFAULT
        return symbol.map { unsafeBitCast($0, to: SetCallback.self) }
    }()
}

private struct GroupBox: @unchecked Sendable {
    let group: JSContextGroupRef

    init(_ group: JSContextGroupRef) {
        self.group = group
    }
}
