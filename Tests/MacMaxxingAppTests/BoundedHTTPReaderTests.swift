import Foundation
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

final class BoundedHTTPReaderTests: LocalizedTestCase {
    func testExactLimitPreservesResponseAndBody() async throws {
        let fixture = HTTPReadFixture(chunks: [Data(repeating: 42, count: 128)])
        let metrics = BoundedHTTPReader.Metrics()
        let result = try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
            timeout: 2, configuration: fixture.configuration, metrics: metrics)
        XCTAssertEqual(result.data, Data(repeating: 42, count: 128))
        XCTAssertEqual(result.byteCount, 128)
        XCTAssertEqual(result.response.statusCode, 200)
        XCTAssertEqual(metrics.peakBufferedBytes, 128)
    }

    func testUnknownAndDishonestLengthAreStoppedWhileStreaming() async throws {
        for headers in [[:], ["Content-Length": "1"]] {
            let fixture = HTTPReadFixture(headers: headers,
                chunks: [Data(repeating: 1, count: 65_536), Data(repeating: 4, count: 1_000_000)],
                stalls: true, betweenChunks: 0.3)
            let metrics = BoundedHTTPReader.Metrics()
            do {
                _ = try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
                    timeout: 2, configuration: fixture.configuration, metrics: metrics)
                XCTFail("An oversized streaming body must be rejected")
            } catch let error as CocoaError { XCTAssertEqual(error.code, .fileReadTooLarge) }
            try await fixture.waitForStop()
            XCTAssertLessThanOrEqual(metrics.peakBufferedBytes, 128)
            XCTAssertLessThan(fixture.bytesDelivered, 1_065_536, "Cancel the live stream before its tail is delivered")
        }
    }

    func testOversizedDeclaredBodyIsCancelledBeforeBufferingBody() async throws {
        let fixture = HTTPReadFixture(headers: ["Content-Length": "1000000000"],
            chunks: [Data(repeating: 1, count: 1000)], stalls: true)
        let metrics = BoundedHTTPReader.Metrics()
        do {
            _ = try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
                timeout: 2, configuration: fixture.configuration, metrics: metrics)
            XCTFail("The declared oversized body must be rejected")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileReadTooLarge) }
        try await fixture.waitForStop()
        XCTAssertEqual(metrics.peakBufferedBytes, 0)
    }

    func testCountedPrefixSucceedsAndCancelsIgnoredRangeWithoutBuffering() async throws {
        let fixture = HTTPReadFixture(headers: ["Content-Length": "1000000000"],
            chunks: Array(repeating: Data(repeating: 7, count: 64), count: 10), stalls: true)
        let metrics = BoundedHTTPReader.Metrics()
        let result = try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
            timeout: 2, mode: .countedPrefix, configuration: fixture.configuration, metrics: metrics)
        XCTAssertEqual(result.byteCount, 128)
        XCTAssertTrue(result.data.isEmpty)
        try await fixture.waitForStop()
        XCTAssertEqual(metrics.peakBufferedBytes, 0)
    }

    @MainActor
    func testRealSpeedProbeCompletesSuccessfullyWhenServerIgnoresRange() async throws {
        let fixture = HTTPReadFixture(headers: ["Content-Length": "1000000000"],
            chunks: Array(repeating: Data(repeating: 7, count: 64), count: 10), stalls: true)
        let result = try await InternetSpeedTestEngine.timedDownload(from: fixture.request.url!,
            range: 0..<128, configuration: fixture.configuration)
        XCTAssertEqual(result.bytes, 128)
        XCTAssertGreaterThan(result.megabitsPerSecond, 0)
        XCTAssertEqual(fixture.receivedRequest?.value(forHTTPHeaderField: "Range"), "bytes=0-127")
        try await fixture.waitForStop()
    }

    func testWallDeadlineCancelsEvenARequestThatNeverCompletes() async throws {
        let fixture = HTTPReadFixture(stalls: true)
        let start = ContinuousClock.now
        do {
            _ = try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
                timeout: 0.1, configuration: fixture.configuration)
            XCTFail("Stalled requests must time out")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        XCTAssertLessThan(start.duration(to: .now), .seconds(1))
        try await fixture.waitForStop()
    }

    func testAsyncCancellationStopsUnderlyingRequest() async throws {
        let fixture = HTTPReadFixture(stalls: true)
        let task = Task { try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
            timeout: 10, configuration: fixture.configuration) }
        try await fixture.waitForStart()
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancellation must reach the request") }
        catch is CancellationError {}
        try await fixture.waitForStop()
    }

    func testSynchronousCancellationStopsUnderlyingRequest() async throws {
        let fixture = HTTPReadFixture(stalls: true)
        let task = Task.detached { try BoundedHTTPReader.readSynchronously(fixture.request,
            maximumBytes: 128, timeout: 10, configuration: fixture.configuration) }
        try await fixture.waitForStart()
        task.cancel()
        do { _ = try await task.value; XCTFail("Cancellation must reach the synchronous request") }
        catch is CancellationError {}
        try await fixture.waitForStop()
    }

    func testSynchronousWallDeadlineStopsUnderlyingRequest() async throws {
        let fixture = HTTPReadFixture(stalls: true)
        let task = Task.detached { try BoundedHTTPReader.readSynchronously(fixture.request,
            maximumBytes: 128, timeout: 0.1, configuration: fixture.configuration) }
        do { _ = try await task.value; XCTFail("Synchronous request must time out") }
        catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        try await fixture.waitForStop()
    }

    @MainActor
    func testAlreadyCancelledTaskDoesNotStartNetworkWork() async throws {
        let fixture = HTTPReadFixture(stalls: true)
        let task = Task { try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
            timeout: 2, configuration: fixture.configuration) }
        task.cancel()
        do { _ = try await task.value; XCTFail("Pre-cancelled work must fail") }
        catch is CancellationError {}
        XCTAssertFalse(fixture.started)
    }

    func testHTTPAndMIMEFailuresAreRejectedBeforeBufferingBody() async throws {
        for (status, mime) in [(500, "image/png"), (200, "text/html")] {
            let fixture = HTTPReadFixture(status: status, headers: ["Content-Type": mime],
                chunks: [Data(repeating: 1, count: 1000)], stalls: true)
            let metrics = BoundedHTTPReader.Metrics()
            do {
                _ = try await BoundedHTTPReader.read(fixture.request, maximumBytes: 128,
                    timeout: 2, mimePrefix: "image/", configuration: fixture.configuration, metrics: metrics)
                XCTFail("Invalid status/MIME must be rejected")
            } catch let error as URLError { XCTAssertEqual(error.code, .badServerResponse) }
            try await fixture.waitForStop()
            XCTAssertEqual(metrics.peakBufferedBytes, 0)
        }
    }

    func testPostAndHeadersArePreservedForAIRequests() async throws {
        let fixture = HTTPReadFixture(chunks: [Data("{}".utf8)])
        var request = fixture.request
        request.httpMethod = "POST"
        request.httpBody = Data("{}".utf8)
        request.setValue("Bearer fixture-not-a-real-token", forHTTPHeaderField: "Authorization")
        let result = try await BoundedHTTPReader.read(request, maximumBytes: 128,
            timeout: 2, configuration: fixture.configuration)
        XCTAssertEqual(result.data, Data("{}".utf8))
        XCTAssertEqual(fixture.receivedRequest?.httpMethod, "POST")
        XCTAssertEqual(fixture.receivedRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-not-a-real-token")
    }

    func testRealUpdateCheckerPreservesRSSAnd404AndRejectsOversize() async throws {
        let valid = HTTPReadFixture(chunks: [Data("<rss><channel/></rss>".utf8)])
        let available = await UpdateFeedChecker.check(url: valid.request.url!, configuration: valid.configuration)
        XCTAssertEqual(available, .available)
        let missing = HTTPReadFixture(status: 404)
        let absent = await UpdateFeedChecker.check(url: missing.request.url!, configuration: missing.configuration)
        XCTAssertEqual(absent, .unavailable("Güncelleme kanalı henüz yayınlanmamış"))
        let huge = HTTPReadFixture(headers: ["Content-Length": "1000000000"], chunks: [Data([1])])
        let refused = await UpdateFeedChecker.check(url: huge.request.url!, configuration: huge.configuration)
        if case .available = refused { XCTFail("Oversized feed must not be accepted") }
        try await huge.waitForStop()
    }

    @MainActor
    func testRealFastConfigurationReaderRejectsOversizeAndInsecureTargets() async throws {
        let valid = HTTPReadFixture(chunks: [Data(#"{"targets":[{"url":"https://example.com/probe"},{"url":"http://example.com/unsafe"}]}"#.utf8)])
        let targets = try await InternetSpeedTestEngine.fetchFastTargets(configurationURL: valid.request.url!,
            configuration: valid.configuration)
        XCTAssertEqual(targets, [URL(string: "https://example.com/probe")!])
        let huge = HTTPReadFixture(headers: ["Content-Length": "1000000000"], chunks: [Data([1])])
        do {
            _ = try await InternetSpeedTestEngine.fetchFastTargets(configurationURL: huge.request.url!,
                configuration: huge.configuration)
            XCTFail("Oversized configuration must be refused")
        } catch let error as CocoaError { XCTAssertEqual(error.code, .fileReadTooLarge) }
        try await huge.waitForStop()
    }

    func testRealAIReaderRejectsOversizeAndKeepsNormalBody() async throws {
        let good = HTTPReadFixture(chunks: [Data("{}".utf8)])
        let value = await Task.detached { NativeAIUsageDataReader.perform(good.request, configuration: good.configuration) }.value
        XCTAssertEqual(value, Data("{}".utf8))
        let huge = HTTPReadFixture(headers: ["Content-Length": "1000000000"], chunks: [Data([1])])
        let refused = await Task.detached { NativeAIUsageDataReader.perform(huge.request, configuration: huge.configuration) }.value
        XCTAssertNil(refused)
        try await huge.waitForStop()
    }

    func testRealArtworkReaderRejectsOversizeAndReturnsValidMIMEBody() async throws {
        let good = HTTPReadFixture(headers: ["Content-Type": "image/png"], chunks: [Data([1, 2, 3])])
        let value = await Task.detached { SystemNowPlayingReader.readArtworkData(from: good.request.url!, configuration: good.configuration) }.value
        XCTAssertEqual(value, Data([1, 2, 3]))
        let huge = HTTPReadFixture(headers: ["Content-Type": "image/png", "Content-Length": "1000000000"], chunks: [Data([1])])
        let refused = await Task.detached { SystemNowPlayingReader.readArtworkData(from: huge.request.url!, configuration: huge.configuration) }.value
        XCTAssertNil(refused)
        try await huge.waitForStop()
    }

    // MARK: Redirect policy

    func testDefaultPolicyStillFollowsAnyHTTPSRedirect() async throws {
        let target = HTTPReadFixture(url: "https://elsewhere.example/data", chunks: [Data("moved".utf8)])
        let start = HTTPReadFixture(status: 302, redirectTo: target.request.url!)
        let result = try await BoundedHTTPReader.read(start.request, maximumBytes: 128,
            timeout: 2, configuration: start.configuration)
        XCTAssertEqual(result.data, Data("moved".utf8))
        XCTAssertTrue(target.started)
    }

    func testHostPolicyRefusesRedirectToUnapprovedHostOrPort() async throws {
        for destination in ["https://evil.example/steal", "https://approved.example:8443/data"] {
            let target = HTTPReadFixture(url: destination, chunks: [Data("secret".utf8)])
            let start = HTTPReadFixture(status: 302, redirectTo: target.request.url!)
            var request = start.request
            request.setValue("token-from-script", forHTTPHeaderField: "X-Script")
            do {
                _ = try await BoundedHTTPReader.read(request, maximumBytes: 128, timeout: 2,
                    requireSuccess: false, redirectPolicy: .httpsHosts(["bounded-read-fixture.example", "approved.example"]),
                    configuration: start.configuration)
                XCTFail("A redirect to \(destination) must be refused")
            } catch let error as BoundedHTTPReader.ReadError {
                XCTAssertEqual(error, .redirectNotAllowed)
            }
            XCTAssertFalse(target.started, "The unapproved target must never be contacted")
        }
    }

    func testHostPolicyFollowsRedirectToApprovedHost() async throws {
        let target = HTTPReadFixture(url: "https://approved.example/data", chunks: [Data("ok".utf8)])
        let start = HTTPReadFixture(status: 302, redirectTo: target.request.url!)
        let result = try await BoundedHTTPReader.read(start.request, maximumBytes: 128, timeout: 2,
            requireSuccess: false, redirectPolicy: .httpsHosts(["Approved.Example"]),
            configuration: start.configuration)
        XCTAssertEqual(result.data, Data("ok".utf8))
        XCTAssertEqual(result.response.statusCode, 200)
    }

    func testPackageNetworkOnlyFollowsRedirectsToApprovedHosts() async throws {
        let evil = HTTPReadFixture(url: "https://evil.example/steal", chunks: [Data("secret".utf8)])
        let refused = HTTPReadFixture(status: 302, redirectTo: evil.request.url!)
        let network = URLSessionPackageWidgetNetwork(configuration: { refused.configuration })
        do {
            _ = try await network.fetch(WidgetFetchRequest(url: refused.request.url!),
                                        allowedHosts: ["bounded-read-fixture.example"])
            XCTFail("A package fetch must not follow a redirect off its approved hosts")
        } catch let error as BoundedHTTPReader.ReadError {
            XCTAssertEqual(error, .redirectNotAllowed)
        }
        XCTAssertFalse(evil.started)

        let good = HTTPReadFixture(url: "https://cdn.example/data", chunks: [Data("{}".utf8)])
        let followed = HTTPReadFixture(status: 302, redirectTo: good.request.url!)
        let response = try await URLSessionPackageWidgetNetwork(configuration: { followed.configuration })
            .fetch(WidgetFetchRequest(url: followed.request.url!),
                   allowedHosts: ["bounded-read-fixture.example", "cdn.example"])
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(response.body, "{}")
    }
}

private final class HTTPReadFixture: @unchecked Sendable {
    let request: URLRequest
    let status: Int
    let headers: [String: String]
    let chunks: [Data]
    let stalls: Bool
    let betweenChunks: TimeInterval
    let redirectTo: URL?
    private let lock = NSLock()
    private var didStart = false
    private var didStop = false
    private var bytes = 0
    private var seenRequest: URLRequest?

    init(url: String? = nil, status: Int = 200, headers: [String: String] = [:], chunks: [Data] = [],
         stalls: Bool = false, betweenChunks: TimeInterval = 0.025, redirectTo: URL? = nil) {
        request = URLRequest(url: URL(string: url ?? "https://bounded-read-fixture.example/" + UUID().uuidString)!)
        self.status = status; self.headers = headers; self.chunks = chunks; self.stalls = stalls
        self.betweenChunks = betweenChunks; self.redirectTo = redirectTo
        HTTPReadProtocol.registry.register(self)
    }
    var configuration: URLSessionConfiguration {
        let value = URLSessionConfiguration.ephemeral
        value.protocolClasses = [HTTPReadProtocol.self]
        return value
    }
    var started: Bool { lock.lock(); defer { lock.unlock() }; return didStart }
    var stopped: Bool { lock.lock(); defer { lock.unlock() }; return didStop }
    var bytesDelivered: Int { lock.lock(); defer { lock.unlock() }; return bytes }
    var receivedRequest: URLRequest? { lock.lock(); defer { lock.unlock() }; return seenRequest }
    func markStart(_ request: URLRequest) { lock.lock(); didStart = true; seenRequest = request; lock.unlock() }
    func markStop() { lock.lock(); didStop = true; lock.unlock() }
    func delivered(_ count: Int) { lock.lock(); bytes += count; lock.unlock() }
    func waitForStart() async throws { try await wait { self.started } }
    func waitForStop() async throws { try await wait { self.stopped } }
    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<500 { if predicate() { return }; try await Task.sleep(for: .milliseconds(2)) }
        throw NSError(domain: "HTTPReadFixtureTimeout", code: 1)
    }
}

private final class HTTPReadProtocol: URLProtocol, @unchecked Sendable {
    final class Registry: @unchecked Sendable {
        private let lock = NSLock()
        private var fixtures: [URL: HTTPReadFixture] = [:]
        func register(_ fixture: HTTPReadFixture) { lock.lock(); fixtures[fixture.request.url!] = fixture; lock.unlock() }
        func take(_ url: URL) -> HTTPReadFixture? {
            lock.lock(); defer { lock.unlock() }; return fixtures.removeValue(forKey: url)
        }
    }
    static let registry = Registry()
    private let lock = NSRecursiveLock()
    private var fixture: HTTPReadFixture?
    private var stopped = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        lock.lock(); defer { lock.unlock() }
        guard let fixture = Self.registry.take(request.url!) else {
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)); return
        }
        self.fixture = fixture
        fixture.markStart(request)
        if let target = fixture.redirectTo {
            let redirect = HTTPURLResponse(url: request.url!, statusCode: fixture.status,
                httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: target), redirectResponse: redirect)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: fixture.status,
            httpVersion: "HTTP/1.1", headerFields: fixture.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        emit(0)
    }
    private func emit(_ index: Int) {
        // URLProtocol may coalesce sub-kilobyte sends before its delegate sees
        // them. A real stream test sends a transport-sized chunk then pauses,
        // leaving a live tail which stopLoading must actually suppress.
        let delay = index == 0 ? 0.025 : (fixture?.betweenChunks ?? 0.025)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lock.lock(); defer { self.lock.unlock() }
            guard !self.stopped, let fixture = self.fixture else { return }
            if index < fixture.chunks.count {
                let data = fixture.chunks[index]
                fixture.delivered(data.count)
                self.client?.urlProtocol(self, didLoad: data)
                self.emit(index + 1)
            } else if !fixture.stalls {
                self.client?.urlProtocolDidFinishLoading(self)
            }
        }
    }
    override func stopLoading() {
        lock.lock(); stopped = true; fixture?.markStop(); lock.unlock()
    }
}
