import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class DownloadLifecycleRegressionTests: XCTestCase {
    func testToolDownloadCancelsOversizedDeclaredAndStreamingResponses() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        for (written, expected) in [(Int64(129), Int64(-1)), (Int64(1), Int64(1_000_000_000))] {
            let delegate = NetworkDownloadSizeLimit(maximumBytes: 128)
            let task = session.downloadTask(with: URL(string: "https://example.com/tool")!)
            delegate.urlSession(session, downloadTask: task, didWriteData: written,
                                totalBytesWritten: written, totalBytesExpectedToWrite: expected)
            XCTAssertTrue(delegate.exceeded)
            XCTAssertTrue(task.state == .canceling || task.state == .completed)
        }
        let exact = NetworkDownloadSizeLimit(maximumBytes: 128)
        let task = session.downloadTask(with: URL(string: "https://example.com/tool")!)
        exact.urlSession(session, downloadTask: task, didWriteData: 128, totalBytesWritten: 128, totalBytesExpectedToWrite: 128)
        XCTAssertFalse(exact.exceeded)
        task.cancel()
    }

    func testToolDownloadRefusesInsecureRedirects() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let delegate = NetworkDownloadSizeLimit(maximumBytes: 128)
        let task = session.downloadTask(with: URL(string: "https://example.com/tool")!)
        defer { task.cancel() }
        let response = HTTPURLResponse(url: task.originalRequest!.url!, statusCode: 302, httpVersion: nil, headerFields: nil)!
        var redirected: URLRequest?
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: URL(string: "http://example.com/tool")!)) { redirected = $0 }
        XCTAssertNil(redirected)
        delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
            newRequest: URLRequest(url: URL(string: "https://example.com/new-tool")!)) { redirected = $0 }
        XCTAssertEqual(redirected?.url?.scheme, "https")
    }

    @MainActor
    func testOldPreparationCancellationAndFailureCannotReplaceNewDownload() async throws {
        for failure in [CancellationError() as Error, URLError(.notConnectedToInternet)] {
            let probe = PreparationProbe()
            let service = VideoDownloadService(prepareEngine: { try await probe.prepare() },
                prepareFFmpeg: { URL(fileURLWithPath: "/usr/bin/true") })
            service.start(url: URL(string: "https://example.com/first")!, preferences: LegacyTestDefaults.videoDownloader)
            try await waitForRequests(1, probe: probe)
            service.start(url: URL(string: "https://example.com/second")!, preferences: LegacyTestDefaults.videoDownloader)
            try await waitForRequests(2, probe: probe)
            let message = service.statusMessage
            await probe.failFirst(failure)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(service.phase, .preparing)
            XCTAssertEqual(service.statusMessage, message)
            service.cancel()
            await probe.failAll()
            try await Task.sleep(for: .milliseconds(10))
            XCTAssertEqual(service.phase, .idle)
        }
    }

    @MainActor
    func testLateCancelledMP3ConverterPreparationCannotLaunchOrReplaceNewRequest() async throws {
        for failure in [CancellationError() as Error, URLError(.notConnectedToInternet)] {
            let probe = PreparationProbe()
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("video-converter-preparation-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let service = VideoDownloadService(prepareEngine: { URL(fileURLWithPath: "/usr/bin/true") },
                prepareFFmpeg: { try await probe.prepare() }, downloadsDirectory: root)
            var preferences = LegacyTestDefaults.videoDownloader
            preferences.textOptions[VideoDownloaderWidgetPreferences.formatKey] = VideoDownloaderFormat.audioMP3.rawValue
            service.start(url: URL(string: "https://example.com/first")!, preferences: preferences)
            try await waitForRequests(1, probe: probe)
            XCTAssertEqual(service.phase, .preparing)
            service.start(url: URL(string: "https://example.com/second")!, preferences: LegacyTestDefaults.videoDownloader)
            try await waitForRequests(2, probe: probe)
            let message = service.statusMessage
            await probe.failFirst(failure)
            try await Task.sleep(for: .milliseconds(50))
            XCTAssertEqual(service.phase, .preparing)
            XCTAssertEqual(service.statusMessage, message)
            service.cancel()
            await probe.failAll()
            try await Task.sleep(for: .milliseconds(10))
            XCTAssertEqual(service.phase, .idle)
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path), "A cancelled preparation must not launch or create a workspace")
        }
    }

    func testWidgetResponseIsBoundedWithAndWithoutLengthHeader() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BoundedResponseProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let data = try await WidgetPackageStore.boundedData(from: URL(string: "https://example.com/exact")!, session: session, maximumBytes: 128)
        XCTAssertEqual(data, Data(repeating: 42, count: 128))
        for path in ["unknown-length", "declared-large"] {
            do {
                _ = try await WidgetPackageStore.boundedData(from: URL(string: "https://example.com/\(path)")!, session: session, maximumBytes: 128)
                XCTFail("Oversized response must be refused")
            } catch WidgetPackageStoreError.packageTooLarge {} catch { XCTFail("Unexpected error: \(error)") }
        }
    }

    @MainActor
    private func waitForRequests(_ count: Int, probe: PreparationProbe) async throws {
        for _ in 0..<500 {
            if await probe.count == count { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Preparation was not started")
    }
}

private actor PreparationProbe {
    private var pending: [CheckedContinuation<URL, Error>] = []
    var count: Int { pending.count }
    func prepare() async throws -> URL {
        try await withCheckedThrowingContinuation { pending.append($0) }
    }
    func failFirst(_ error: Error) { pending.removeFirst().resume(throwing: error) }
    func failAll() {
        let continuations = pending
        pending = []
        continuations.forEach { $0.resume(throwing: CancellationError()) }
    }
}

private final class BoundedResponseProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let path = request.url!.lastPathComponent
        let header = path == "declared-large" ? ["Content-Length": "1000000000"] : [:]
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: header)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(repeating: 42, count: path == "exact" ? 128 : 129))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
