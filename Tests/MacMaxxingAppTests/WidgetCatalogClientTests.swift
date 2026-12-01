import CryptoKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class WidgetCatalogClientTests: XCTestCase {
    private let key = Curve25519.Signing.PrivateKey()
    private var keyID: String { CatalogTrust.keyID(for: key.publicKey.rawRepresentation) }
    private var base = URL(string: "https://catalog.invalid/")!
    private var cacheDirectory = URL(fileURLWithPath: "/")
    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        base = URL(string: "https://catalog-\(UUID().uuidString.lowercased()).test/")!
        cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("WidgetCatalogClientTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    // MARK: Fixtures

    private func makeClient(trusted: [String: Data]? = nil) -> WidgetCatalogClient {
        let fixedNow = self.fixedNow
        return WidgetCatalogClient(
            baseURL: base, session: StubURLProtocol.makeSession(),
            cache: WidgetCatalogCache(directory: cacheDirectory),
            trusted: trusted ?? [keyID: key.publicKey.rawRepresentation], now: { fixedNow })
    }

    private func entry(for package: Data = Data("package".utf8), sha: String? = nil, byteCount: Int? = nil) -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: "com.example.clock"), version: "1.0.0",
            packagePath: "packages/com.example.clock/1.0.0.mxwidget",
            sha256: sha ?? WidgetPackageStore.sha256(package), byteCount: byteCount ?? package.count,
            minimumHostVersion: "1.2.0", title: "Clock", summary: "A clock", category: "tools", systemImageName: "clock",
            author: WidgetPackageAuthor(name: "Ada"), githubLogin: "ada", isOfficial: false,
            sourceURL: URL(string: "https://github.com/ada/clock")!, capabilities: [], networkHosts: [],
            releaseNotes: ["en": "First"], previewPaths: [:], publishedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }

    private func index(sequence: Int) -> WidgetCatalogIndex {
        WidgetCatalogIndex(sequence: sequence, generatedAt: Date(timeIntervalSince1970: 1_700_000_100),
                           keyID: keyID, packages: [entry()])
    }

    private func revocations(sequence: Int) -> WidgetRevocationList {
        WidgetRevocationList(sequence: sequence, generatedAt: Date(timeIntervalSince1970: 1_700_000_100), keyID: keyID,
                             revoked: [WidgetRevocation(id: WidgetPackageID(rawValue: "com.example.clock"), versions: ["*"],
                                                        reason: ["en": "Bad"], revokedAt: Date(timeIntervalSince1970: 1_700_000_050))])
    }

    private func encode<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }

    private func url(_ path: String) -> URL { base.appendingPathComponent(path) }

    @discardableResult
    private func publishIndex(sequence: Int, etag: String? = nil, signWith signer: Curve25519.Signing.PrivateKey? = nil) throws -> WidgetCatalogIndex {
        let value = index(sequence: sequence)
        let data = try encode(value)
        let signature = CatalogSignature.sign(data, with: signer ?? key).base64EncodedData()
        StubURLProtocol.register(url("index.json"), .ok(data, etag: etag))
        StubURLProtocol.register(url("index.json.sig"), .ok(signature))
        return value
    }

    @discardableResult
    private func publishRevocations(sequence: Int, signWith signer: Curve25519.Signing.PrivateKey? = nil) throws -> WidgetRevocationList {
        let value = revocations(sequence: sequence)
        let data = try encode(value)
        StubURLProtocol.register(url("revoked.json"), .ok(data, etag: "\"r\(sequence)\""))
        StubURLProtocol.register(url("revoked.json.sig"), .ok(CatalogSignature.sign(data, with: signer ?? key).base64EncodedData()))
        return value
    }

    private func goOffline() {
        for name in ["index.json", "index.json.sig", "revoked.json", "revoked.json.sig"] {
            StubURLProtocol.register(url(name), .offline)
        }
    }

    private func cachedFile(_ name: String) -> Data? {
        try? Data(contentsOf: cacheDirectory.appendingPathComponent(name))
    }

    // MARK: Index

    func testFreshIndexIsCachedWithETag() async throws {
        let published = try publishIndex(sequence: 3, etag: "\"v3\"")
        let client = makeClient()

        let result = await client.refreshIndex()

        XCTAssertEqual(result, .updated)
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.index, published)
        XCTAssertEqual(snapshot?.isStale, false)
        XCTAssertEqual(snapshot?.fetchedAt, fixedNow)
        XCTAssertNotNil(cachedFile("index.json"))
        XCTAssertNotNil(cachedFile("index.json.sig"))
        XCTAssertEqual(cachedFile("index.etag").flatMap { String(data: $0, encoding: .utf8) }, "\"v3\"")
    }

    func testNotModifiedKeepsCache() async throws {
        let published = try publishIndex(sequence: 3, etag: "\"v3\"")
        let client = makeClient()
        _ = await client.refreshIndex()
        let cachedBefore = cachedFile("index.json")
        StubURLProtocol.register(url("index.json"), .notModified)

        let result = await client.refreshIndex()

        XCTAssertEqual(result, .notModified)
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.index, published)
        XCTAssertEqual(snapshot?.isStale, false)
        XCTAssertEqual(cachedFile("index.json"), cachedBefore)
        let requests = StubURLProtocol.requests(for: url("index.json"))
        XCTAssertNil(requests.first?.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "If-None-Match"), "\"v3\"")
    }

    func testBadSignatureKeepsPreviousIndex() async throws {
        let good = try publishIndex(sequence: 3, etag: "\"v3\"")
        let client = makeClient()
        _ = await client.refreshIndex()
        try publishIndex(sequence: 4, etag: "\"v4\"", signWith: Curve25519.Signing.PrivateKey())

        let result = await client.refreshIndex()

        XCTAssertEqual(result, .failed(.rejected(.badSignature)))
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.index, good)
        XCTAssertEqual(cachedFile("index.etag").flatMap { String(data: $0, encoding: .utf8) }, "\"v3\"")
    }

    func testLowerSequenceRejectedAndCacheKept() async throws {
        let good = try publishIndex(sequence: 5)
        let client = makeClient()
        _ = await client.refreshIndex()
        let cachedBefore = cachedFile("index.json")
        try publishIndex(sequence: 4)

        let result = await client.refreshIndex()

        XCTAssertEqual(result, .failed(.rejected(.staleSequence(current: 5, received: 4))))
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.index, good)
        XCTAssertEqual(cachedFile("index.json"), cachedBefore)
    }

    func testNetworkFailureKeepsLastGoodCatalog() async throws {
        let good = try publishIndex(sequence: 3)
        let client = makeClient()
        _ = await client.refreshIndex()
        goOffline()

        let result = await client.refreshIndex()

        XCTAssertEqual(result, .failed(.network))
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.index, good)
        XCTAssertEqual(snapshot?.isStale, true)

        let relaunched = makeClient()
        let restored = await relaunched.snapshot()
        XCTAssertEqual(restored?.index, good)
        XCTAssertEqual(restored?.isStale, true)
    }

    func testOversizedIndexRejected() async throws {
        let oversized = Data(count: WidgetCatalogClient.maximumIndexBytes + 1)
        StubURLProtocol.register(url("index.json"), .ok(oversized))
        StubURLProtocol.register(url("index.json.sig"), .ok(Data("sig".utf8)))
        let client = makeClient()

        let result = await client.refreshIndex()

        XCTAssertEqual(result, .failed(.tooLarge))
        let snapshot = await client.snapshot()
        XCTAssertNil(snapshot)
        XCTAssertNil(cachedFile("index.json"))
    }

    func testFirstLaunchWithoutNetworkHasNoSnapshotAndNoError() async {
        goOffline()
        let client = makeClient()

        let before = await client.snapshot()
        XCTAssertNil(before)
        let result = await client.refreshIndex()
        XCTAssertEqual(result, .failed(.network))
        let after = await client.snapshot()
        XCTAssertNil(after)
    }

    // MARK: Download

    private func packageURL() throws -> URL { try entry().packageURL(base: base) }

    func testDownloadURLUsesEntryPathUnderBase() async throws {
        let package = Data("package-bytes".utf8)
        let item = entry(for: package)
        let expected = try item.packageURL(base: base)
        XCTAssertEqual(expected, base.appendingPathComponent("packages/com.example.clock/1.0.0.mxwidget"))
        StubURLProtocol.register(expected, .ok(package))

        let data = try await makeClient().download(item)

        XCTAssertEqual(data, package)
        XCTAssertEqual(StubURLProtocol.requests(for: expected).count, 1)
    }

    func testDownloadRedirectOffHostFails() async throws {
        let package = Data("package".utf8)
        let item = entry(for: package)
        let evil = URL(string: "https://evil-\(UUID().uuidString.lowercased()).test/p.mxwidget")!
        StubURLProtocol.register(try item.packageURL(base: base), .redirect(to: evil))
        StubURLProtocol.register(evil, .ok(package))

        do {
            _ = try await makeClient().download(item)
            XCTFail("Expected the off-host redirect to fail")
        } catch {
            XCTAssertEqual(error as? CatalogClientError, .redirectNotAllowed)
        }
        XCTAssertTrue(StubURLProtocol.requests(for: evil).isEmpty)
    }

    func testDownloadDigestMismatch() async throws {
        let package = Data("package".utf8)
        let item = entry(for: package, sha: String(repeating: "0", count: 64))
        StubURLProtocol.register(try item.packageURL(base: base), .ok(package))

        do {
            _ = try await makeClient().download(item)
            XCTFail("Expected a digest mismatch")
        } catch {
            XCTAssertEqual(error as? CatalogClientError, .digestMismatch)
        }
    }

    func testDownloadByteCountMismatch() async throws {
        let package = Data("package".utf8)
        let item = entry(for: package, byteCount: package.count + 1)
        StubURLProtocol.register(try item.packageURL(base: base), .ok(package))

        do {
            _ = try await makeClient().download(item)
            XCTFail("Expected a byte count mismatch")
        } catch {
            XCTAssertEqual(error as? CatalogClientError, .byteCountMismatch)
        }
    }

    func testDownloadOverTwoMiBFails() async throws {
        let package = Data(count: WidgetPackageV2Validator.maximumEnvelopeBytes + 1)
        let item = entry(for: package)
        StubURLProtocol.register(try item.packageURL(base: base), .ok(package))

        do {
            _ = try await makeClient().download(item)
            XCTFail("Expected an oversized package to fail")
        } catch {
            XCTAssertEqual(error as? CatalogClientError, .tooLarge)
        }
    }

    // MARK: Revocations

    func testRevocationListRequiresValidSignature() async throws {
        try publishRevocations(sequence: 2, signWith: Curve25519.Signing.PrivateKey())
        let client = makeClient()

        let result = await client.refreshRevocations()

        XCTAssertEqual(result, .failed(.rejected(.badSignature)))
        XCTAssertNil(cachedFile("revoked.json"))
    }

    func testRevocationRefreshIndependentOfIndex() async throws {
        let list = try publishRevocations(sequence: 2)
        StubURLProtocol.register(url("index.json"), .offline)
        StubURLProtocol.register(url("index.json.sig"), .offline)
        let client = makeClient()

        let revocationResult = await client.refreshRevocations()
        let indexResult = await client.refreshIndex()

        XCTAssertEqual(revocationResult, .updated)
        XCTAssertEqual(indexResult, .failed(.network))
        XCTAssertNotNil(cachedFile("revoked.json"))

        try publishIndex(sequence: 1)
        _ = await client.refreshIndex()
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.revocations, list)
    }

    // MARK: Cache write failure never blocks verified data

    /// A cache whose directory path is a regular file, so every store throws.
    private func breakCache() throws {
        try Data("x".utf8).write(to: cacheDirectory)
    }

    func testIndexStaysLiveWhenCacheWriteFails() async throws {
        try breakCache()
        let published = try publishIndex(sequence: 3, etag: "\"v3\"")
        let client = makeClient()

        let result = await client.refreshIndex()

        XCTAssertEqual(result, .updated)
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.index, published)

        _ = await client.refreshIndex()
        let requests = StubURLProtocol.requests(for: url("index.json"))
        XCTAssertNil(requests.last?.value(forHTTPHeaderField: "If-None-Match"), "the ETag is dropped so the next refresh refetches")
    }

    func testRevocationsTakeEffectWhenCacheWriteFails() async throws {
        try breakCache()
        let list = try publishRevocations(sequence: 2)
        let client = makeClient()

        let result = await client.refreshRevocations()

        XCTAssertEqual(result, .updated)
        let current = await client.currentRevocations()
        XCTAssertEqual(current, list)
    }
}
