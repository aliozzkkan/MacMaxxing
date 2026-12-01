import Darwin
import Foundation
import MacMaxxingNetworkGuardShared
import NetworkExtension

/// The rules this extension process enforces. The filter and proxy providers run in the same
/// process, so they share one store. Rules persist to disk and survive restarts of the extension.
final class GuardRuleStore: @unchecked Sendable {
    static let shared = GuardRuleStore()

    static let directoryPath = "/Library/Application Support/com.local.MacMaxxing.NetworkGuard"
    static let hostBundleIdentifier = "com.local.MacMaxxing"

    private let lock = NSLock()
    private var rules = NetworkGuardRules()
    private var observers: [UUID: @Sendable (NetworkGuardRules) -> Void] = [:]
    private var dropped = 0
    private var proxied = 0
    private let fileURL: URL
    private let observerQueue = DispatchQueue(label: "com.local.MacMaxxing.NetworkGuard.rules-observers")

    init(directory: String = GuardRuleStore.directoryPath) {
        fileURL = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent("rules.json")
        load()
    }

    // MARK: Rules

    var current: NetworkGuardRules { lock.withLock { rules } }

    /// Replaces every rule, persists them and tells the observers.
    func replace(with newRules: NetworkGuardRules) {
        let (changed, snapshot, targets): (Bool, NetworkGuardRules, [@Sendable (NetworkGuardRules) -> Void]) = lock.withLock {
            let normalized = NetworkGuardRules(apps: newRules.apps)
            let changed = normalized != rules
            rules = normalized
            return (changed, normalized, Array(observers.values))
        }
        guard changed else { return }
        persist(snapshot)
        observerQueue.async { for observer in targets { observer(snapshot) } }
    }

    /// Registers a change observer; it is called once at once with the current rules.
    @discardableResult
    func observe(_ handler: @escaping @Sendable (NetworkGuardRules) -> Void) -> UUID {
        let id = UUID()
        let snapshot: NetworkGuardRules = lock.withLock {
            observers[id] = handler
            return rules
        }
        observerQueue.async { handler(snapshot) }
        return id
    }

    func removeObserver(_ id: UUID) {
        lock.withLock { observers[id] = nil }
    }

    // MARK: Counters

    func noteDropped() { lock.withLock { dropped += 1 } }
    func setProxiedFlows(_ count: Int) { lock.withLock { proxied = count } }

    func status() -> NetworkGuardStatus {
        lock.withLock {
            NetworkGuardStatus(
                rulesVersion: rules.version,
                blockedCount: rules.blockedCount,
                limitedCount: rules.limitedCount,
                droppedFlows: dropped,
                proxiedFlows: proxied
            )
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? NetworkGuardRules.decode(data) else { return }
        rules = decoded
    }

    private func persist(_ snapshot: NetworkGuardRules) {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let data = try snapshot.encoded()
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            NSLog("MacMaxxing Network Guard: rules could not be saved: \(error)")
        }
    }
}

/// Resolves the app a flow belongs to and finds its rule.
final class FlowAppResolver: @unchecked Sendable {
    static let shared = FlowAppResolver()

    struct Resolved: Sendable {
        var identity: NetworkAppIdentity?
        var signingIdentifier: String?
        var pid: pid_t?
        /// The process passed dynamic validation against the host app's designated requirement.
        var isHostVerified = false
    }

    private struct CacheEntry {
        let identity: NetworkAppIdentity
        let isHostVerified: Bool
        let expires: TimeInterval
    }

    private let lock = NSLock()
    /// Keyed by (pid, pidversion): a reused pid or an `exec` gets a fresh entry.
    private var cache: [AuditTokenIdentity: CacheEntry] = [:]
    private let ttl: TimeInterval = 30
    private let capacity = 512
    private let ownPID = getpid()
    /// nil on ad-hoc builds: then no flow is exempt except this process's own.
    private let hostRequirement = CodeSignature.hostRequirement(
        bundleIdentifier: GuardRuleStore.hostBundleIdentifier,
        team: GuardXPCListenerDelegate.ownTeamIdentifier()
    )

    func resolve(auditTokenData: Data?, signingIdentifier: String?) -> Resolved {
        var result = Resolved(identity: nil, signingIdentifier: signingIdentifier, pid: nil)
        if let token = AuditTokenIdentity(data: auditTokenData), let auditTokenData {
            result.pid = token.pid
            if let entry = entry(for: token, tokenData: auditTokenData) {
                result.identity = entry.identity
                result.isHostVerified = entry.isHostVerified
            }
        }
        return result
    }

    func resolve(flow: NEFilterFlow) -> Resolved {
        resolve(auditTokenData: flow.sourceAppAuditToken, signingIdentifier: nil)
    }

    func resolve(flow: NEAppProxyFlow) -> Resolved {
        resolve(auditTokenData: flow.metaData.sourceAppAuditToken, signingIdentifier: flow.metaData.sourceAppSigningIdentifier)
    }

    static func pid(fromAuditToken data: Data?) -> pid_t? {
        AuditTokenIdentity(data: data)?.pid
    }

    private func entry(for token: AuditTokenIdentity, tokenData: Data) -> CacheEntry? {
        let now = ProcessInfo.processInfo.systemUptime
        if let entry = lock.withLock({ cache[token] }), entry.expires > now { return entry }
        let pid = token.pid
        var nameBuffer = [CChar](repeating: 0, count: 256)
        proc_name(pid, &nameBuffer, UInt32(nameBuffer.count))
        let processName = String(decoding: nameBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        guard let path = NetworkAppIdentity.executablePath(pid: pid) else { return nil }
        let signing = CodeSignature.signingInfo(auditToken: tokenData)
        let resolved = NetworkAppIdentity.resolve(
            executablePath: path,
            processName: processName.isEmpty ? "pid-\(pid)" : processName,
            signing: signing
        )
        let verified = hostRequirement.map { CodeSignature.satisfies(auditToken: tokenData, requirement: $0) } ?? false
        let entry = CacheEntry(identity: resolved, isHostVerified: verified, expires: now + ttl)
        lock.withLock {
            if cache.count >= capacity {
                cache = cache.filter { $0.value.expires > now }
                if cache.count >= capacity { cache.removeAll() }
            }
            cache[token] = entry
        }
        return entry
    }

    /// True for this extension's own process and the MacMaxxing app, which are never restricted.
    /// The app is recognised only by a cryptographic match of its audit token against its
    /// designated requirement (bundle id + team id), never by Info.plist metadata.
    func isExempt(_ resolved: Resolved) -> Bool {
        resolved.pid == ownPID || resolved.isHostVerified
    }

    /// The key of `rules.apps` that applies to this flow's app, with its rule.
    func match(_ resolved: Resolved, in rules: NetworkGuardRules) -> (key: String, rule: NetworkGuardRule)? {
        if let id = resolved.identity?.id, let rule = rules.apps[id] { return (id, rule) }
        if let signing = resolved.signingIdentifier {
            if let rule = rules.apps[signing] { return (signing, rule) }
            for (key, rule) in rules.apps where signing.hasPrefix(key + ".") { return (key, rule) }
        }
        return nil
    }
}
