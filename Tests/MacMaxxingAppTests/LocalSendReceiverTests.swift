import CryptoKit
import Foundation
import Security
@testable import MacMaxxingApp
import XCTest

/// LocalSend alma tarafı: sertifika, JSON, oturum kuralları ve loopback üzerinden uçtan uca aktarım.
/// Her şey geçici klasörlerde çalışır; anahtar zincirine hiçbir şey yazılmaz.
final class LocalSendReceiverTests: XCTestCase {
    private var cleanup: [URL] = []

    override func tearDown() {
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
        cleanup = []
        super.tearDown()
    }

    // MARK: Helpers

    private func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LocalSendReceiverTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        cleanup.append(url)
        return url
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var _events: [LocalSendReceiverEvent] = []
        private var _stored: [URL] = []
        private var _asked: [LocalSendIncomingTransfer] = []
        var events: [LocalSendReceiverEvent] { lock.lock(); defer { lock.unlock() }; return _events }
        var stored: [URL] { lock.lock(); defer { lock.unlock() }; return _stored }
        var asked: [LocalSendIncomingTransfer] { lock.lock(); defer { lock.unlock() }; return _asked }
        func add(_ event: LocalSendReceiverEvent) { lock.lock(); _events.append(event); lock.unlock() }
        func add(stored url: URL) { lock.lock(); _stored.append(url); lock.unlock() }
        func add(asked transfer: LocalSendIncomingTransfer) { lock.lock(); _asked.append(transfer); lock.unlock() }
    }

    private struct Rig {
        var engine: LocalSendReceiverEngine
        var recorder: Recorder
        var shelf: URL
    }

    private func makeRig(pin: String? = nil, approve: Bool? = true, trusted: Bool = false, approvalTimeout: TimeInterval = 30,
                         free: Int64? = nil, maximumFileSize: Int64 = LocalSendReceiverConfiguration.maximumFileSize) -> Rig {
        let root = tempDirectory()
        let shelf = root.appendingPathComponent("shelf", isDirectory: true)
        let recorder = Recorder()
        var configuration = LocalSendReceiverConfiguration(
            ownInfo: { LocalSendPeerInfo(alias: "Test Mac", deviceModel: "Mac", deviceType: .desktop,
                                         fingerprint: String(repeating: "ab", count: 32), port: 1, scheme: .http) },
            destinationDirectory: shelf)
        configuration.temporaryDirectory = root.appendingPathComponent("tmp", isDirectory: true)
        configuration.pin = { pin }
        configuration.isTrusted = { _ in trusted }
        configuration.approvalTimeout = approvalTimeout
        configuration.maximumFileSize = maximumFileSize
        configuration.freeDiskSpace = { _ in free }
        configuration.askApproval = { transfer, answer in
            recorder.add(asked: transfer)
            if let approve { answer(approve) }
        }
        configuration.onEvent = { recorder.add($0) }
        configuration.onFileStored = { recorder.add(stored: $0) }
        return Rig(engine: LocalSendReceiverEngine(configuration: configuration), recorder: recorder, shelf: shelf)
    }

    private func prepareBody(files: [(id: String, name: String, size: Int64, sha: String?)] = [("f1", "merhaba.txt", 5, nil)]) throws -> Data {
        let sender = LocalSendPeerInfo(alias: "Pixel", deviceModel: "Pixel 9", deviceType: .mobile,
                                       fingerprint: String(repeating: "cd", count: 32), port: 53317, scheme: .https)
        var map: [String: LocalSendFileDescriptor] = [:]
        for file in files {
            map[file.id] = LocalSendFileDescriptor(id: file.id, fileName: file.name, size: file.size, fileType: "text/plain", sha256: file.sha)
        }
        return try JSONEncoder().encode(LocalSendPrepareUploadRequest(info: sender, files: map))
    }

    private func call(_ engine: LocalSendReceiverEngine, _ request: LocalSendHTTPRequest) async -> LocalSendHTTPResponse {
        await withCheckedContinuation { continuation in engine.handle(request) { continuation.resume(returning: $0) } }
    }

    private func prepare(_ engine: LocalSendReceiverEngine, query: [String: String] = [:], body: Data? = nil) async throws -> LocalSendHTTPResponse {
        let data = try body ?? prepareBody()
        return await call(engine, LocalSendHTTPRequest(method: "POST", path: LocalSendProtocol.apiPrefix + "/prepare-upload",
                                                      query: query, body: data, remoteHost: "10.0.0.2"))
    }

    private func accepted(_ response: LocalSendHTTPResponse) throws -> LocalSendPrepareUploadResponse {
        XCTAssertEqual(response.status, 200)
        return try JSONDecoder().decode(LocalSendPrepareUploadResponse.self, from: response.body)
    }

    private func store(_ engine: LocalSendReceiverEngine, session: LocalSendPrepareUploadResponse, fileID: String = "f1",
                       content: Data) -> LocalSendHTTPResponse {
        let query = ["sessionId": session.sessionId, "fileId": fileID, "token": session.files[fileID] ?? "x"]
        switch engine.authorizeUpload(query: query, contentLength: Int64(content.count)) {
        case .failure(let response):
            return response
        case .success(let ticket):
            let temp = engine.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            FileManager.default.createFile(atPath: temp.path, contents: content)
            return engine.completeUpload(ticket, temporaryFile: temp, receivedBytes: Int64(content.count),
                                         sha256: SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined())
        }
    }

    // MARK: Certificate

    private func makeTestKey() throws -> SecKey {
        // Not permanent: the test must not touch the user's keychain.
        let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits as String: 256]
        var error: Unmanaged<CFError>?
        return try XCTUnwrap(SecKeyCreateRandomKey(attributes as CFDictionary, &error))
    }

    func testDERPrimitives() {
        XCTAssertEqual(LocalSendDER.length(5), [5])
        XCTAssertEqual(LocalSendDER.length(300), [0x82, 0x01, 0x2C])
        XCTAssertEqual(LocalSendDER.oid([1, 2, 840, 10045, 2, 1]), [0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01])
        XCTAssertEqual(LocalSendDER.integer(2), [0x02, 0x01, 0x02])
        XCTAssertEqual(LocalSendDER.integer(unsigned: [0x80]), [0x02, 0x02, 0x00, 0x80])
    }

    func testCertificateIsAcceptedBySecurityFramework() throws {
        let key = try makeTestKey()
        let der = try LocalSendCertificateBuilder.makeCertificate(privateKey: key, commonName: "MacMaxxing LocalSend Test")
        let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, der as CFData))
        XCTAssertEqual(SecCertificateCopySubjectSummary(certificate) as String?, "MacMaxxing LocalSend Test")
        XCTAssertNotNil(SecCertificateCopyKey(certificate))
        XCTAssertEqual(SecCertificateCopyData(certificate) as Data, der)

        // The signature must verify with the certificate's own public key.
        let publicKey = try XCTUnwrap(SecCertificateCopyKey(certificate))
        XCTAssertEqual(SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
                       SecKeyCopyExternalRepresentation(try XCTUnwrap(SecKeyCopyPublicKey(key)), nil) as Data?)
    }

    func testFingerprintIsSixtyFourLowercaseHexCharacters() throws {
        let der = try LocalSendCertificateBuilder.makeCertificate(privateKey: try makeTestKey(), commonName: "x")
        let fingerprint = LocalSendCertificateBuilder.fingerprint(of: der)
        XCTAssertEqual(fingerprint.count, 64)
        XCTAssertTrue(fingerprint.allSatisfy { $0.isHexDigit && !$0.isUppercase })
        XCTAssertEqual(fingerprint, SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined())
        XCTAssertTrue(LocalSendCertificatePolicy.accepts(certificateData: der, expectedFingerprint: fingerprint))
    }

    // MARK: JSON

    func testPrepareUploadRequestParsesRealWorldPayload() throws {
        let json = """
        {"info":{"alias":"Pixel","version":"2.0","deviceModel":"Pixel 9","deviceType":"mobile","fingerprint":"abc","port":53317,"protocol":"https","download":false},
         "files":{"f1":{"id":"f1","fileName":"a.jpg","size":12,"fileType":"image/jpeg","sha256":"aa","preview":"x"},
                  "f2":{"id":"f2","fileName":"b.txt","size":3,"fileType":"text/plain"}}}
        """
        let parsed = try JSONDecoder().decode(LocalSendPrepareUploadRequest.self, from: Data(json.utf8))
        XCTAssertEqual(parsed.info.alias, "Pixel")
        XCTAssertEqual(parsed.files.count, 2)
        XCTAssertEqual(parsed.files["f1"]?.sha256, "aa")
        XCTAssertNil(parsed.files["f2"]?.sha256)
    }

    func testPrepareUploadResponseRoundTrip() throws {
        let response = LocalSendPrepareUploadResponse(sessionId: "s", files: ["f1": "t1"])
        let decoded = try JSONDecoder().decode(LocalSendPrepareUploadResponse.self, from: JSONEncoder().encode(response))
        XCTAssertEqual(decoded, response)
    }

    func testInvalidBodyIsBadRequest() async throws {
        let rig = makeRig()
        let response = try await prepare(rig.engine, body: Data("not json".utf8))
        XCTAssertEqual(response.status, 400)
        let empty = try await prepare(rig.engine, body: try prepareBody(files: []))
        XCTAssertEqual(empty.status, 400)
    }

    func testInfoEndpointReturnsOwnDevice() async throws {
        let rig = makeRig()
        let response = await call(rig.engine, LocalSendHTTPRequest(method: "GET", path: LocalSendProtocol.apiPrefix + "/info"))
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(try JSONDecoder().decode(LocalSendPeerInfo.self, from: response.body).alias, "Test Mac")
    }

    // MARK: Session rules

    func testAcceptedTransferStoresFileInShelfDirectory() async throws {
        let rig = makeRig()
        let session = try accepted(try await prepare(rig.engine))
        XCTAssertEqual(session.files.keys.sorted(), ["f1"])
        XCTAssertEqual(rig.recorder.asked.first?.sender.alias, "Pixel")

        XCTAssertEqual(store(rig.engine, session: session, content: Data("hello".utf8)).status, 200)
        let target = rig.shelf.appendingPathComponent("merhaba.txt")
        XCTAssertEqual(try Data(contentsOf: target), Data("hello".utf8))
        XCTAssertEqual(rig.recorder.stored, [target])
        XCTAssertTrue(rig.recorder.events.contains(.finished(fileCount: 1)))
        XCTAssertFalse(rig.engine.hasActiveSession)
    }

    func testWrongTokenIsForbidden() async throws {
        let rig = makeRig()
        let session = try accepted(try await prepare(rig.engine))
        let bad = rig.engine.authorizeUpload(query: ["sessionId": session.sessionId, "fileId": "f1", "token": "nope"], contentLength: 5)
        guard case .failure(let response) = bad else { return XCTFail("token accepted") }
        XCTAssertEqual(response.status, 403)
        let wrongSession = rig.engine.authorizeUpload(query: ["sessionId": "other", "fileId": "f1", "token": session.files["f1"]!], contentLength: 5)
        guard case .failure(let second) = wrongSession else { return XCTFail("session accepted") }
        XCTAssertEqual(second.status, 403)
        let missing = rig.engine.authorizeUpload(query: ["sessionId": session.sessionId], contentLength: 5)
        guard case .failure(let third) = missing else { return XCTFail("missing params accepted") }
        XCTAssertEqual(third.status, 400)
        XCTAssertEqual(rig.recorder.stored, [])
    }

    func testPINGate() async throws {
        let rig = makeRig(pin: "1234")
        let none = try await prepare(rig.engine)
        XCTAssertEqual(none.status, 401)
        let wrong = try await prepare(rig.engine, query: ["pin": "0000"])
        XCTAssertEqual(wrong.status, 401)
        XCTAssertTrue(rig.recorder.asked.isEmpty, "the user is never asked before the PIN is right")
        let right = try await prepare(rig.engine, query: ["pin": "1234"])
        XCTAssertEqual(right.status, 200)
    }

    func testPINBruteForceIsRateLimited() async throws {
        let rig = makeRig(pin: "1234")
        for _ in 0..<LocalSendReceiverEngine.maximumPINAttempts {
            let response = try await prepare(rig.engine, query: ["pin": "bad"])
            XCTAssertEqual(response.status, 401)
        }
        let blocked = try await prepare(rig.engine, query: ["pin": "1234"])
        XCTAssertEqual(blocked.status, 429)
    }

    func testDeclinedTransferIsForbidden() async throws {
        let rig = makeRig(approve: false)
        let response = try await prepare(rig.engine)
        XCTAssertEqual(response.status, 403)
        XCTAssertFalse(rig.engine.hasActiveSession)
    }

    func testUnansweredApprovalTimesOutWithForbidden() async throws {
        let rig = makeRig(approve: nil, approvalTimeout: 0.2)
        let started = Date()
        let response = try await prepare(rig.engine)
        XCTAssertEqual(response.status, 403)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 0.15)
        XCTAssertTrue(rig.recorder.events.contains { if case .approvalClosed = $0 { return true } else { return false } })
        // The slot is free again.
        XCTAssertFalse(rig.engine.hasActiveSession)
    }

    func testSecondTransferWhileBusyIsConflict() async throws {
        let rig = makeRig()
        _ = try accepted(try await prepare(rig.engine))
        let second = try await prepare(rig.engine)
        XCTAssertEqual(second.status, 409)
    }

    func testTrustedSenderSkipsTheQuestion() async throws {
        let rig = makeRig(approve: nil, trusted: true)
        let response = try await prepare(rig.engine)
        XCTAssertEqual(response.status, 200)
        XCTAssertTrue(rig.recorder.asked.isEmpty)
    }

    func testOversizedFilesAreRefused() async throws {
        let rig = makeRig(maximumFileSize: 10)
        let big = try await prepare(rig.engine, body: try prepareBody(files: [("f1", "big.bin", 11, nil)]))
        XCTAssertEqual(big.status, 413)
        let mixed = try accepted(try await prepare(rig.engine, body: try prepareBody(files: [("f1", "big.bin", 11, nil), ("f2", "ok.txt", 3, nil)])))
        XCTAssertEqual(mixed.files.keys.sorted(), ["f2"])
        let fourGB = LocalSendReceiverConfiguration.maximumFileSize
        XCTAssertEqual(fourGB, 4 * 1024 * 1024 * 1024)
    }

    func testNotEnoughDiskSpaceIsRefused() async throws {
        let rig = makeRig(free: 1000)
        let response = try await prepare(rig.engine)
        XCTAssertEqual(response.status, 507)
    }

    func testChecksumMismatchIsRejectedAndNothingIsStored() async throws {
        let rig = makeRig()
        let session = try accepted(try await prepare(rig.engine, body: try prepareBody(files: [("f1", "a.txt", 5, String(repeating: "0", count: 64))])))
        XCTAssertEqual(store(rig.engine, session: session, content: Data("hello".utf8)).status, 422)
        XCTAssertEqual(rig.recorder.stored, [])
    }

    func testSizeMismatchIsRejected() async throws {
        let rig = makeRig()
        let session = try accepted(try await prepare(rig.engine))
        let result = rig.engine.authorizeUpload(query: ["sessionId": session.sessionId, "fileId": "f1", "token": session.files["f1"]!],
                                                contentLength: 99)
        guard case .failure(let response) = result else { return XCTFail("size accepted") }
        XCTAssertEqual(response.status, 400)
    }

    func testCancelEndsSessionAndReportsReceivedFiles() async throws {
        let rig = makeRig()
        let session = try accepted(try await prepare(rig.engine, body: try prepareBody(files: [("f1", "a.txt", 1, nil), ("f2", "b.txt", 1, nil)])))
        XCTAssertEqual(store(rig.engine, session: session, fileID: "f1", content: Data("a".utf8)).status, 200)
        let response = await call(rig.engine, LocalSendHTTPRequest(method: "POST", path: LocalSendProtocol.apiPrefix + "/cancel",
                                                                  query: ["sessionId": session.sessionId]))
        XCTAssertEqual(response.status, 200)
        XCTAssertFalse(rig.engine.hasActiveSession)
        XCTAssertTrue(rig.recorder.events.contains(.ended(received: 1)))
        // The old token is dead.
        XCTAssertEqual(store(rig.engine, session: session, fileID: "f2", content: Data("b".utf8)).status, 403)
    }

    func testIdleSessionExpires() async throws {
        let rig = makeRigWithClock()
        let session = try accepted(try await prepare(rig.rig.engine))
        rig.clock.advance(by: 500)
        XCTAssertFalse(rig.rig.engine.hasActiveSession)
        XCTAssertEqual(store(rig.rig.engine, session: session, content: Data("hello".utf8)).status, 403)
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var now = Date()
        var current: Date { lock.lock(); defer { lock.unlock() }; return now }
        func advance(by seconds: TimeInterval) { lock.lock(); now = now.addingTimeInterval(seconds); lock.unlock() }
    }

    private func makeRigWithClock() -> (rig: Rig, clock: Clock) {
        let root = tempDirectory()
        let clock = Clock()
        let recorder = Recorder()
        var configuration = LocalSendReceiverConfiguration(
            ownInfo: { LocalSendPeerInfo(alias: "Test Mac", fingerprint: "f", scheme: .http) },
            destinationDirectory: root.appendingPathComponent("shelf"))
        configuration.temporaryDirectory = root.appendingPathComponent("tmp")
        configuration.freeDiskSpace = { _ in nil }
        configuration.clock = { clock.current }
        configuration.askApproval = { _, answer in answer(true) }
        configuration.onEvent = { recorder.add($0) }
        return (Rig(engine: LocalSendReceiverEngine(configuration: configuration), recorder: recorder, shelf: root), clock)
    }

    // MARK: File names

    func testFileNamesCannotEscapeTheShelfFolder() {
        XCTAssertEqual(LocalSendReceiverEngine.safeFileName("../../etc/passwd"), "passwd")
        XCTAssertEqual(LocalSendReceiverEngine.safeFileName("a\\b\\c.txt"), "c.txt")
        XCTAssertEqual(LocalSendReceiverEngine.safeFileName(".hidden"), "hidden")
        XCTAssertEqual(LocalSendReceiverEngine.safeFileName("a:b.txt"), "ab.txt")
        XCTAssertFalse(LocalSendReceiverEngine.safeFileName("..").isEmpty)
        XCTAssertEqual(LocalSendReceiverEngine.safeFileName("photo\u{202E}gpj.exe"), "photogpj.exe")
        XCTAssertEqual(LocalSendReceiverEngine.safeFileName("a\u{200B}b\u{FEFF}c\u{2066}d\u{2069}.txt"), "abcd.txt")
        XCTAssertEqual(LocalSendReceiverEngine.safeFileName("a\u{85}b\u{9F}.txt"), "ab.txt")
        XCTAssertLessThanOrEqual(LocalSendReceiverEngine.safeFileName(String(repeating: "x", count: 500) + ".png").utf8.count, 255)
    }

    func testReceivedFilesCarryTheQuarantineAttribute() async throws {
        let rig = makeRig()
        let session = try accepted(try await prepare(rig.engine))
        XCTAssertEqual(store(rig.engine, session: session, content: Data("hello".utf8)).status, 200)
        let target = rig.shelf.appendingPathComponent("merhaba.txt")
        let size = getxattr(target.path, "com.apple.quarantine", nil, 0, 0, 0)
        XCTAssertGreaterThan(size, 0, "Gatekeeper needs com.apple.quarantine on received files")
        var buffer = [UInt8](repeating: 0, count: max(size, 1))
        let read = getxattr(target.path, "com.apple.quarantine", &buffer, buffer.count, 0, 0)
        // "flags;timestamp;agent;uuid" — macOS may leave the agent field empty; the flags are what matter.
        let value = String(decoding: buffer.prefix(max(read, 0)), as: UTF8.self)
        XCTAssertEqual(value.split(separator: ";", omittingEmptySubsequences: false).count, 4, value)
    }

    func testExistingFilesAreNeverOverwritten() throws {
        let directory = tempDirectory()
        try Data("one".utf8).write(to: directory.appendingPathComponent("a.txt"))
        XCTAssertEqual(LocalSendReceiverEngine.uniqueDestination(for: "a.txt", in: directory).lastPathComponent, "a 2.txt")
    }

    // MARK: Loopback (plain HTTP test mode)

    private func startServer(_ rig: Rig) async throws -> (LocalSendReceiverServer, Int) {
        let server = LocalSendReceiverServer(engine: rig.engine, identity: nil)
        let port = try await server.start(preferredPort: nil)
        return (server, port)
    }

    private func send(_ method: String, port: Int, path: String, query: String = "", body: Data? = nil) async throws -> (Int, Data) {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(LocalSendProtocol.apiPrefix)\(path)\(query)")!)
        request.httpMethod = method
        request.httpBody = body
        request.timeoutInterval = 10
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        return ((response as! HTTPURLResponse).statusCode, data)
    }

    func testEndToEndOverLoopback() async throws {
        let rig = makeRig()
        let (server, port) = try await startServer(rig)
        defer { server.stop() }

        let (infoStatus, infoBody) = try await send("GET", port: port, path: "/info")
        XCTAssertEqual(infoStatus, 200)
        XCTAssertEqual(try JSONDecoder().decode(LocalSendPeerInfo.self, from: infoBody).alias, "Test Mac")

        let payload = Data("merhaba dünya".utf8)
        let sha = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let (prepareStatus, prepareBody) = try await send("POST", port: port, path: "/prepare-upload",
                                                          body: try prepareBody(files: [("f1", "selam.txt", Int64(payload.count), sha)]))
        XCTAssertEqual(prepareStatus, 200)
        let session = try JSONDecoder().decode(LocalSendPrepareUploadResponse.self, from: prepareBody)

        let (badStatus, _) = try await send("POST", port: port, path: "/upload",
                                            query: "?sessionId=\(session.sessionId)&fileId=f1&token=wrong", body: payload)
        XCTAssertEqual(badStatus, 403)
        XCTAssertEqual(rig.recorder.stored, [])

        let token = try XCTUnwrap(session.files["f1"])
        let (uploadStatus, _) = try await send("POST", port: port, path: "/upload",
                                               query: "?sessionId=\(session.sessionId)&fileId=f1&token=\(token)", body: payload)
        XCTAssertEqual(uploadStatus, 200)
        XCTAssertEqual(try Data(contentsOf: rig.shelf.appendingPathComponent("selam.txt")), payload)
        XCTAssertEqual(rig.recorder.stored.map(\.lastPathComponent), ["selam.txt"])
        XCTAssertTrue(rig.recorder.events.contains(.finished(fileCount: 1)))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: rig.engine.temporaryDirectory.path)
        XCTAssertEqual(leftovers, [], "no temporary parts may remain")
    }

    func testLargeBodyIsStreamedToDisk() async throws {
        let rig = makeRig()
        let (server, port) = try await startServer(rig)
        defer { server.stop() }
        let payload = Data((0..<(3 * 1024 * 1024)).map { UInt8($0 & 0xFF) })
        let (_, prepareBody) = try await send("POST", port: port, path: "/prepare-upload",
                                              body: try prepareBody(files: [("f1", "big.bin", Int64(payload.count), nil)]))
        let session = try JSONDecoder().decode(LocalSendPrepareUploadResponse.self, from: prepareBody)
        let (status, _) = try await send("POST", port: port, path: "/upload",
                                         query: "?sessionId=\(session.sessionId)&fileId=f1&token=\(session.files["f1"]!)", body: payload)
        XCTAssertEqual(status, 200)
        XCTAssertEqual(try Data(contentsOf: rig.shelf.appendingPathComponent("big.bin")), payload)
    }

    func testLoopbackPINAndTimeout() async throws {
        let rig = makeRig(pin: "42", approve: nil, approvalTimeout: 0.3)
        let (server, port) = try await startServer(rig)
        defer { server.stop() }
        let body = try prepareBody()
        let (noPIN, _) = try await send("POST", port: port, path: "/prepare-upload", body: body)
        XCTAssertEqual(noPIN, 401)
        let (timedOut, _) = try await send("POST", port: port, path: "/prepare-upload", query: "?pin=42", body: body)
        XCTAssertEqual(timedOut, 403)
    }

    func testUnknownRouteIsNotFound() async throws {
        let rig = makeRig()
        let (server, port) = try await startServer(rig)
        defer { server.stop() }
        let (status, _) = try await send("GET", port: port, path: "/nothing")
        XCTAssertEqual(status, 404)
    }

    // MARK: Settings

    func testReceiveSettingsDefaultOffAndRememberSenders() {
        let defaults = InMemoryTestDefaults(suiteName: "LocalSendReceiverTests.\(UUID().uuidString)")!
        let settings = LocalSendReceiveSettings(store: FeatureDefaults(featureID: LocalNetworkSendFeature.featureID, defaults: defaults))
        XCTAssertFalse(settings.isEnabled)
        XCTAssertFalse(settings.autoAcceptKnown)
        XCTAssertNil(settings.pin)
        settings.remember("ABCDEF")
        XCTAssertFalse(settings.isTrusted("abcdef"), "auto-accept stays off until the user switches it on")
        settings.autoAcceptKnown = true
        XCTAssertFalse(settings.isTrusted("abcdef"), "a spoofable fingerprint never auto-accepts without a PIN")
        settings.pin = "  99 "
        XCTAssertEqual(settings.pin, "99")
        XCTAssertTrue(settings.isTrusted("abcdef"))
        XCTAssertFalse(settings.isTrusted("other"))
        settings.forgetAll()
        XCTAssertFalse(settings.isTrusted("abcdef"))
    }
}
