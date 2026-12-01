import Foundation
import MacMaxxingCore
import MacMaxxingNetworkGuardShared
import MacMaxxingWidgetRuntime

/// What the network guard engine can do right now (the strings `network.control` reports).
enum NetworkGuardEngineState: String, Equatable, Sendable {
    /// This build has no system extension (no signing profile with Network Extension rights).
    case unavailable
    /// The extension is installed but waits for the user's approval in System Settings.
    case needsApproval
    /// Not activated yet, or its filter is switched off.
    case disabled
    case ready
}

/// The engine behind `network.control`: the system extension, its filter and proxy configuration
/// and the XPC channel that carries the rules. A protocol so tests use a fake.
protocol NetworkGuardEngineControlling: AnyObject, Sendable {
    /// The last known state; never blocks.
    var state: NetworkGuardEngineState { get }
    /// Re-reads the state from the system.
    func refresh() async -> NetworkGuardEngineState
    /// Activates the extension (may need the user's approval) and switches the filter on.
    func enable() async -> NetworkGuardEngineState
    /// Makes the engine enforce `rules`; applied once the engine is ready if it is not yet.
    func apply(_ rules: NetworkGuardRules) async
    /// Called when the state changes (any thread).
    func setStateHandler(_ handler: @escaping @Sendable (NetworkGuardEngineState) -> Void)
}

enum NetworkControlCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)
    case protectedApp
    case storageFailed

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let detail): return detail
        case .protectedApp: return "MacMaxxing itself cannot be blocked or limited"
        case .storageFailed: return "The rules could not be saved"
        }
    }
}

/// `network.control` — block an app's internet or hold it to a speed limit.
///
/// `status()` → `{engine, rules: {<id>: {blocked, limitKBps?}}, blockCount, limitCount}`;
/// `setBlocked({id, blocked})`, `setLimit({id, kbps | null})` and `enableEngine()` only run for a
/// user action. Rules are stored whether or not the engine is ready and applied once it is. The
/// capability reports a `changed` event after every rule or engine change.
final class NetworkControlCapability: WidgetCapability, @unchecked Sendable {
    static let name = "network.control"
    static let version = 1
    static let permission: WidgetPackageCapability? = .networkControl
    static let userActionMethods: Set<String> = ["setBlocked", "setLimit", "enableEngine"]
    static let maximumIDLength = 255
    /// The app itself is never blocked or limited: that would cut the control channel.
    static let protectedIDs: Set<String> = ["com.local.MacMaxxing"]
    static let maximumStoredBytes = 1_024 * 1_024

    private let engine: any NetworkGuardEngineControlling
    private let storageURL: URL?
    private let relay = CapabilityEventRelay()
    private let lock = NSLock()
    private var rules: NetworkGuardRules
    private var pushTail: Task<Void, Never>?

    init(engine: any NetworkGuardEngineControlling, storageURL: URL? = NetworkControlCapability.defaultStorageURL) {
        self.engine = engine
        self.storageURL = storageURL
        self.rules = Self.load(from: storageURL)
        engine.setStateHandler { [weak self] _ in self?.emitChanged() }
    }

    nonisolated static var defaultStorageURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("network-guard-rules.json")
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    func start() async {
        _ = await engine.refresh()
        await push().value
        emitChanged()
    }

    func stop() async {}

    /// The stored rules (host-side typed accessor; not a bridge method).
    var currentRules: NetworkGuardRules { lock.withLock { rules } }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "status":
            return Self.statusValue(engine: engine.state, rules: currentRules)
        case "setBlocked":
            let id = try Self.identifier(arguments)
            guard case .bool(let blocked)? = arguments["blocked"] else {
                throw NetworkControlCapabilityError.invalidArguments("setBlocked needs {id: string, blocked: boolean}")
            }
            try update(id) { $0.blocked = blocked }
            await push().value
            return .object(["ok": .bool(true)])
        case "setLimit":
            let id = try Self.identifier(arguments)
            let limit = try Self.limit(arguments)
            try update(id) { $0.limitKBps = limit }
            await push().value
            return .object(["ok": .bool(true)])
        case "enableEngine":
            let state = await engine.enable()
            await push().value
            emitChanged()
            return .object(["ok": .bool(state != .unavailable), "engine": .string(state.rawValue)])
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Arguments

    static func identifier(_ arguments: JSONValue) throws -> String {
        guard let id = arguments["id"]?.stringValue,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              id.count <= maximumIDLength
        else {
            throw NetworkControlCapabilityError.invalidArguments("id must be a non-empty string of at most \(maximumIDLength) characters")
        }
        guard !protectedIDs.contains(id) else { throw NetworkControlCapabilityError.protectedApp }
        return id
    }

    /// `kbps`: a whole number (clamped to `NetworkGuardRules.limitRange`) or null/missing to clear.
    static func limit(_ arguments: JSONValue) throws -> Int? {
        guard let raw = arguments["kbps"], raw != .null else { return nil }
        guard let number = raw.doubleValue, number.isFinite, number == number.rounded() else {
            throw NetworkControlCapabilityError.invalidArguments("setLimit needs {id: string, kbps: whole number | null}")
        }
        let range = NetworkGuardRules.limitRange
        return Int(min(max(number, Double(range.lowerBound)), Double(range.upperBound)))
    }

    static func statusValue(engine: NetworkGuardEngineState, rules: NetworkGuardRules) -> JSONValue {
        var entries: [String: JSONValue] = [:]
        for (id, rule) in rules.apps {
            var entry: [String: JSONValue] = ["blocked": .bool(rule.blocked)]
            if let limit = rule.limitKBps { entry["limitKBps"] = .number(Double(limit)) }
            entries[id] = .object(entry)
        }
        return .object([
            "engine": .string(engine.rawValue),
            "rules": .object(entries),
            "blockCount": .number(Double(rules.blockedCount)),
            "limitCount": .number(Double(rules.limitedCount))
        ])
    }

    // MARK: Rules

    private func update(_ id: String, _ change: (inout NetworkGuardRule) -> Void) throws {
        try lock.withLock {
            var next = rules
            var rule = next.rule(for: id)
            change(&rule)
            next.set(rule, for: id)
            guard next != rules else { return }
            try save(next)
            rules = next
        }
        emitChanged()
    }

    private func save(_ rules: NetworkGuardRules) throws {
        guard let storageURL else { return }
        do {
            try PrivateFileWriter.write(try rules.encoded(), to: storageURL)
        } catch {
            throw NetworkControlCapabilityError.storageFailed
        }
    }

    static func load(from url: URL?) -> NetworkGuardRules {
        guard let url, let data = try? BoundedFileReader.read(url, maximumBytes: maximumStoredBytes),
              let stored = try? NetworkGuardRules.decode(data)
        else { return NetworkGuardRules() }
        return NetworkGuardRules(apps: stored.apps.filter { !protectedIDs.contains($0.key) })
    }

    /// Pushes the newest rules to the engine, one push after the other so an older set never
    /// overwrites a newer one.
    private func push() -> Task<Void, Never> {
        lock.withLock {
            let engine = engine
            let previous = pushTail
            let task = Task { [weak self] in
                await previous?.value
                guard let self else { return }
                await engine.apply(self.currentRules)
            }
            pushTail = task
            return task
        }
    }

    private func emitChanged() {
        relay.emit(Self.name, "changed", Self.statusValue(engine: engine.state, rules: currentRules))
    }
}
