import MacMaxxingCore
import CryptoKit
import Foundation
import Security
import UniformTypeIdentifiers

// MARK: - Outgoing files

struct LocalSendOutgoingFile: Identifiable, Equatable, Sendable {
    let id: String
    let url: URL
    let name: String
    let size: Int64
    let mimeType: String
    let sha256: String?
    let modified: Date?
}

enum LocalSendRequestBuilder {
    static func mimeType(for url: URL) -> String {
        UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }

    static func descriptor(for file: LocalSendOutgoingFile) -> LocalSendFileDescriptor {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return LocalSendFileDescriptor(
            id: file.id, fileName: file.name, size: file.size, fileType: file.mimeType, sha256: file.sha256,
            preview: nil,
            metadata: file.modified.map { LocalSendFileMetadata(modified: formatter.string(from: $0), accessed: nil) })
    }

    static func prepareRequest(info: LocalSendPeerInfo, files: [LocalSendOutgoingFile]) -> LocalSendPrepareUploadRequest {
        LocalSendPrepareUploadRequest(info: info.withAnnounce(nil),
                                      files: Dictionary(uniqueKeysWithValues: files.map { ($0.id, descriptor(for: $0)) }))
    }

    /// Lower-case hex SHA-256 of a file, read in 1 MB chunks.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Reads size and type of regular files; the checksum is computed only up to the size limit.
    static func outgoingFile(id: String, url: URL) throws -> LocalSendOutgoingFile {
        let name = url.lastPathComponent
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentModificationDateKey]),
              values.isRegularFile == true, let size = values.fileSize,
              FileManager.default.isReadableFile(atPath: url.path) else {
            throw LocalSendTransferError.fileUnreadable(name)
        }
        let checksum = Int64(size) <= LocalSendProtocol.checksumSizeLimit ? try? sha256(of: url) : nil
        return LocalSendOutgoingFile(id: id, url: url, name: name, size: Int64(size), mimeType: mimeType(for: url),
                                     sha256: checksum, modified: values.contentModificationDate)
    }
}

// MARK: - Progress reducer

enum LocalSendUpdate: Equatable, Sendable {
    /// Files the receiver did not give a token for.
    case skipped(Set<String>)
    case started(String)
    case progress(String, Int64)
    case finished(String)
    case failed(String, LocalSendTransferError)
}

extension LocalSendProgressMath {
    static func apply(_ update: LocalSendUpdate, to files: inout [LocalSendFileProgress]) {
        switch update {
        case .skipped(let ids):
            for index in files.indices where ids.contains(files[index].id) { files[index].status = .skipped }
        case .started(let id):
            if let index = files.firstIndex(where: { $0.id == id }) { files[index].status = .sending; files[index].sent = 0 }
        case .progress(let id, let sent):
            if let index = files.firstIndex(where: { $0.id == id }), files[index].status == .sending {
                files[index].sent = min(max(sent, files[index].sent), files[index].size)
            }
        case .finished(let id):
            if let index = files.firstIndex(where: { $0.id == id }) {
                files[index].status = .done
                files[index].sent = files[index].size
            }
        case .failed(let id, let error):
            if let index = files.firstIndex(where: { $0.id == id }) { files[index].status = .failed(error) }
        }
    }
}

// MARK: - HTTP client

/// Talks to one receiver. HTTPS certificates are accepted only when their SHA-256 equals `expectedFingerprint`.
final class LocalSendClient: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    static let prepareTimeout: TimeInterval = 180   // the receiver's user has to accept first
    static let uploadTimeout: TimeInterval = 60     // idle time between two chunks

    let endpoint: LocalSendEndpoint
    private let expectedFingerprint: String
    private let lock = NSLock()
    private var session: URLSession!
    private var certificateRejected = false
    private var isInvalidated = false
    private var progressHandler: (@Sendable (Int64) -> Void)?

    init(endpoint: LocalSendEndpoint, expectedFingerprint: String) {
        self.endpoint = endpoint
        self.expectedFingerprint = expectedFingerprint
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = Self.uploadTimeout
        configuration.httpMaximumConnectionsPerHost = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }

    /// After this, new requests fail with `networkLost` instead of touching the invalidated session
    /// (Foundation raises an Objective-C exception for that).
    func invalidate() {
        lock.withLock { isInvalidated = true }
        session.finishTasksAndInvalidate()
    }

    // MARK: Endpoints

    func prepareUpload(_ request: LocalSendPrepareUploadRequest, pin: String?) async throws -> LocalSendPrepareOutcome {
        guard let url = endpoint.prepareUpload(pin: pin), let body = try? JSONEncoder().encode(request) else {
            throw LocalSendTransferError.invalidRequest
        }
        var urlRequest = URLRequest(url: url, timeoutInterval: Self.prepareTimeout)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = body
        let (data, response) = try await perform { session, done in session.dataTask(with: urlRequest, completionHandler: done) }
        if let error = LocalSendTransferError.fromPrepare(status: response.statusCode) { throw error }
        if response.statusCode == 204 { return .nothingToTransfer }
        guard let decoded = try? JSONDecoder().decode(LocalSendPrepareUploadResponse.self, from: data) else {
            throw LocalSendTransferError.malformedResponse
        }
        return .accepted(decoded)
    }

    func upload(_ file: LocalSendOutgoingFile, sessionID: String, token: String,
                onProgress: @escaping @Sendable (Int64) -> Void) async throws {
        guard let url = endpoint.upload(sessionID: sessionID, fileID: file.id, token: token) else {
            throw LocalSendTransferError.invalidRequest
        }
        var urlRequest = URLRequest(url: url, timeoutInterval: Self.uploadTimeout)
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        lock.withLock { progressHandler = onProgress }
        defer { lock.withLock { progressHandler = nil } }
        let (_, response) = try await perform { session, done in
            session.uploadTask(with: urlRequest, fromFile: file.url, completionHandler: done)
        }
        if let error = LocalSendTransferError.fromUpload(status: response.statusCode) { throw error }
    }

    /// Best effort; the answer is not interesting.
    func cancel(sessionID: String) async {
        guard let url = endpoint.cancel(sessionID: sessionID) else { return }
        var urlRequest = URLRequest(url: url, timeoutInterval: 3)
        urlRequest.httpMethod = "POST"
        _ = try? await perform { session, done in session.dataTask(with: urlRequest, completionHandler: done) }
    }

    // MARK: Plumbing

    private final class TaskBox: @unchecked Sendable {
        private let lock = NSLock()
        private var task: URLSessionTask?
        private var cancelled = false
        func set(_ task: URLSessionTask) {
            lock.lock(); self.task = task; let shouldCancel = cancelled; lock.unlock()
            if shouldCancel { task.cancel() }
        }
        func cancel() {
            lock.lock(); cancelled = true; let task = self.task; lock.unlock()
            task?.cancel()
        }
    }

    private func perform(
        _ make: @escaping (URLSession, @escaping @Sendable (Data?, URLResponse?, Error?) -> Void) -> URLSessionTask
    ) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { certificateRejected = false }
        let box = TaskBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>) in
                let handler: @Sendable (Data?, URLResponse?, Error?) -> Void = { [weak self] data, response, error in
                    if let error {
                        let rejected = self?.lock.withLock { self?.certificateRejected ?? false } ?? false
                        let urlError = (error as? URLError) ?? URLError(.unknown)
                        continuation.resume(throwing: LocalSendTransferError.from(urlError: urlError, certificateRejected: rejected))
                    } else if let http = response as? HTTPURLResponse {
                        continuation.resume(returning: (data ?? Data(), http))
                    } else {
                        continuation.resume(throwing: LocalSendTransferError.malformedResponse)
                    }
                }
                // Created under the lock so `invalidate()` cannot slip in between the check and the task.
                guard let task = lock.withLock({ isInvalidated ? nil : make(session, handler) }) else {
                    continuation.resume(throwing: LocalSendTransferError.networkLost)
                    return
                }
                box.set(task)
                task.resume()
            }
        } onCancel: {
            box.cancel()
        }
    }

    // MARK: Delegate

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              endpoint.scheme == .https,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let data = SecCertificateCopyData(leaf) as Data
        if LocalSendCertificatePolicy.accepts(certificateData: data, expectedFingerprint: expectedFingerprint) {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            lock.withLock { certificateRejected = true }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        let handler = lock.withLock { progressHandler }
        handler?(totalBytesSent)
    }
}

// MARK: - Transfer engine

/// Runs one send: `prepare-upload` (with a single PIN retry), then sequential uploads.
/// Cancelling the surrounding `Task` aborts the running request and tells the receiver.
struct LocalSendTransferEngine: Sendable {
    let client: LocalSendClient
    let senderInfo: LocalSendPeerInfo
    /// Asks the user; `nil` means they declined.
    let requestPIN: @Sendable () async -> String?

    func run(files: [LocalSendOutgoingFile], onUpdate: @escaping @Sendable (LocalSendUpdate) -> Void) async throws {
        guard !files.isEmpty else { throw LocalSendTransferError.noFiles }
        let request = LocalSendRequestBuilder.prepareRequest(info: senderInfo, files: files)

        var flow = LocalSendPINFlow()
        var outcome: LocalSendPrepareOutcome
        while true {
            do {
                outcome = try await client.prepareUpload(request, pin: flow.pin)
                break
            } catch LocalSendTransferError.pinRequired {
                switch flow.unauthorized() {
                case .fail(let error):
                    throw error
                case .askForPIN:
                    guard let pin = await requestPIN(), flow.submit(pin: pin) else {
                        flow.cancelPrompt()
                        throw LocalSendTransferError.pinRequired
                    }
                }
            }
        }

        guard case .accepted(let accepted) = outcome else {
            onUpdate(.skipped(Set(files.map(\.id))))
            return
        }
        onUpdate(.skipped(Set(files.map(\.id)).subtracting(accepted.files.keys)))

        do {
            for file in files {
                try Task.checkCancellation()
                guard let token = accepted.files[file.id] else { continue }
                onUpdate(.started(file.id))
                do {
                    try await client.upload(file, sessionID: accepted.sessionId, token: token) { sent in
                        onUpdate(.progress(file.id, sent))
                    }
                } catch {
                    let mapped = (error as? LocalSendTransferError) ?? .networkLost
                    if mapped != .cancelled { onUpdate(.failed(file.id, mapped)) }
                    throw mapped
                }
                onUpdate(.finished(file.id))
            }
        } catch {
            let sessionID = accepted.sessionId
            let client = self.client
            // Awaited (the request has a short timeout) so the caller's `defer { client.invalidate() }` runs afterwards.
            // Detached: a cancelled transfer must still be able to send the cancel request.
            await Task.detached { await client.cancel(sessionID: sessionID) }.value
            if error is CancellationError || (error as? LocalSendTransferError) == .cancelled {
                throw LocalSendTransferError.cancelled
            }
            throw error
        }
    }
}

// MARK: - Source preparation

enum LocalSendSourcePreparer {
    struct Result {
        var files: [LocalSendOutgoingFile]
        /// Archives created next to folders; moved to the Trash once the transfer ends.
        var temporaryArchives: [URL]
    }

    /// Folders are zipped first (the protocol knows no folders). Files keep their own names.
    static func prepare(_ urls: [URL]) async throws -> Result {
        var files: [LocalSendOutgoingFile] = []
        var archives: [URL] = []
        do {
            for url in urls {
                try Task.checkCancellation()
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                    throw LocalSendTransferError.fileUnreadable(url.lastPathComponent)
                }
                var source = url
                if isDirectory.boolValue {
                    source = try await FileShelfTransformService.zip([url], archiveName: url.lastPathComponent)
                    archives.append(source)
                }
                files.append(try await Task.detached(priority: .userInitiated) {
                    try LocalSendRequestBuilder.outgoingFile(id: UUID().uuidString, url: source)
                }.value)
            }
        } catch {
            discard(archives)
            if error is CancellationError { throw LocalSendTransferError.cancelled }
            if let transfer = error as? LocalSendTransferError { throw transfer }
            throw LocalSendTransferError.fileUnreadable(urls.first?.lastPathComponent ?? "")
        }
        return Result(files: files, temporaryArchives: archives)
    }

    static func discard(_ archives: [URL]) {
        for archive in archives { try? FileManager.default.trashItem(at: archive, resultingItemURL: nil) }
    }
}
