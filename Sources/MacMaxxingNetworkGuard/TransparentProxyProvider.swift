import Foundation
import MacMaxxingNetworkGuardShared
import Network
import NetworkExtension

/// Per-app token buckets (download and upload), shared by every flow of the app.
final class AppLimiter: @unchecked Sendable {
    let upload: TokenBucket
    let download: TokenBucket

    init(limitKBps: Int) {
        let rate = limitKBps * 1024
        upload = TokenBucket(bytesPerSecond: rate)
        download = TokenBucket(bytesPerSecond: rate)
    }

    func setLimit(kbps: Int) {
        let rate = kbps * 1024
        upload.setRate(bytesPerSecond: rate)
        download.setRate(bytesPerSecond: rate)
    }
}

/// Holds the limiters and the active flow count; follows rule changes.
final class LimiterRegistry: @unchecked Sendable {
    static let shared = LimiterRegistry()

    private let lock = NSLock()
    private var limiters: [String: AppLimiter] = [:]
    private var active = 0

    private init() {
        GuardRuleStore.shared.observe { [weak self] rules in self?.apply(rules) }
    }

    private func apply(_ rules: NetworkGuardRules) {
        lock.withLock {
            var next: [String: AppLimiter] = [:]
            for (key, rule) in rules.apps {
                guard let kbps = rule.limitKBps else { continue }
                if let existing = limiters[key] {
                    existing.setLimit(kbps: kbps)
                    next[key] = existing
                } else {
                    next[key] = AppLimiter(limitKBps: kbps)
                }
            }
            limiters = next
        }
    }

    func limiter(forKey key: String, limitKBps: Int) -> AppLimiter {
        lock.withLock {
            if let existing = limiters[key] { return existing }
            let created = AppLimiter(limitKBps: limitKBps)
            limiters[key] = created
            return created
        }
    }

    func flowOpened() { updateActive(+1) }
    func flowClosed() { updateActive(-1) }

    private func updateActive(_ delta: Int) {
        let value = lock.withLock { () -> Int in
            active = max(active + delta, 0)
            return active
        }
        GuardRuleStore.shared.setProxiedFlows(value)
    }
}

/// Relays the flows of rate-limited apps; every other flow is left to the system.
@objc(TransparentProxyProvider)
final class TransparentProxyProvider: NETransparentProxyProvider, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.MacMaxxing.NetworkGuard.proxy")
    private let relayLock = NSLock()
    /// Cancel closures of live relays; the closures also keep the relays alive.
    private var relays: [ObjectIdentifier: @Sendable () -> Void] = [:]

    override func startProxy(options: [String: Any]? = nil, completionHandler: @escaping (Error?) -> Void) {
        _ = LimiterRegistry.shared
        let settings = NETransparentProxyNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        settings.includedNetworkRules = [.anyOutbound(.TCP), .anyOutbound(.UDP)]
        // Flow relaying needs the macOS 15 endpoint APIs; on macOS 14 the proxy claims no flows.
        if #unavailable(macOS 15.0) { settings.includedNetworkRules = [] }
        let handler = UncheckedBox(completionHandler)
        setTunnelNetworkSettings(settings) { error in handler.value(error) }
    }

    override func stopProxy(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        let all = relayLock.withLock { () -> [@Sendable () -> Void] in
            let values = Array(relays.values)
            relays.removeAll()
            return values
        }
        for cancel in all { cancel() }
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        let resolver = FlowAppResolver.shared
        let resolved = resolver.resolve(flow: flow)
        if resolver.isExempt(resolved) { return false }
        guard let match = resolver.match(resolved, in: GuardRuleStore.shared.current),
              !match.rule.blocked, let kbps = match.rule.limitKBps
        else { return false }
        let limiter = LimiterRegistry.shared.limiter(forKey: match.key, limitKBps: kbps)

        guard #available(macOS 15.0, *) else { return false }
        if let tcp = flow as? NEAppProxyTCPFlow {
            guard let (host, port) = EndpointInfo.hostAndPort(tcp.remoteFlowEndpoint) else { return false }
            let relay = TCPRelay(flow: tcp, host: host, port: port, limiter: limiter) { [weak self] relay in
                self?.remove(relay)
            }
            track(relay, cancel: { relay.cancel() })
            relay.start()
            return true
        }
        if let udp = flow as? NEAppProxyUDPFlow {
            let relay = UDPRelay(flow: udp, limiter: limiter) { [weak self] relay in
                self?.remove(relay)
            }
            track(relay, cancel: { relay.cancel() })
            relay.start()
            return true
        }
        return false
    }

    private func track(_ relay: AnyObject, cancel: @escaping @Sendable () -> Void) {
        relayLock.withLock { relays[ObjectIdentifier(relay)] = cancel }
        LimiterRegistry.shared.flowOpened()
    }

    private func remove(_ relay: AnyObject) {
        let removed = relayLock.withLock { relays.removeValue(forKey: ObjectIdentifier(relay)) != nil }
        if removed { LimiterRegistry.shared.flowClosed() }
    }
}

/// Wraps a non-Sendable value that is only called once from another queue.
final class UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

extension NENetworkRule {
    /// Any remote and local address, outbound only.
    static func anyOutbound(_ proto: NENetworkRule.`Protocol`) -> NENetworkRule {
        if #available(macOS 15.0, *) {
            return NENetworkRule(
                remoteNetworkEndpoint: nil, remotePrefix: 0, localNetworkEndpoint: nil, localPrefix: 0,
                protocol: proto, direction: .outbound
            )
        }
        return NENetworkRule(
            __remoteNetwork: nil, remotePrefix: 0, localNetwork: nil, localPrefix: 0,
            protocol: proto, direction: .outbound
        )
    }
}

/// Reads host and port out of the endpoints the flows report.
enum EndpointInfo {
    static func hostAndPort(_ endpoint: NWEndpoint?) -> (String, NWEndpoint.Port)? {
        guard case let .hostPort(host, port)? = endpoint else { return nil }
        switch host {
        case .name(let name, _): return (name, port)
        case .ipv4(let address): return ("\(address)", port)
        case .ipv6(let address): return ("\(address)", port)
        @unknown default: return nil
        }
    }
}

// MARK: - TCP

/// Pumps one TCP flow to a Network.framework connection, delaying chunks to fit the app's buckets.
/// All state is touched on `queue`.
@available(macOS 15.0, *)
final class TCPRelay: @unchecked Sendable {
    private let flow: NEAppProxyTCPFlow
    private let connection: NWConnection
    private let limiter: AppLimiter
    private let queue = DispatchQueue(label: "com.local.MacMaxxing.NetworkGuard.tcp")
    private let onFinish: @Sendable (TCPRelay) -> Void
    private var uploadDone = false
    private var downloadDone = false
    private var finished = false

    init(flow: NEAppProxyTCPFlow, host: String, port: NWEndpoint.Port, limiter: AppLimiter,
         onFinish: @escaping @Sendable (TCPRelay) -> Void) {
        self.flow = flow
        self.limiter = limiter
        self.onFinish = onFinish
        self.connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready:
                flow.open(withLocalFlowEndpoint: nil) { [self] error in
                    queue.async { [self] in
                        if error != nil { finish(error: error) } else { pumpUpload(); pumpDownload() }
                    }
                }
            case .failed(let error):
                finish(error: error)
            case .cancelled:
                break
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func cancel() { queue.async { [self] in finish(error: nil) } }

    // Client -> server.
    private func pumpUpload() {
        flow.readData { [self] data, error in
            queue.async { [self] in
                guard !finished else { return }
                if error != nil { finish(error: error); return }
                guard let data, !data.isEmpty else {
                    connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
                    uploadDone = true
                    checkDone()
                    return
                }
                let delay = limiter.upload.reserve(data.count)
                queue.asyncAfter(deadline: .now() + delay) { [self] in
                    guard !finished else { return }
                    connection.send(content: data, completion: .contentProcessed { [self] error in
                        queue.async { [self] in
                            if let error { finish(error: error) } else { pumpUpload() }
                        }
                    })
                }
            }
        }
    }

    // Server -> client.
    private func pumpDownload() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, isComplete, error in
            queue.async { [self] in
                guard !finished else { return }
                if let error { finish(error: error); return }
                let chunk = data ?? Data()
                let deliver: @Sendable () -> Void = { [self] in
                    guard !finished else { return }
                    if chunk.isEmpty {
                        if isComplete { downloadEnded() } else { pumpDownload() }
                        return
                    }
                    flow.write(chunk) { [self] error in
                        queue.async { [self] in
                            if error != nil { finish(error: error) } else if isComplete { downloadEnded() } else { pumpDownload() }
                        }
                    }
                }
                if chunk.isEmpty {
                    deliver()
                } else {
                    queue.asyncAfter(deadline: .now() + limiter.download.reserve(chunk.count), execute: deliver)
                }
            }
        }
    }

    private func downloadEnded() {
        flow.closeWriteWithError(nil)
        downloadDone = true
        checkDone()
    }

    private func checkDone() {
        if uploadDone && downloadDone { finish(error: nil) }
    }

    private func finish(error: Error?) {
        guard !finished else { return }
        finished = true
        flow.closeReadWithError(error)
        flow.closeWriteWithError(error)
        connection.cancel()
        onFinish(self)
    }
}

// MARK: - UDP

/// Relays one UDP flow: one `NWConnection` per remote endpoint, datagrams delayed by the buckets.
/// All state is touched on `queue`.
@available(macOS 15.0, *)
final class UDPRelay: @unchecked Sendable {
    private let flow: NEAppProxyUDPFlow
    private let limiter: AppLimiter
    private let queue = DispatchQueue(label: "com.local.MacMaxxing.NetworkGuard.udp")
    private let onFinish: @Sendable (UDPRelay) -> Void
    private var connections: [String: NWConnection] = [:]
    private var finished = false

    init(flow: NEAppProxyUDPFlow, limiter: AppLimiter, onFinish: @escaping @Sendable (UDPRelay) -> Void) {
        self.flow = flow
        self.limiter = limiter
        self.onFinish = onFinish
    }

    func start() {
        flow.open(withLocalFlowEndpoint: nil) { [self] error in
            queue.async { [self] in
                if error != nil { finish(error: error) } else { readLoop() }
            }
        }
    }

    func cancel() { queue.async { [self] in finish(error: nil) } }

    private func readLoop() {
        flow.readDatagrams { [self] pairs, error in
            queue.async { [self] in
                guard !finished else { return }
                if error != nil { finish(error: error); return }
                guard let pairs, !pairs.isEmpty else { finish(error: nil); return }
                for (datagram, endpoint) in pairs {
                    guard let (host, port) = EndpointInfo.hostAndPort(endpoint),
                          let connection = connection(host: host, port: port, flowEndpoint: endpoint) else { continue }
                    let delay = limiter.upload.reserve(datagram.count)
                    queue.asyncAfter(deadline: .now() + delay) { [self] in
                        guard !finished else { return }
                        connection.send(content: datagram, completion: .contentProcessed { _ in })
                    }
                }
                readLoop()
            }
        }
    }

    private func connection(host: String, port: NWEndpoint.Port, flowEndpoint: NWEndpoint) -> NWConnection? {
        let key = "\(host):\(port.rawValue)"
        if let existing = connections[key] { return existing }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .udp)
        connections[key] = connection
        connection.stateUpdateHandler = { [self] state in
            if case .failed = state {
                queue.async { [self] in
                    connections[key] = nil
                    connection.cancel()
                }
            }
        }
        connection.start(queue: queue)
        receive(on: connection, from: flowEndpoint)
        return connection
    }

    private func receive(on connection: NWConnection, from endpoint: NWEndpoint) {
        connection.receiveMessage { [self] data, _, _, error in
            queue.async { [self] in
                guard !finished else { return }
                if error != nil { return }
                if let data, !data.isEmpty {
                    let delay = limiter.download.reserve(data.count)
                    queue.asyncAfter(deadline: .now() + delay) { [self] in
                        guard !finished else { return }
                        flow.writeDatagrams([(data, endpoint)]) { _ in }
                    }
                }
                receive(on: connection, from: endpoint)
            }
        }
    }

    private func finish(error: Error?) {
        guard !finished else { return }
        finished = true
        flow.closeReadWithError(error)
        flow.closeWriteWithError(error)
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        onFinish(self)
    }
}

extension NENetworkRule {
    /// Any remote and local address, any protocol, both directions.
    static func anyTraffic() -> NENetworkRule {
        if #available(macOS 15.0, *) {
            return NENetworkRule(
                remoteNetworkEndpoint: nil, remotePrefix: 0, localNetworkEndpoint: nil, localPrefix: 0,
                protocol: .any, direction: .any
            )
        }
        return NENetworkRule(
            __remoteNetwork: nil, remotePrefix: 0, localNetwork: nil, localPrefix: 0,
            protocol: .any, direction: .any
        )
    }
}
