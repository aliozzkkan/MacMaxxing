import Foundation
import Network

/// A tiny HTTP/1.1 server on `Network.framework`, bound to 127.0.0.1 only.
/// One request per connection (`Connection: close`), capped header/body sizes, an idle timeout and
/// at most `maxConnections` simultaneous connections.
final class MCPHTTPServer: @unchecked Sendable {
    static let maxConnections = 8
    static let idleTimeout: TimeInterval = 15
    static let totalTimeout: TimeInterval = 60

    private let handler: MCPRequestHandler
    private let queue = DispatchQueue(label: "io.appnor.macmaxxing.mcp-server")
    private let lock = NSLock()
    private var listener: NWListener?
    private var gate: ListenerCancelGate?
    private var connections: [ObjectIdentifier: MCPConnection] = [:]

    init(handler: MCPRequestHandler) { self.handler = handler }

    var activeConnectionCount: Int { lock.withLock { connections.count } }

    enum StartError: Error { case failed(String) }

    /// Resolves once the listener's socket is really released (its `.cancelled` state arrived), so a
    /// restart can bind the same port again without address reuse.
    struct Closure: Sendable {
        fileprivate let gate: ListenerCancelGate?
        /// Waits for the release, but never longer than `timeout` seconds.
        func wait(timeout: TimeInterval = 3) async { await gate?.wait(timeout: timeout) }
    }

    /// Starts listening on `port` (0 = pick a free one) and returns the port actually bound.
    func start(port: UInt16) async throws -> UInt16 {
        await stop().wait()
        let parameters = NWParameters.tcp
        // Reuse only lets us rebind a port whose old connections are in TIME_WAIT (every request
        // ends with the server closing first). Without it a restart soon after MCP traffic would move
        // to a new port and break the clients' saved configuration. It does not let another process
        // bind while we listen; start() still waits for the previous listener to be fully cancelled.
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        let gate = ListenerCancelGate()
        lock.withLock { self.listener = listener; self.gate = gate }

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.take() {
                        if let bound = listener.port?.rawValue { continuation.resume(returning: bound) }
                        else { continuation.resume(throwing: StartError.failed("no port")) }
                    }
                case .failed(let error):
                    listener.cancel()
                    if once.take() { continuation.resume(throwing: StartError.failed("\(error)")) }
                case .cancelled:
                    gate.fire()
                    if once.take() { continuation.resume(throwing: StartError.failed("cancelled")) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    /// Cancels the listener and every connection at once. The returned value can be awaited until
    /// the listener socket is actually closed.
    @discardableResult
    func stop() -> Closure {
        lock.lock()
        let listener = self.listener
        let gate = self.gate
        let open = Array(connections.values)
        self.listener = nil
        self.gate = nil
        connections = [:]
        lock.unlock()
        // The state handler stays installed so `.cancelled` still reaches the gate (and fails a
        // start() that is still waiting for `.ready`).
        listener?.cancel()
        for connection in open { connection.cancel() }
        return Closure(gate: listener == nil ? nil : gate)
    }

    private func accept(_ nwConnection: NWConnection) {
        lock.lock()
        let full = connections.count >= Self.maxConnections
        lock.unlock()
        if full {
            nwConnection.start(queue: queue)
            nwConnection.send(content: MCPHTTPResponse.empty(503, extra: ["Retry-After": "1"]).serialized(),
                              contentContext: .finalMessage, isComplete: true,
                              completion: .contentProcessed { _ in nwConnection.cancel() })
            return
        }
        let connection = MCPConnection(connection: nwConnection, handler: handler, queue: queue)
        let key = ObjectIdentifier(connection)
        lock.lock(); connections[key] = connection; lock.unlock()
        connection.onClose = { [weak self] in
            self?.lock.lock(); self?.connections[key] = nil; self?.lock.unlock()
        }
        connection.start()
    }
}

fileprivate final class ListenerCancelGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func fire() {
        lock.lock()
        done = true
        let pending = waiters
        waiters = []
        lock.unlock()
        for waiter in pending { waiter.resume() }
    }

    func wait(timeout: TimeInterval) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if done { lock.unlock(); continuation.resume(); return }
            waiters.append(continuation)
            lock.unlock()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in self?.fire() }
        }
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var taken = false
    func take() -> Bool { lock.lock(); defer { lock.unlock() }; if taken { return false }; taken = true; return true }
}

/// All mutable state is confined to the server's serial queue.
private final class MCPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let handler: MCPRequestHandler
    private let queue: DispatchQueue
    private var parser = MCPHTTPRequestParser()
    private var idleTimer: DispatchWorkItem?
    private var totalTimer: DispatchWorkItem?
    private var finished = false
    var onClose: (@Sendable () -> Void)?

    init(connection: NWConnection, handler: MCPRequestHandler, queue: DispatchQueue) {
        self.connection = connection
        self.handler = handler
        self.queue = queue
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.finish() }
            if case .cancelled = state { self?.finish() }
        }
        connection.start(queue: queue)
        armTimer(&totalTimer, after: MCPHTTPServer.totalTimeout)
        armIdle()
        receive()
    }

    func cancel() { queue.async { self.connection.cancel() } }

    private func armIdle() { armTimer(&idleTimer, after: MCPHTTPServer.idleTimeout) }

    private func armTimer(_ slot: inout DispatchWorkItem?, after seconds: TimeInterval) {
        slot?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.finished else { return }
            self.send(.empty(408))
        }
        slot = item
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        idleTimer?.cancel()
        totalTimer?.cancel()
        onClose?()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self, !self.finished else { return }
            if let data, !data.isEmpty {
                self.armIdle()
                switch self.parser.feed(data) {
                case .needMore:
                    if self.parser.takeContinueRequest() {
                        self.connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
                    }
                case .failure(let failure):
                    self.send(.empty(failure.status, extra: failure == .methodNotAllowed ? ["Allow": "POST"] : [:]))
                    return
                case .request(let request):
                    self.idleTimer?.cancel()
                    self.totalTimer?.cancel()
                    let handler = self.handler
                    Task {
                        let response = await handler.handle(request)
                        self.queue.async { self.send(response) }
                    }
                    return
                }
            }
            if error != nil || isComplete {
                self.connection.cancel()
                return
            }
            self.receive()
        }
    }

    private func send(_ response: MCPHTTPResponse) {
        guard !finished else { return }
        idleTimer?.cancel()
        totalTimer?.cancel()
        connection.send(content: response.serialized(), contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { [weak self] _ in self?.connection.cancel() })
    }
}
