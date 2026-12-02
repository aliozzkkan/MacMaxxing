import Foundation
import MacMaxxingCore

/// Small responses are bounded before appending each chunk. Speed probes only
/// count a bounded prefix, so even a server ignoring Range cannot fill memory.
enum BoundedHTTPReader {
    struct Response: Sendable {
        let data: Data
        let byteCount: Int
        let response: HTTPURLResponse
    }

    enum Mode: Sendable, Equatable { case data, countedPrefix }

    /// Which redirects a read may follow. `anyHTTPS` is the behaviour every system reader relies on;
    /// `httpsHosts` keeps a read on the given hosts (case-insensitive) and the default https port,
    /// so a redirect cannot carry a request's headers and body somewhere else.
    enum RedirectPolicy: Sendable, Equatable {
        case anyHTTPS
        case httpsHosts(Set<String>)
    }

    enum ReadError: Error, Equatable, LocalizedError {
        case redirectNotAllowed

        var errorDescription: String? {
            switch self {
            case .redirectNotAllowed: return "redirect target not allowed"
            }
        }
    }

    /// Counts application-owned buffering, separately from transport buffers
    /// or bytes a server may already have sent when cancellation reaches it.
    final class Metrics: @unchecked Sendable {
        private let lock = NSLock()
        private var peak = 0
        var peakBufferedBytes: Int { lock.lock(); defer { lock.unlock() }; return peak }
        fileprivate func buffered(_ count: Int) { lock.lock(); peak = max(peak, count); lock.unlock() }
    }

    static func read(
        _ request: URLRequest, maximumBytes: Int, timeout: TimeInterval,
        mode: Mode = .data, requireSuccess: Bool = true, mimePrefix: String? = nil,
        redirectPolicy: RedirectPolicy = .anyHTTPS,
        configuration: URLSessionConfiguration = .ephemeral, metrics: Metrics? = nil
    ) async throws -> Response {
        try Task.checkCancellation()
        let operation = Operation(request: request, maximumBytes: maximumBytes, timeout: timeout,
                                  mode: mode, requireSuccess: requireSuccess, mimePrefix: mimePrefix,
                                  redirectPolicy: redirectPolicy, configuration: configuration, metrics: metrics)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                operation.start { continuation.resume(with: $0) }
            }
        } onCancel: {
            operation.cancel()
        }
    }

    /// The synchronous system readers already run outside the main thread
    /// (detached refresh tasks), so blocking on a `BlockingLatch` is safe here;
    /// async callers use `read(_:...)` instead.
    /// Check their parent task while waiting, and stop the actual network task.
    static func readSynchronously(
        _ request: URLRequest, maximumBytes: Int, timeout: TimeInterval,
        requireSuccess: Bool = true, mimePrefix: String? = nil,
        configuration: URLSessionConfiguration = .ephemeral, metrics: Metrics? = nil
    ) throws -> Response {
        try Task.checkCancellation()
        let operation = Operation(request: request, maximumBytes: maximumBytes, timeout: timeout,
                                  mode: .data, requireSuccess: requireSuccess, mimePrefix: mimePrefix,
                                  redirectPolicy: .anyHTTPS, configuration: configuration, metrics: metrics)
        let box = ResultBox()
        let ready = BlockingLatch()
        operation.start { result in box.store(result); ready.signal() }
        while !ready.wait(timeout: 0.05) {
            if Task.isCancelled { operation.cancel() }
        }
        try Task.checkCancellation()
        return try box.load().get()
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<Response, Error>?
        func store(_ result: Result<Response, Error>) { lock.lock(); self.result = result; lock.unlock() }
        func load() -> Result<Response, Error> {
            lock.lock(); defer { lock.unlock() }
            return result ?? .failure(URLError(.unknown))
        }
    }

    private final class Operation: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private let request: URLRequest
        private let maximumBytes: Int
        private let timeout: TimeInterval
        private let mode: Mode
        private let requireSuccess: Bool
        private let mimePrefix: String?
        private let redirectPolicy: RedirectPolicy
        private let configuration: URLSessionConfiguration
        private let metrics: Metrics?
        private var session: URLSession?
        private var task: URLSessionDataTask?
        private var deadline: DispatchWorkItem?
        private var completion: (@Sendable (Result<Response, Error>) -> Void)?
        private var terminal: Result<Response, Error>?
        private var response: HTTPURLResponse?
        private var data = Data()
        private var byteCount = 0

        init(request: URLRequest, maximumBytes: Int, timeout: TimeInterval, mode: Mode,
             requireSuccess: Bool, mimePrefix: String?, redirectPolicy: RedirectPolicy,
             configuration: URLSessionConfiguration, metrics: Metrics?) {
            self.request = request
            self.maximumBytes = maximumBytes
            self.timeout = timeout
            self.mode = mode
            self.requireSuccess = requireSuccess
            self.mimePrefix = mimePrefix
            self.redirectPolicy = redirectPolicy
            self.configuration = configuration
            self.metrics = metrics
        }

        func start(_ completion: @escaping @Sendable (Result<Response, Error>) -> Void) {
            lock.lock()
            if let terminal { lock.unlock(); completion(terminal); return }
            self.completion = completion
            guard maximumBytes > 0, maximumBytes < Int.max, timeout.isFinite, timeout > 0,
                  request.url?.scheme?.lowercased() == "https" else {
                lock.unlock(); finish(.failure(URLError(.badURL))); return
            }
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            self.session = session
            let task = session.dataTask(with: request)
            self.task = task
            let deadline = DispatchWorkItem { [weak self] in self?.finish(.failure(URLError(.timedOut))) }
            self.deadline = deadline
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
            task.resume()
            lock.unlock()
        }

        func cancel() { finish(.failure(CancellationError())) }

        private func finish(_ result: Result<Response, Error>) {
            lock.lock()
            guard terminal == nil else { lock.unlock(); return }
            terminal = result
            let completion = self.completion
            self.completion = nil
            let task = self.task
            let session = self.session
            self.task = nil
            self.session = nil
            deadline?.cancel()
            deadline = nil
            data = Data()
            lock.unlock()
            task?.cancel()
            session?.invalidateAndCancel()
            completion?(result)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                        didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let http = response as? HTTPURLResponse,
                  http.url?.scheme?.lowercased() == "https",
                  !requireSuccess || (200..<300).contains(http.statusCode),
                  mimePrefix.map({ http.mimeType?.lowercased().hasPrefix($0) == true }) ?? true else {
                completionHandler(.cancel)
                finish(.failure(URLError(.badServerResponse)))
                return
            }
            if mode == .data, http.expectedContentLength > maximumBytes {
                completionHandler(.cancel)
                finish(.failure(CocoaError(.fileReadTooLarge)))
                return
            }
            lock.lock()
            guard terminal == nil else { lock.unlock(); completionHandler(.cancel); return }
            self.response = http
            lock.unlock()
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            lock.lock()
            guard terminal == nil, let response else { lock.unlock(); return }
            let remaining = maximumBytes - byteCount
            if mode == .data, chunk.count > remaining {
                lock.unlock(); finish(.failure(CocoaError(.fileReadTooLarge))); return
            }
            byteCount += min(chunk.count, remaining)
            if mode == .data { data.append(chunk) }
            metrics?.buffered(data.count)
            let result = Response(data: data, byteCount: byteCount, response: response)
            let reachedPrefix = mode == .countedPrefix && byteCount == maximumBytes
            lock.unlock()
            if reachedPrefix { finish(.success(result)) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { finish(.failure(error)); return }
            lock.lock()
            let result = response.map { Response(data: data, byteCount: byteCount, response: $0) }
            lock.unlock()
            if let result { finish(.success(result)) }
            else { finish(.failure(URLError(.badServerResponse))) }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, url.scheme?.lowercased() == "https" else {
                completionHandler(nil); return
            }
            guard redirectPolicy.allows(url) else {
                // Fail the read first, so the redirect response itself is never handed back either.
                finish(.failure(ReadError.redirectNotAllowed))
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }
    }
}

extension BoundedHTTPReader.RedirectPolicy {
    func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https" else { return false }
        switch self {
        case .anyHTTPS:
            return true
        case .httpsHosts(let hosts):
            guard let host = url.host?.lowercased(),
                  hosts.contains(where: { $0.lowercased() == host }) else { return false }
            return url.port == nil || url.port == 443
        }
    }
}
