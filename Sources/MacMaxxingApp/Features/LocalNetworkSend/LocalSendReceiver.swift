import CoreServices
import CryptoKit
import Foundation
import MacMaxxingCore
import Network
import OSLog
import Security

// Receiving side of the LocalSend v2 protocol (https://github.com/localsend/protocol).
// `LocalSendReceiverEngine` is the session state machine: pure HTTP-in / HTTP-out, no sockets, injectable
// handlers, so every rule (PIN, token, timeout, busy) is unit-tested. `LocalSendReceiverServer` puts it on a
// Network.framework listener (HTTPS in the app, plain HTTP in tests).

// MARK: - HTTP value types

struct LocalSendHTTPRequest: Sendable, Equatable {
    var method: String
    var path: String
    var query: [String: String]
    var headers: [String: String]
    var body: Data
    var remoteHost: String

    init(method: String, path: String, query: [String: String] = [:], headers: [String: String] = [:],
         body: Data = Data(), remoteHost: String = "") {
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body
        self.remoteHost = remoteHost
    }

    /// Splits `target` ("/path?a=b") into path and decoded query.
    static func parseTarget(_ target: String) -> (path: String, query: [String: String]) {
        guard let components = URLComponents(string: target) else { return (target, [:]) }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return (components.path, query)
    }
}

struct LocalSendHTTPResponse: Error, Sendable, Equatable {
    var status: Int
    var body: Data = Data()
    var contentType = "application/json"
    /// Set when the response opens a session, so a connection that died meanwhile can cancel it.
    var sessionID: String?

    static func json<T: Encodable>(_ value: T, status: Int = 200) -> LocalSendHTTPResponse {
        LocalSendHTTPResponse(status: status, body: (try? JSONEncoder().encode(value)) ?? Data())
    }

    static func error(_ status: Int, _ message: String) -> LocalSendHTTPResponse {
        LocalSendHTTPResponse(status: status, body: (try? JSONSerialization.data(withJSONObject: ["message": message])) ?? Data())
    }

    var reason: String {
        switch status {
        case 200: return "OK"
        case 204: return "No Content"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 409: return "Conflict"
        case 411: return "Length Required"
        case 413: return "Payload Too Large"
        case 422: return "Unprocessable Entity"
        case 429: return "Too Many Requests"
        case 507: return "Insufficient Storage"
        default: return status >= 500 ? "Internal Server Error" : "Error"
        }
    }
}

// MARK: - Domain types

struct LocalSendIncomingTransfer: Sendable, Equatable {
    var id: String
    var sender: LocalSendPeerInfo
    var files: [LocalSendFileDescriptor]
    var totalBytes: Int64
}

enum LocalSendReceiverEvent: Sendable, Equatable {
    /// The approval prompt `id` is over (answered, timed out or superseded); its pill must go.
    case approvalClosed(id: String)
    case progress(receivedBytes: Int64, totalBytes: Int64, filesDone: Int, fileCount: Int)
    /// Every accepted file arrived.
    case finished(fileCount: Int)
    /// The session ended early (cancelled by the sender or idle); `received` files had already landed.
    case ended(received: Int)
}

struct LocalSendUploadTicket: Sendable, Equatable {
    var sessionID: String
    var fileID: String
    var fileName: String
    var declaredSize: Int64
    var sha256: String?
}

struct LocalSendReceiverConfiguration: Sendable {
    static let maximumFileSize: Int64 = 4 * 1024 * 1024 * 1024
    /// Disk space that must stay free on top of the incoming files.
    static let diskMargin: Int64 = 100 * 1024 * 1024

    var ownInfo: @Sendable () -> LocalSendPeerInfo
    var pin: @Sendable () -> String? = { nil }
    var isTrusted: @Sendable (String) -> Bool = { _ in false }
    /// Asks the user. The handler must call the second argument exactly once (more calls are ignored).
    var askApproval: @Sendable (LocalSendIncomingTransfer, @escaping @Sendable (Bool) -> Void) -> Void = { _, answer in answer(false) }
    var onEvent: @Sendable (LocalSendReceiverEvent) -> Void = { _ in }
    var onFileStored: @Sendable (URL) -> Void = { _ in }
    var approvalTimeout: TimeInterval = 30
    var sessionIdleTimeout: TimeInterval = 120
    var maximumFileSize: Int64 = LocalSendReceiverConfiguration.maximumFileSize
    var destinationDirectory: URL
    var temporaryDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("MacMaxxingLocalSend", isDirectory: true)
    var freeDiskSpace: @Sendable (URL) -> Int64? = { LocalSendReceiverEngine.freeSpace(at: $0) }
    var clock: @Sendable () -> Date = { Date() }
}

// MARK: - Engine

final class LocalSendReceiverEngine: @unchecked Sendable {
    static let maximumPINAttempts = 5
    static let pinWindow: TimeInterval = 60

    private struct AcceptedFile {
        var descriptor: LocalSendFileDescriptor
        var token: String
        var received = false
        var inflight: Int64 = 0
    }

    private struct Session {
        var id: String
        var files: [String: AcceptedFile]
        var lastActivity: Date
        var lastPercent = -1
        var totalBytes: Int64 { files.values.reduce(0) { $0 + $1.descriptor.size } }
        var receivedBytes: Int64 { files.values.reduce(0) { $0 + ($1.received ? $1.descriptor.size : $1.inflight) } }
        var doneCount: Int { files.values.filter(\.received).count }
    }

    private struct Awaiting {
        var transfer: LocalSendIncomingTransfer
        var completion: @Sendable (LocalSendHTTPResponse) -> Void
    }

    private enum State {
        case idle
        case awaiting(Awaiting)
        case active(Session)
    }

    private struct Core {
        var state = State.idle
        var pinFailures: [String: (count: Int, since: Date)] = [:]
        var events: [LocalSendReceiverEvent] = []
    }

    private let configuration: LocalSendReceiverConfiguration
    private let lock = NSLock()
    private var core = Core()

    init(configuration: LocalSendReceiverConfiguration) {
        self.configuration = configuration
        try? FileManager.default.createDirectory(at: configuration.destinationDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: configuration.temporaryDirectory, withIntermediateDirectories: true)
    }

    var temporaryDirectory: URL { configuration.temporaryDirectory }

    /// Runs `body` under the lock and delivers the events it queued after the lock is released.
    private func withCore<T>(_ body: (inout Core) -> T) -> T {
        lock.lock()
        let result = body(&core)
        let events = core.events
        core.events = []
        lock.unlock()
        events.forEach(configuration.onEvent)
        return result
    }

    var hasActiveSession: Bool {
        withCore { core in
            Self.expireIdle(&core, now: configuration.clock(), timeout: configuration.sessionIdleTimeout)
            if case .idle = core.state { return false }
            return true
        }
    }

    /// Drops a session whose sender went silent. Called before every request and from the server's timer.
    func expireIdleSession() { _ = hasActiveSession }

    private static func expireIdle(_ core: inout Core, now: Date, timeout: TimeInterval) {
        guard case .active(let session) = core.state, now.timeIntervalSince(session.lastActivity) > timeout else { return }
        core.state = .idle
        core.events.append(.ended(received: session.doneCount))
    }

    // MARK: Routing

    /// `upload` is excluded: the connection streams its body and uses `authorizeUpload`/`completeUpload`.
    func handle(_ request: LocalSendHTTPRequest, completion: @escaping @Sendable (LocalSendHTTPResponse) -> Void) {
        expireIdleSession()
        let prefix = LocalSendProtocol.apiPrefix
        guard request.path.hasPrefix(prefix + "/") else { return completion(.error(404, "Not found")) }
        switch (request.method.uppercased(), String(request.path.dropFirst(prefix.count))) {
        case ("GET", "/info"):
            completion(.json(configuration.ownInfo()))
        case ("POST", "/register"):
            guard (try? JSONDecoder().decode(LocalSendPeerInfo.self, from: request.body)) != nil else {
                return completion(.error(400, "Invalid body"))
            }
            completion(.json(configuration.ownInfo()))
        case ("POST", "/prepare-upload"):
            prepareUpload(request, completion: completion)
        case ("POST", "/cancel"):
            completion(cancel(sessionID: request.query["sessionId"]))
        default:
            completion(.error(404, "Not found"))
        }
    }

    // MARK: prepare-upload

    func prepareUpload(_ request: LocalSendHTTPRequest, completion: @escaping @Sendable (LocalSendHTTPResponse) -> Void) {
        let now = configuration.clock()
        let host = request.remoteHost

        if let required = configuration.pin(), !required.isEmpty {
            let verdict: Int? = withCore { core in
                if let failure = core.pinFailures[host], now.timeIntervalSince(failure.since) > Self.pinWindow {
                    core.pinFailures[host] = nil
                }
                if (core.pinFailures[host]?.count ?? 0) >= Self.maximumPINAttempts { return 429 }
                if Self.constantTimeEquals(request.query["pin"] ?? "", required) {
                    core.pinFailures[host] = nil
                    return nil
                }
                let previous = core.pinFailures[host]
                core.pinFailures[host] = ((previous?.count ?? 0) + 1, previous?.since ?? now)
                return 401
            }
            if let verdict { return completion(.error(verdict, verdict == 429 ? "Too many attempts" : "PIN required")) }
        }

        guard let parsed = try? JSONDecoder().decode(LocalSendPrepareUploadRequest.self, from: request.body),
              !parsed.files.isEmpty, parsed.info.isSupported else {
            return completion(.error(400, "Invalid request body"))
        }
        var descriptors: [LocalSendFileDescriptor] = parsed.files.map { id, file in
            var copy = file
            copy.id = id
            return copy
        }
        descriptors.sort { $0.id < $1.id }
        descriptors = descriptors.filter { $0.size >= 0 && $0.size <= configuration.maximumFileSize }
        guard !descriptors.isEmpty else { return completion(.error(413, "File too large")) }
        let total = descriptors.reduce(Int64(0)) { $0 + $1.size }
        if let free = configuration.freeDiskSpace(configuration.destinationDirectory), total + Self.marginBytes(configuration) > free {
            return completion(.error(507, "Not enough disk space"))
        }

        let transfer = LocalSendIncomingTransfer(id: UUID().uuidString, sender: parsed.info, files: descriptors, totalBytes: total)
        let started = withCore { core -> Bool in
            Self.expireIdle(&core, now: now, timeout: configuration.sessionIdleTimeout)
            guard case .idle = core.state else { return false }
            core.state = .awaiting(Awaiting(transfer: transfer, completion: completion))
            return true
        }
        guard started else { return completion(.error(409, "Blocked by another session")) }

        if configuration.isTrusted(parsed.info.fingerprint) {
            resolve(id: transfer.id, accepted: true)
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + configuration.approvalTimeout) { [weak self] in
            self?.resolve(id: transfer.id, accepted: false)
        }
        configuration.askApproval(transfer) { [weak self] accepted in self?.resolve(id: transfer.id, accepted: accepted) }
    }

    private static func marginBytes(_ configuration: LocalSendReceiverConfiguration) -> Int64 {
        LocalSendReceiverConfiguration.diskMargin
    }

    /// Idempotent: only the first answer for a request counts.
    private func resolve(id: String, accepted: Bool) {
        let now = configuration.clock()
        struct Outcome { var awaiting: Awaiting; var response: LocalSendHTTPResponse }
        let outcome: Outcome? = withCore { core in
            guard case .awaiting(let awaiting) = core.state, awaiting.transfer.id == id else { return nil }
            core.events.append(.approvalClosed(id: id))
            guard accepted else {
                core.state = .idle
                return Outcome(awaiting: awaiting, response: .error(403, "Rejected"))
            }
            var files: [String: AcceptedFile] = [:]
            for file in awaiting.transfer.files {
                files[file.id] = AcceptedFile(descriptor: file, token: UUID().uuidString)
            }
            let session = Session(id: UUID().uuidString, files: files, lastActivity: now)
            core.state = .active(session)
            var response = LocalSendHTTPResponse.json(LocalSendPrepareUploadResponse(
                sessionId: session.id, files: files.mapValues(\.token)))
            response.sessionID = session.id
            return Outcome(awaiting: awaiting, response: response)
        }
        outcome?.awaiting.completion(outcome!.response)
    }

    // MARK: upload

    func authorizeUpload(query: [String: String], contentLength: Int64) -> Result<LocalSendUploadTicket, LocalSendHTTPResponse> {
        guard let sessionID = query["sessionId"], let fileID = query["fileId"], let token = query["token"],
              !sessionID.isEmpty, !fileID.isEmpty, !token.isEmpty else { return .failure(.error(400, "Missing parameters")) }
        let now = configuration.clock()
        return withCore { core in
            Self.expireIdle(&core, now: now, timeout: configuration.sessionIdleTimeout)
            guard case .active(var session) = core.state, session.id == sessionID,
                  let file = session.files[fileID], Self.constantTimeEquals(file.token, token) else {
                return .failure(.error(403, "Invalid token or IP address"))
            }
            if file.received { return .failure(.error(409, "File already received")) }
            guard contentLength == file.descriptor.size else { return .failure(.error(400, "Size mismatch")) }
            session.lastActivity = now
            core.state = .active(session)
            return .success(LocalSendUploadTicket(sessionID: sessionID, fileID: fileID, fileName: file.descriptor.fileName,
                                                  declaredSize: file.descriptor.size, sha256: file.descriptor.sha256))
        }
    }

    func uploadProgress(_ ticket: LocalSendUploadTicket, receivedBytes: Int64) {
        let now = configuration.clock()
        withCore { core in
            guard case .active(var session) = core.state, session.id == ticket.sessionID,
                  var file = session.files[ticket.fileID], !file.received else { return }
            file.inflight = min(receivedBytes, file.descriptor.size)
            session.files[ticket.fileID] = file
            session.lastActivity = now
            let total = session.totalBytes
            let percent = total > 0 ? Int(Double(session.receivedBytes) / Double(total) * 100) : 0
            if percent != session.lastPercent {
                session.lastPercent = percent
                core.events.append(.progress(receivedBytes: session.receivedBytes, totalBytes: total,
                                             filesDone: session.doneCount, fileCount: session.files.count))
            }
            core.state = .active(session)
        }
    }

    func abortUpload(_ ticket: LocalSendUploadTicket) {
        withCore { core in
            guard case .active(var session) = core.state, session.id == ticket.sessionID,
                  var file = session.files[ticket.fileID], !file.received else { return }
            file.inflight = 0
            session.files[ticket.fileID] = file
            core.state = .active(session)
        }
    }

    /// Moves the finished temp file into the destination folder. `temporaryFile` is consumed in every case.
    func completeUpload(_ ticket: LocalSendUploadTicket, temporaryFile: URL, receivedBytes: Int64,
                        sha256: String?) -> LocalSendHTTPResponse {
        let fileManager = FileManager.default
        func fail(_ response: LocalSendHTTPResponse) -> LocalSendHTTPResponse {
            try? fileManager.removeItem(at: temporaryFile)
            abortUpload(ticket)
            return response
        }
        guard receivedBytes == ticket.declaredSize else { return fail(.error(400, "Size mismatch")) }
        if let expected = ticket.sha256, !expected.isEmpty, let actual = sha256,
           expected.lowercased() != actual.lowercased() { return fail(.error(422, "Checksum mismatch")) }

        let destination = Self.uniqueDestination(for: ticket.fileName, in: configuration.destinationDirectory)
        do { try fileManager.moveItem(at: temporaryFile, to: destination) } catch { return fail(.error(500, "Could not store file")) }
        Self.applyQuarantine(to: destination)

        let now = configuration.clock()
        let alive: Bool = withCore { core in
            guard case .active(var session) = core.state, session.id == ticket.sessionID, var file = session.files[ticket.fileID] else {
                return false
            }
            file.received = true
            file.inflight = 0
            session.files[ticket.fileID] = file
            session.lastActivity = now
            core.events.append(.progress(receivedBytes: session.receivedBytes, totalBytes: session.totalBytes,
                                         filesDone: session.doneCount, fileCount: session.files.count))
            if session.doneCount == session.files.count {
                core.state = .idle
                core.events.append(.finished(fileCount: session.files.count))
            } else {
                core.state = .active(session)
            }
            return true
        }
        guard alive else {
            try? fileManager.removeItem(at: destination)
            return .error(403, "Session ended")
        }
        configuration.onFileStored(destination)
        return LocalSendHTTPResponse(status: 200)
    }

    // MARK: cancel

    @discardableResult
    func cancel(sessionID: String?) -> LocalSendHTTPResponse {
        withCore { core in
            if case .active(let session) = core.state, session.id == sessionID {
                core.state = .idle
                core.events.append(.ended(received: session.doneCount))
            }
        }
        return LocalSendHTTPResponse(status: 200)
    }

    /// Shuts the engine down; a waiting sender gets 403.
    func shutdown() {
        let waiting: Awaiting? = withCore { core in
            defer { core.state = .idle }
            switch core.state {
            case .awaiting(let awaiting):
                core.events.append(.approvalClosed(id: awaiting.transfer.id))
                return awaiting
            case .active(let session):
                core.events.append(.ended(received: session.doneCount))
                return nil
            case .idle:
                return nil
            }
        }
        waiting?.completion(.error(403, "Rejected"))
    }

    // MARK: Helpers

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var difference = x.count ^ y.count
        for index in 0..<max(x.count, y.count) {
            difference |= Int((index < x.count ? x[index] : 0) ^ (index < y.count ? y[index] : 0))
        }
        return difference == 0
    }

    /// Keeps only the last path component and removes characters that could hide or escape the file.
    static func safeFileName(_ raw: String) -> String {
        let last = raw.replacingOccurrences(of: "\\", with: "/").split(separator: "/").last.map(String.init) ?? ""
        // Also drops C1 controls and Unicode format characters (bidi overrides, zero-width marks, BOM) that
        // could disguise an extension such as "photo\u{202E}gpj.exe".
        var cleaned = String(last.unicodeScalars.filter {
            $0.value >= 0x20 && $0.value != 0x7F && !(0x80...0x9F).contains($0.value) && $0 != ":"
                && $0.properties.generalCategory != .format
                && $0.properties.generalCategory != .lineSeparator
                && $0.properties.generalCategory != .paragraphSeparator
        })
        while cleaned.hasPrefix(".") { cleaned.removeFirst() }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)
        if cleaned.utf8.count > 200 {
            let ext = (cleaned as NSString).pathExtension
            let stem = String((cleaned as NSString).deletingPathExtension.prefix(120))
            cleaned = ext.isEmpty ? stem : stem + "." + String(ext.prefix(20))
        }
        return cleaned.isEmpty ? L10n.tr("Dosya") : cleaned
    }

    /// Marks a received file as downloaded so Gatekeeper warns when the user opens it. Never fails the transfer.
    static func applyQuarantine(to url: URL) {
        var target = url
        var values = URLResourceValues()
        values.quarantineProperties = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeOtherDownload as String,
            kLSQuarantineAgentNameKey as String: "MacMaxxing"
        ]
        do { try target.setResourceValues(values) }
        catch { Logger(subsystem: "com.local.MacMaxxing", category: "LocalSend").error("quarantine: could not mark received file: \(error.localizedDescription, privacy: .public)") }
    }

    static func uniqueDestination(for rawName: String, in directory: URL) -> URL {
        let name = safeFileName(rawName)
        var candidate = directory.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent(ext.isEmpty ? "\(stem) \(counter)" : "\(stem) \(counter).\(ext)")
            counter += 1
        }
        return candidate
    }

    static func freeSpace(at url: URL) -> Int64? {
        var target = url
        while !FileManager.default.fileExists(atPath: target.path), target.pathComponents.count > 1 {
            target.deleteLastPathComponent()
        }
        return (try? target.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }
}

// MARK: - HTTP connection

/// One HTTP/1.1 exchange per connection (`Connection: close`). Uploads are streamed to a temporary file.
final class LocalSendHTTPConnection: @unchecked Sendable {
    static let maximumHeaderBytes = 64 * 1024
    static let maximumBufferedBody = 1024 * 1024
    static let idleLimit: TimeInterval = 90

    private let connection: NWConnection
    private let engine: LocalSendReceiverEngine
    private let queue: DispatchQueue
    private let onClose: @Sendable (LocalSendHTTPConnection) -> Void

    private var buffer = Data()
    private var method = ""
    private var path = ""
    private var query: [String: String] = [:]
    private var headers: [String: String] = [:]
    private var contentLength = 0
    private var bodyReceived = 0
    private var headersParsed = false
    private var body = Data()

    private var ticket: LocalSendUploadTicket?
    private var tempURL: URL?
    private var handle: FileHandle?
    private var hasher: SHA256?
    private var closed = false
    private var responded = false
    private var openedSession: String?
    private var lastActivity = Date()

    init(connection: NWConnection, engine: LocalSendReceiverEngine, queue: DispatchQueue,
         onClose: @escaping @Sendable (LocalSendHTTPConnection) -> Void) {
        self.connection = connection
        self.engine = engine
        self.queue = queue
        self.onClose = onClose
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .failed, .cancelled: self.queue.async { self.close() }
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
        watchdog()
    }

    func close() {
        guard !closed else { return }
        closed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
        discardUpload()
        if !responded, let openedSession { engine.cancel(sessionID: openedSession) }
        onClose(self)
    }

    private func watchdog() {
        queue.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, !self.closed else { return }
            if Date().timeIntervalSince(self.lastActivity) > Self.idleLimit, !self.awaitingEngine { self.close() } else { self.watchdog() }
        }
    }

    private var awaitingEngine = false

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.queue.async {
                guard !self.closed else { return }
                self.lastActivity = Date()
                if let data, !data.isEmpty { self.consume(data) }
                if error != nil || (isComplete && !self.responded && !self.awaitingEngine) { return self.close() }
                if !self.responded, !self.awaitingEngine, !self.closed { self.receive() }
            }
        }
    }

    private func consume(_ data: Data) {
        if !headersParsed {
            buffer.append(data)
            guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count > Self.maximumHeaderBytes { respond(.error(400, "Headers too large")) }
                return
            }
            let head = buffer.subdata(in: 0..<range.lowerBound)
            let rest = buffer.subdata(in: range.upperBound..<buffer.count)
            buffer = Data()
            guard parseHead(head) else { return respond(.error(400, "Malformed request")) }
            headersParsed = true
            if headers["transfer-encoding"]?.lowercased().contains("chunked") == true { return respond(.error(411, "Length required")) }
            contentLength = Int(headers["content-length"] ?? "0") ?? -1
            guard contentLength >= 0 else { return respond(.error(400, "Bad Content-Length")) }
            if headers["expect"]?.lowercased() == "100-continue" {
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .contentProcessed { _ in })
            }
            if isUpload {
                switch engine.authorizeUpload(query: query, contentLength: Int64(contentLength)) {
                case .failure(let response): return respond(response)
                case .success(let granted):
                    guard openTemporaryFile() else { return respond(.error(500, "Could not store file")) }
                    ticket = granted
                    if granted.sha256 != nil { hasher = SHA256() }
                }
            } else if contentLength > Self.maximumBufferedBody {
                return respond(.error(413, "Body too large"))
            }
            if !rest.isEmpty { consumeBody(rest) } else if contentLength == 0 { finishBody() }
            return
        }
        consumeBody(data)
    }

    private var isUpload: Bool {
        method == "POST" && path == LocalSendProtocol.apiPrefix + "/upload"
    }

    private func parseHead(_ head: Data) -> Bool {
        guard let text = String(data: head, encoding: .utf8) else { return false }
        let lines = text.components(separatedBy: "\r\n")
        let parts = (lines.first ?? "").split(separator: " ")
        guard parts.count >= 2 else { return false }
        method = String(parts[0])
        let parsed = LocalSendHTTPRequest.parseTarget(String(parts[1]))
        path = parsed.path
        query = parsed.query
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return true
    }

    private func consumeBody(_ data: Data) {
        let remaining = contentLength - bodyReceived
        guard remaining > 0 else { return }
        let chunk = data.count > remaining ? data.prefix(remaining) : data
        bodyReceived += chunk.count
        if let handle {
            do { try handle.write(contentsOf: chunk) } catch { return respond(.error(500, "Could not store file")) }
            hasher?.update(data: chunk)
            if let ticket { engine.uploadProgress(ticket, receivedBytes: Int64(bodyReceived)) }
        } else {
            body.append(chunk)
        }
        if bodyReceived >= contentLength { finishBody() }
    }

    private func finishBody() {
        if let ticket, let tempURL {
            try? handle?.close()
            handle = nil
            let digest = hasher.map { $0.finalize().map { String(format: "%02x", $0) }.joined() }
            self.tempURL = nil
            self.ticket = nil
            respond(engine.completeUpload(ticket, temporaryFile: tempURL, receivedBytes: Int64(bodyReceived), sha256: digest))
            return
        }
        let request = LocalSendHTTPRequest(method: method, path: path, query: query, headers: headers, body: body,
                                           remoteHost: remoteHost)
        awaitingEngine = true
        engine.handle(request) { [weak self] response in
            guard let self else { return }
            self.queue.async {
                self.awaitingEngine = false
                if self.closed {
                    if let id = response.sessionID { self.engine.cancel(sessionID: id) }
                    return
                }
                self.openedSession = response.sessionID
                self.respond(response)
            }
        }
    }

    private var remoteHost: String {
        guard case .hostPort(let host, _) = connection.endpoint else { return "" }
        return "\(host)".split(separator: "%").first.map(String.init) ?? ""
    }

    private func openTemporaryFile() -> Bool {
        let url = engine.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".part")
        guard FileManager.default.createFile(atPath: url.path, contents: nil), let file = try? FileHandle(forWritingTo: url) else { return false }
        tempURL = url
        handle = file
        return true
    }

    private func discardUpload() {
        try? handle?.close()
        handle = nil
        if let tempURL { try? FileManager.default.removeItem(at: tempURL) }
        tempURL = nil
        if let ticket { engine.abortUpload(ticket) }
        ticket = nil
    }

    private func respond(_ response: LocalSendHTTPResponse) {
        guard !responded, !closed else { return }
        responded = true
        discardUpload()
        var head = "HTTP/1.1 \(response.status) \(response.reason)\r\n"
        head += "Content-Type: \(response.contentType)\r\nContent-Length: \(response.body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + response.body, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { [weak self] _ in
                            guard let self else { return }
                            self.queue.async { self.close() }
                        })
    }
}

// MARK: - Server

final class LocalSendReceiverServer: @unchecked Sendable {
    enum StartError: Error { case identityMissing, failed(String) }

    static let maximumConnections = 32

    private let engine: LocalSendReceiverEngine
    private let identity: LocalSendIdentity?
    private let queue = DispatchQueue(label: "io.appnor.macmaxxing.localsend-receiver")
    private var listener: NWListener?
    private var connections: Set<ObjectIdentifier> = []
    private var retained: [ObjectIdentifier: LocalSendHTTPConnection] = [:]
    private var expiryTimer: DispatchSourceTimer?
    /// Called (on the server queue) when the listener fails after it was ready. Set before `start`.
    var onListenerFailure: (@Sendable (String) -> Void)?

    /// `identity == nil` serves plain HTTP; the app never does that, tests do.
    init(engine: LocalSendReceiverEngine, identity: LocalSendIdentity?) {
        self.engine = engine
        self.identity = identity
    }

    var isTLS: Bool { identity != nil }

    /// Listens on `preferredPort`, or on a free port when that one is taken. Returns the port in use.
    func start(preferredPort: Int?) async throws -> Int {
        do {
            return try await listen(on: preferredPort)
        } catch where preferredPort != nil {
            return try await listen(on: nil)
        }
    }

    private func makeParameters() -> NWParameters {
        guard let identity else { return NWParameters.tcp }
        let options = NWProtocolTLS.Options()
        if let secIdentity = sec_identity_create(identity.identity) {
            sec_protocol_options_set_local_identity(options.securityProtocolOptions, secIdentity)
        }
        sec_protocol_options_set_min_tls_protocol_version(options.securityProtocolOptions, .TLSv12)
        return NWParameters(tls: options, tcp: NWProtocolTCP.Options())
    }

    private func listen(on port: Int?) async throws -> Int {
        let listener: NWListener
        if let port, let endpointPort = NWEndpoint.Port(rawValue: UInt16(port)) {
            listener = try NWListener(using: makeParameters(), on: endpointPort)
        } else {
            listener = try NWListener(using: makeParameters())
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            let gate = ResumeGate()
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                switch state {
                case .ready:
                    guard let listener, gate.claim() else { return }
                    self?.queue.async { self?.listener = listener; self?.startExpiryTimer() }
                    continuation.resume(returning: Int(listener.port?.rawValue ?? 0))
                case .failed(let error):
                    listener?.cancel()
                    if gate.claim() {
                        continuation.resume(throwing: StartError.failed(error.localizedDescription))
                    } else {
                        // Failed after `.ready`: the start call already returned, so report it separately.
                        self?.onListenerFailure?(error.localizedDescription)
                    }
                case .cancelled:
                    if gate.claim() { continuation.resume(throwing: StartError.failed("cancelled")) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    private final class ResumeGate: @unchecked Sendable {
        private let lock = NSLock()
        private var used = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if used { return false }
            used = true
            return true
        }
    }

    private func accept(_ connection: NWConnection) {
        guard retained.count < Self.maximumConnections else { connection.cancel(); return }
        let handler = LocalSendHTTPConnection(connection: connection, engine: engine, queue: queue) { [weak self] done in
            self?.queue.async { self?.retained[ObjectIdentifier(done)] = nil }
        }
        retained[ObjectIdentifier(handler)] = handler
        handler.start()
    }

    private func startExpiryTimer() {
        expiryTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 5, repeating: 5)
        timer.setEventHandler { [weak self] in self?.engine.expireIdleSession() }
        timer.resume()
        expiryTimer = timer
    }

    func stop() {
        queue.async { [self] in
            expiryTimer?.cancel()
            expiryTimer = nil
            listener?.cancel()
            listener = nil
            let open = Array(retained.values)
            open.forEach { $0.close() }
            retained = [:]
        }
        engine.shutdown()
    }
}
