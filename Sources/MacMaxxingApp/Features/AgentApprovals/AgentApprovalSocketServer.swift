import Darwin
import Foundation
import MacMaxxingCore

enum AgentApprovalSocketError: Error, Equatable {
    case pathTooLong
    case system(Int32)
}

/// Yalnızca kullanıcının kendisine açık (0600) bir Unix alan soketi. Yalnızca özellik açıkken çalışır.
/// Her bağlantı tek satırlık bir istek getirir ve yanıt (ya da zaman aşımı) sonrası kapanır.
final class AgentApprovalSocketServer: @unchecked Sendable {
    typealias Reply = @Sendable (AgentApprovalDecision?) -> Void
    typealias Handler = @Sendable (AgentApprovalRequest, @escaping Reply) -> Void

    let socketURL: URL
    private let replyTimeout: TimeInterval
    private let handler: Handler
    private let lock = NSLock()
    private var running = false
    private var listenFD: Int32 = -1

    init(socketURL: URL, replyTimeout: TimeInterval = TimeInterval(AgentApprovalProtocol.helperWaitSeconds), handler: @escaping Handler) {
        self.socketURL = socketURL
        self.replyTimeout = replyTimeout
        self.handler = handler
    }

    var isRunning: Bool { lock.withLock { running } }

    func start() throws {
        guard !isRunning else { return }
        let path = socketURL.path
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard path.utf8.count < capacity else { throw AgentApprovalSocketError.pathTooLong }

        try FileManager.default.createDirectory(
            at: socketURL.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentApprovalSocketError.system(errno) }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, path, capacity) }
        }
        let previousMask = umask(0o177)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        umask(previousMask)
        guard bound == 0, listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw AgentApprovalSocketError.system(code)
        }
        chmod(path, 0o600)
        lock.withLock { running = true; listenFD = fd }
        DispatchQueue.global(qos: .utility).async { [self] in acceptLoop(fd) }
    }

    func stop() {
        let wasRunning = lock.withLock { () -> Bool in
            let value = running
            running = false
            return value
        }
        if wasRunning { unlink(socketURL.path) }
    }

    private func acceptLoop(_ fd: Int32) {
        defer { close(fd) }
        while isRunning {
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 400)
            guard ready >= 0 || errno == EINTR else { return }
            guard ready > 0, isRunning else { continue }
            let client = accept(fd, nil, nil)
            guard client >= 0 else { continue }
            DispatchQueue.global(qos: .userInitiated).async { [self] in serve(client) }
        }
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var noSigPipe: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(client, &uid, &gid) == 0, uid == geteuid() else { return }
        guard let line = Self.readLine(client, maximumBytes: AgentApprovalProtocol.maximumLineBytes, timeout: 3),
              let request = AgentApprovalProtocol.decode(line) else { return }

        // Runs on a dedicated GCD worker per connection (never the main actor or
        // the cooperative pool), so blocking until the user decides is fine.
        let latch = BlockingLatch()
        let box = ReplyBox()
        handler(request) { decision in
            box.set(decision)
            latch.signal()
        }
        _ = latch.wait(timeout: replyTimeout)
        let reply = AgentApprovalProtocol.encode(reply: box.value)
        _ = reply.withCString { write(client, $0, strlen($0)) }
    }

    private final class ReplyBox: @unchecked Sendable {
        private let lock = NSLock()
        private var decision: AgentApprovalDecision?
        func set(_ value: AgentApprovalDecision?) { lock.withLock { decision = value } }
        var value: AgentApprovalDecision? { lock.withLock { decision } }
    }

    /// Satır sonuna ya da bayt sınırına kadar okur.
    static func readLine(_ fd: Int32, maximumBytes: Int, timeout: TimeInterval) -> Data? {
        var data = Data()
        let deadline = Date().addingTimeInterval(timeout)
        var byte: UInt8 = 0
        while data.count <= maximumBytes {
            let remaining = Int(deadline.timeIntervalSinceNow * 1_000)
            guard remaining > 0 else { return nil }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&descriptor, 1, Int32(remaining)) > 0 else { return nil }
            let count = read(fd, &byte, 1)
            if count <= 0 { return data.isEmpty ? nil : data }
            if byte == UInt8(ascii: "\n") { return data }
            data.append(byte)
        }
        return nil
    }
}
