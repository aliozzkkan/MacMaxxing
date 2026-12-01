import Foundation

/// Serves registered replies by exact URL; unregistered URLs fail as offline. Use a unique host per test.
final class StubURLProtocol: URLProtocol, @unchecked Sendable {
    struct Reply: Sendable {
        var status: Int = 200
        var headers: [String: String] = [:]
        var body: Data = Data()
        var redirectTo: URL?
        var error: URLError?

        static func ok(_ body: Data, etag: String? = nil) -> Reply {
            Reply(headers: etag.map { ["ETag": $0] } ?? [:], body: body)
        }
        static let notModified = Reply(status: 304)
        static func redirect(to url: URL) -> Reply { Reply(status: 302, redirectTo: url) }
        static let offline = Reply(error: URLError(.notConnectedToInternet))
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String: Reply] = [:]
    nonisolated(unsafe) private static var seen: [String: [URLRequest]] = [:]

    static func register(_ url: URL, _ reply: Reply) {
        lock.lock(); replies[url.absoluteString] = reply; lock.unlock()
    }

    static func requests(for url: URL) -> [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return seen[url.absoluteString] ?? []
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
        Self.lock.lock()
        Self.seen[url.absoluteString, default: []].append(request)
        let reply = Self.replies[url.absoluteString]
        Self.lock.unlock()
        guard let reply else { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        if let error = reply.error { client?.urlProtocol(self, didFailWithError: error); return }
        if let target = reply.redirectTo {
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            return
        }
        var headers = reply.headers
        headers["Content-Length"] = headers["Content-Length"] ?? String(reply.body.count)
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !reply.body.isEmpty { client?.urlProtocol(self, didLoad: reply.body) }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
