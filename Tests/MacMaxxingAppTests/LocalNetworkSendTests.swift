import AppKit
import CryptoKit
import MacMaxxingCore
import Network
import SwiftUI
import XCTest
@testable import MacMaxxingApp

// MARK: - Fake receiver (loopback, plain HTTP, ephemeral port)

private final class FakeLocalSendReceiver: @unchecked Sendable {
    private let queue = DispatchQueue(label: "fake-localsend-receiver")
    private let lock = NSLock()
    private var listener: NWListener?
    private var buffers: [ObjectIdentifier: Data] = [:]
    private var connections: [ObjectIdentifier: NWConnection] = [:]

    var requiredPIN: String?
    var prepareStatus = 200
    private(set) var requestLog: [String] = []
    private(set) var prepareBodies: [Data] = []
    private(set) var uploads: [String: Data] = [:]
    private(set) var cancelledSessions: [String] = []
    let sessionID = "session-1"

    func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        return try await withCheckedThrowingContinuation { continuation in
            let once = NSLock()
            let resumed = FlagBox()
            listener.stateUpdateHandler = { state in
                once.lock(); defer { once.unlock() }
                guard !resumed.value else { return }
                switch state {
                case .ready:
                    resumed.value = true
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    resumed.value = true
                    continuation.resume(throwing: error)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        lock.withLock { connections.values.forEach { $0.cancel() }; connections = [:] }
    }

    private func accept(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        lock.withLock { connections[key] = connection; buffers[key] = Data() }
        connection.start(queue: queue)
        receive(on: connection, key: key)
    }

    private func receive(on connection: NWConnection, key: ObjectIdentifier) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { self.lock.withLock { self.buffers[key, default: Data()].append(data) } }
            if self.process(connection, key: key) { return }
            if error == nil, !isComplete { self.receive(on: connection, key: key) }
        }
    }

    /// Returns true once a full request was answered.
    private func process(_ connection: NWConnection, key: ObjectIdentifier) -> Bool {
        let buffer = lock.withLock { buffers[key] ?? Data() }
        guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else { return false }
        let head = String(decoding: buffer[..<range.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let length = lines.compactMap { line -> Int? in
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { return nil }
            return Int(parts[1].trimmingCharacters(in: .whitespaces))
        }.first ?? 0
        let body = buffer[range.upperBound...]
        guard body.count >= length else { return false }
        let target = lines[0].split(separator: " ").dropFirst().first.map(String.init) ?? ""
        respond(connection, target: target, body: Data(body.prefix(length)))
        return true
    }

    private func respond(_ connection: NWConnection, target: String, body: Data) {
        let components = URLComponents(string: "http://x" + target)
        let query = Dictionary(uniqueKeysWithValues: (components?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let path = components?.path ?? ""
        var status = 200
        var payload = Data()
        lock.withLock { requestLog.append(path) }
        switch path {
        case "/api/localsend/v2/prepare-upload":
            lock.withLock { prepareBodies.append(body) }
            if let required = requiredPIN, query["pin"] != required {
                status = 401
            } else if prepareStatus != 200 {
                status = prepareStatus
            } else if let request = try? JSONDecoder().decode(LocalSendPrepareUploadRequest.self, from: body) {
                let tokens = Dictionary(uniqueKeysWithValues: request.files.keys.map { ($0, "token-\($0)") })
                payload = (try? JSONEncoder().encode(LocalSendPrepareUploadResponse(sessionId: sessionID, files: tokens))) ?? Data()
            } else {
                status = 400
            }
        case "/api/localsend/v2/upload":
            if query["sessionId"] == sessionID, let fileID = query["fileId"], query["token"] == "token-\(fileID)" {
                lock.withLock { uploads[fileID] = body }
            } else {
                status = 403
            }
        case "/api/localsend/v2/cancel":
            lock.withLock { cancelledSessions.append(query["sessionId"] ?? "") }
        default:
            status = 404
        }
        let head = "HTTP/1.1 \(status) X\r\nContent-Length: \(payload.count)\r\nConnection: close\r\nContent-Type: application/json\r\n\r\n"
        connection.send(content: Data(head.utf8) + payload, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }
}

private final class FlagBox: @unchecked Sendable { var value = false }

private final class UpdateRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [LocalSendUpdate] = []
    func add(_ update: LocalSendUpdate) { lock.withLock { storage.append(update) } }
    var all: [LocalSendUpdate] { lock.withLock { storage } }
}

private final class FakeDiscovery: LocalSendDiscovering {
    var started = false
    func start(onUpdate: @escaping @Sendable (LocalSendDiscoverySnapshot) -> Void) { started = true }
    func stop() { started = false }
}

// MARK: - Tests

final class LocalNetworkSendTests: LocalizedTestCase {
    private let own = "own-fingerprint"

    private func peer(_ alias: String, fingerprint: String, version: String = "2.0") -> LocalSendPeerInfo {
        LocalSendPeerInfo(alias: alias, version: version, deviceModel: "Pixel", deviceType: .mobile, fingerprint: fingerprint)
    }

    // MARK: JSON

    func testAnnouncementDecodesFullPacket() throws {
        let json = #"{"alias":"Nice Orange","version":"2.0","deviceModel":"Samsung","deviceType":"mobile","fingerprint":"abc","port":53317,"protocol":"https","download":true,"announce":true}"#
        let info = try XCTUnwrap(LocalSendAnnouncementCodec.decode(Data(json.utf8)))
        XCTAssertEqual(info.alias, "Nice Orange")
        XCTAssertEqual(info.deviceType, .mobile)
        XCTAssertEqual(info.scheme, .https)
        XCTAssertTrue(info.download)
        XCTAssertEqual(info.announce, true)
    }

    func testAnnouncementIgnoresUnknownFieldsAndFillsMissingOptionals() throws {
        let json = #"{"alias":"Old","fingerprint":"f1","futureField":{"a":1},"deviceType":"toaster"}"#
        let info = try XCTUnwrap(LocalSendAnnouncementCodec.decode(Data(json.utf8)))
        XCTAssertNil(info.deviceType)
        XCTAssertNil(info.deviceModel)
        XCTAssertEqual(info.port, 53317)
        XCTAssertEqual(info.scheme, .https)
        XCTAssertFalse(info.download)
        XCTAssertNil(info.announce)
        XCTAssertEqual(info.version, "2.0")
    }

    func testAnnouncementWithoutAliasOrFingerprintIsRejected() {
        XCTAssertNil(LocalSendAnnouncementCodec.decode(Data(#"{"fingerprint":"x"}"#.utf8)))
        XCTAssertNil(LocalSendAnnouncementCodec.decode(Data(#"{"alias":"x"}"#.utf8)))
        XCTAssertNil(LocalSendAnnouncementCodec.decode(Data("not json".utf8)))
    }

    func testEncodedInfoUsesWireNames() throws {
        let data = try XCTUnwrap(LocalSendAnnouncementCodec.encode(peer("Mac", fingerprint: "f").withAnnounce(true)))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["protocol"] as? String, "https")
        XCTAssertEqual(object["announce"] as? Bool, true)
        XCTAssertEqual(object["deviceType"] as? String, "mobile")
        XCTAssertNil(object["scheme"])
    }

    // MARK: Registry

    func testRegistryDeduplicatesByFingerprintAndSorts() {
        var registry = LocalSendDeviceRegistry(ownFingerprint: own)
        let t0 = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(registry.receive(peer("Zed", fingerprint: "a"), host: "10.0.0.2", at: t0))
        XCTAssertTrue(registry.receive(peer("Alpha", fingerprint: "b"), host: "10.0.0.3", at: t0))
        // Same device again, from a new address: still one row.
        XCTAssertTrue(registry.receive(peer("Zed", fingerprint: "a"), host: "10.0.0.9", at: t0))
        XCTAssertEqual(registry.devices.map(\.info.alias), ["Alpha", "Zed"])
        XCTAssertEqual(registry.devices.last?.host, "10.0.0.9")
        // A repeat without any visible change is not a change.
        XCTAssertFalse(registry.receive(peer("Zed", fingerprint: "a"), host: "10.0.0.9", at: t0.addingTimeInterval(3)))
    }

    func testRegistryDropsStaleDevicesWithInjectedClock() {
        var registry = LocalSendDeviceRegistry(ownFingerprint: own)
        let t0 = Date(timeIntervalSince1970: 1000)
        registry.receive(peer("Old", fingerprint: "a"), host: "10.0.0.2", at: t0)
        registry.receive(peer("Fresh", fingerprint: "b"), host: "10.0.0.3", at: t0.addingTimeInterval(15))
        XCTAssertFalse(registry.prune(at: t0.addingTimeInterval(LocalSendDeviceRegistry.staleAfter)))
        XCTAssertTrue(registry.prune(at: t0.addingTimeInterval(LocalSendDeviceRegistry.staleAfter + 1)))
        XCTAssertEqual(registry.devices.map(\.info.alias), ["Fresh"])
        // Being heard again keeps a device alive.
        registry.receive(peer("Fresh", fingerprint: "b"), host: "10.0.0.3", at: t0.addingTimeInterval(30))
        XCTAssertFalse(registry.prune(at: t0.addingTimeInterval(45)))
    }

    func testRegistryIgnoresOwnEchoAndUnsupportedVersions() {
        var registry = LocalSendDeviceRegistry(ownFingerprint: own)
        let now = Date()
        XCTAssertFalse(registry.receive(peer("Me", fingerprint: own), host: "10.0.0.1", at: now))
        XCTAssertFalse(registry.receive(peer("Ancient", fingerprint: "x", version: "1.0"), host: "10.0.0.4", at: now))
        XCTAssertFalse(registry.receive(peer("  ", fingerprint: "y"), host: "10.0.0.5", at: now))
        XCTAssertTrue(registry.devices.isEmpty)
    }

    func testDiscoveryErrorMapping() {
        XCTAssertEqual(LocalSendDiscoveryState.state(for: .dns(-65570)), .permissionDenied)
        XCTAssertEqual(LocalSendDiscoveryState.state(for: .posix(.EPERM)), .permissionDenied)
        if case .failed = LocalSendDiscoveryState.state(for: .posix(.ENETDOWN)) {} else { XCTFail("expected failed") }
    }

    func testIPv4HostExtraction() throws {
        let address = try XCTUnwrap(IPv4Address("192.168.1.20"))
        XCTAssertEqual(LocalSendDiscovery.ipv4Host(of: .hostPort(host: .ipv4(address), port: 53317)), "192.168.1.20")
        XCTAssertNil(LocalSendDiscovery.ipv4Host(of: .hostPort(host: .name("x.local", nil), port: 1)))
        XCTAssertNil(LocalSendDiscovery.ipv4Host(of: nil))
    }

    // MARK: Requests and URLs

    func testPrepareRequestBuildingAndChecksumLimit() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lns-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let small = directory.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: small)
        let big = directory.appendingPathComponent("big.zzqx")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        try handle.truncate(atOffset: UInt64(LocalSendProtocol.checksumSizeLimit) + 1)
        try handle.close()

        let smallFile = try LocalSendRequestBuilder.outgoingFile(id: "1", url: small)
        let bigFile = try LocalSendRequestBuilder.outgoingFile(id: "2", url: big)
        XCTAssertEqual(smallFile.sha256, SHA256.hash(data: Data("hello".utf8)).map { String(format: "%02x", $0) }.joined())
        XCTAssertEqual(smallFile.mimeType, "text/plain")
        XCTAssertNil(bigFile.sha256)
        XCTAssertEqual(bigFile.mimeType, "application/octet-stream")

        let request = LocalSendRequestBuilder.prepareRequest(info: peer("Mac", fingerprint: own).withAnnounce(true), files: [smallFile, bigFile])
        XCTAssertNil(request.info.announce)
        XCTAssertEqual(Set(request.files.keys), ["1", "2"])
        XCTAssertEqual(request.files["1"]?.fileName, "note.txt")
        XCTAssertEqual(request.files["1"]?.size, 5)
        XCTAssertNotNil(request.files["1"]?.metadata?.modified)
        let data = try JSONEncoder().encode(request)
        XCTAssertEqual(try JSONDecoder().decode(LocalSendPrepareUploadRequest.self, from: data), request)
    }

    func testUnreadableFileIsReported() {
        XCTAssertThrowsError(try LocalSendRequestBuilder.outgoingFile(id: "1", url: URL(fileURLWithPath: "/nonexistent/file.txt"))) {
            XCTAssertEqual($0 as? LocalSendTransferError, .fileUnreadable("file.txt"))
        }
    }

    func testEndpointURLConstruction() throws {
        let endpoint = LocalSendEndpoint(scheme: .https, host: "192.168.1.5", port: 53317)
        XCTAssertEqual(endpoint.register?.absoluteString, "https://192.168.1.5:53317/api/localsend/v2/register")
        XCTAssertEqual(endpoint.prepareUpload(pin: nil)?.absoluteString, "https://192.168.1.5:53317/api/localsend/v2/prepare-upload")
        XCTAssertEqual(endpoint.prepareUpload(pin: "12 34")?.absoluteString, "https://192.168.1.5:53317/api/localsend/v2/prepare-upload?pin=12%2034")
        let upload = try XCTUnwrap(endpoint.upload(sessionID: "s&1", fileID: "f/1", token: "a+b=c"))
        XCTAssertEqual(upload.absoluteString,
                       "https://192.168.1.5:53317/api/localsend/v2/upload?sessionId=s%261&fileId=f%2F1&token=a%2Bb%3Dc")
        XCTAssertEqual(endpoint.cancel(sessionID: "x")?.absoluteString, "https://192.168.1.5:53317/api/localsend/v2/cancel?sessionId=x")
        let v6 = LocalSendEndpoint(scheme: .http, host: "fe80::1", port: 1234)
        XCTAssertNotNil(v6.cancel(sessionID: "x"))
    }

    // MARK: Certificates

    func testFingerprintMustMatchTheAnnouncedCertificate() {
        let certificate = Data("certificate-der-bytes".utf8)
        let other = Data("another-certificate".utf8)
        let fingerprint = LocalSendCertificatePolicy.fingerprint(ofCertificateData: certificate)
        XCTAssertEqual(fingerprint.count, 64)
        XCTAssertTrue(LocalSendCertificatePolicy.accepts(certificateData: certificate, expectedFingerprint: fingerprint))
        XCTAssertTrue(LocalSendCertificatePolicy.accepts(certificateData: certificate, expectedFingerprint: fingerprint.uppercased()))
        let separated = stride(from: 0, to: 64, by: 2).map { index -> String in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: index)
            return String(fingerprint[start..<fingerprint.index(start, offsetBy: 2)])
        }.joined(separator: ":")
        XCTAssertTrue(LocalSendCertificatePolicy.accepts(certificateData: certificate, expectedFingerprint: separated))
        XCTAssertFalse(LocalSendCertificatePolicy.accepts(certificateData: other, expectedFingerprint: fingerprint))
        XCTAssertFalse(LocalSendCertificatePolicy.accepts(certificateData: certificate, expectedFingerprint: "random-http-fingerprint"))
        XCTAssertFalse(LocalSendCertificatePolicy.accepts(certificateData: certificate, expectedFingerprint: ""))
    }

    // MARK: PIN flow and errors

    func testPINFlowAsksOnceAndRetriesOnce() {
        var flow = LocalSendPINFlow()
        XCTAssertNil(flow.pin)
        XCTAssertEqual(flow.unauthorized(), .askForPIN)
        XCTAssertFalse(flow.submit(pin: "   "))
        XCTAssertTrue(flow.submit(pin: " 1234 "))
        XCTAssertEqual(flow.pin, "1234")
        XCTAssertEqual(flow.unauthorized(), .fail(.pinInvalid))
        XCTAssertEqual(flow.state, .failed)
    }

    func testPINFlowCancelAndMisuse() {
        var flow = LocalSendPINFlow()
        XCTAssertFalse(flow.submit(pin: "1"), "no PIN was asked for")
        _ = flow.unauthorized()
        flow.cancelPrompt()
        XCTAssertEqual(flow.state, .failed)
        XCTAssertEqual(flow.unauthorized(), .fail(.pinRequired))
    }

    func testErrorMappingPerStatusCode() {
        XCTAssertNil(LocalSendTransferError.fromPrepare(status: 200))
        XCTAssertNil(LocalSendTransferError.fromPrepare(status: 204))
        XCTAssertEqual(LocalSendTransferError.fromPrepare(status: 400), .invalidRequest)
        XCTAssertEqual(LocalSendTransferError.fromPrepare(status: 401), .pinRequired)
        XCTAssertEqual(LocalSendTransferError.fromPrepare(status: 403), .rejected)
        XCTAssertEqual(LocalSendTransferError.fromPrepare(status: 409), .busy)
        XCTAssertEqual(LocalSendTransferError.fromPrepare(status: 429), .tooManyRequests)
        XCTAssertEqual(LocalSendTransferError.fromPrepare(status: 500), .receiverFailed)
        XCTAssertEqual(LocalSendTransferError.fromPrepare(status: 418), .unexpectedStatus(418))
        XCTAssertNil(LocalSendTransferError.fromUpload(status: 200))
        XCTAssertEqual(LocalSendTransferError.fromUpload(status: 403), .invalidToken)
        XCTAssertEqual(LocalSendTransferError.fromUpload(status: 409), .busy)
        XCTAssertEqual(LocalSendTransferError.fromUpload(status: 422), .checksumMismatch)
        XCTAssertEqual(LocalSendTransferError.from(urlError: URLError(.timedOut), certificateRejected: false), .timeout)
        XCTAssertEqual(LocalSendTransferError.from(urlError: URLError(.networkConnectionLost), certificateRejected: false), .networkLost)
        XCTAssertEqual(LocalSendTransferError.from(urlError: URLError(.cannotConnectToHost), certificateRejected: false), .unreachable)
        XCTAssertEqual(LocalSendTransferError.from(urlError: URLError(.cancelled), certificateRejected: true), .certificateMismatch)
        let all: [LocalSendTransferError] = [.invalidRequest, .pinRequired, .pinInvalid, .rejected, .busy, .timeout, .networkLost, .cancelled]
        XCTAssertTrue(all.allSatisfy { !$0.message.isEmpty })
    }

    // MARK: Progress

    func testProgressAggregation() {
        var files = [
            LocalSendFileProgress(id: "a", name: "a", size: 100),
            LocalSendFileProgress(id: "b", name: "b", size: 300),
            LocalSendFileProgress(id: "c", name: "c", size: 600)
        ]
        XCTAssertEqual(LocalSendProgressMath.fraction(files), 0)
        LocalSendProgressMath.apply(.skipped(["c"]), to: &files)
        XCTAssertEqual(LocalSendProgressMath.totalBytes(files), 400)
        LocalSendProgressMath.apply(.started("a"), to: &files)
        LocalSendProgressMath.apply(.progress("a", 50), to: &files)
        XCTAssertEqual(LocalSendProgressMath.fraction(files), 50.0 / 400.0, accuracy: 0.0001)
        LocalSendProgressMath.apply(.progress("a", 9999), to: &files)
        XCTAssertEqual(files[0].sent, 100, "clamped to the size")
        LocalSendProgressMath.apply(.finished("a"), to: &files)
        LocalSendProgressMath.apply(.started("b"), to: &files)
        LocalSendProgressMath.apply(.progress("b", 150), to: &files)
        XCTAssertEqual(LocalSendProgressMath.sentBytes(files), 250)
        XCTAssertEqual(LocalSendProgressMath.fraction(files), 250.0 / 400.0, accuracy: 0.0001)
        LocalSendProgressMath.apply(.finished("b"), to: &files)
        XCTAssertEqual(LocalSendProgressMath.fraction(files), 1, accuracy: 0.0001)
    }

    func testProgressOfOnlyEmptyFilesCountsFiles() {
        var files = [LocalSendFileProgress(id: "a", name: "a", size: 0), LocalSendFileProgress(id: "b", name: "b", size: 0)]
        LocalSendProgressMath.apply(.finished("a"), to: &files)
        XCTAssertEqual(LocalSendProgressMath.fraction(files), 0.5, accuracy: 0.0001)
    }

    // MARK: End to end

    private func makeFile(_ directory: URL, name: String, bytes: Int) throws -> LocalSendOutgoingFile {
        let url = directory.appendingPathComponent(name)
        try Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 7) }).write(to: url)
        return try LocalSendRequestBuilder.outgoingFile(id: UUID().uuidString, url: url)
    }

    private func withReceiver<T>(_ body: (FakeLocalSendReceiver, LocalSendClient, URL) async throws -> T) async throws -> T {
        let receiver = FakeLocalSendReceiver()
        let port = try await receiver.start()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lns-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let client = LocalSendClient(endpoint: LocalSendEndpoint(scheme: .http, host: "127.0.0.1", port: Int(port)),
                                     expectedFingerprint: "unused")
        defer { client.invalidate(); receiver.stop(); try? FileManager.default.removeItem(at: directory) }
        return try await body(receiver, client, directory)
    }

    func testEndToEndTransferToLoopbackReceiver() async throws {
        try await withReceiver { receiver, client, directory in
            let a = try makeFile(directory, name: "a.bin", bytes: 300_000)
            let b = try makeFile(directory, name: "b.txt", bytes: 12)
            let engine = LocalSendTransferEngine(client: client, senderInfo: peer("Mac", fingerprint: own), requestPIN: { nil })
            let recorder = UpdateRecorder()
            try await engine.run(files: [a, b]) { recorder.add($0) }

            XCTAssertEqual(receiver.uploads[a.id], try Data(contentsOf: a.url))
            XCTAssertEqual(receiver.uploads[b.id], try Data(contentsOf: b.url))
            XCTAssertEqual(receiver.requestLog, ["/api/localsend/v2/prepare-upload", "/api/localsend/v2/upload", "/api/localsend/v2/upload"])

            let prepare = try JSONDecoder().decode(LocalSendPrepareUploadRequest.self, from: try XCTUnwrap(receiver.prepareBodies.first))
            XCTAssertEqual(prepare.files[a.id]?.sha256, a.sha256)
            XCTAssertEqual(prepare.files[b.id]?.fileType, "text/plain")

            var files = [a, b].map { LocalSendFileProgress(id: $0.id, name: $0.name, size: $0.size) }
            for update in recorder.all { LocalSendProgressMath.apply(update, to: &files) }
            XCTAssertTrue(files.allSatisfy { $0.status == .done })
            XCTAssertEqual(LocalSendProgressMath.fraction(files), 1, accuracy: 0.0001)
            let order = recorder.all.compactMap { update -> String? in if case .started(let id) = update { return id } else { return nil } }
            XCTAssertEqual(order, [a.id, b.id], "uploads run sequentially in order")
        }
    }

    func testPINIsRequestedOnceAndRetried() async throws {
        try await withReceiver { receiver, client, directory in
            receiver.requiredPIN = "4321"
            let file = try makeFile(directory, name: "x.txt", bytes: 5)
            let asked = UpdateRecorder()
            let engine = LocalSendTransferEngine(client: client, senderInfo: peer("Mac", fingerprint: own),
                                                 requestPIN: { asked.add(.started("asked")); return "4321" })
            try await engine.run(files: [file]) { _ in }
            XCTAssertEqual(asked.all.count, 1)
            XCTAssertEqual(receiver.uploads[file.id]?.count, 5)
            XCTAssertEqual(receiver.requestLog.filter { $0.hasSuffix("prepare-upload") }.count, 2)
        }
    }

    func testWrongPINFailsAfterOneRetry() async throws {
        try await withReceiver { receiver, client, directory in
            receiver.requiredPIN = "4321"
            let file = try makeFile(directory, name: "x.txt", bytes: 5)
            let engine = LocalSendTransferEngine(client: client, senderInfo: peer("Mac", fingerprint: own), requestPIN: { "0000" })
            do {
                try await engine.run(files: [file]) { _ in }
                XCTFail("expected failure")
            } catch {
                XCTAssertEqual(error as? LocalSendTransferError, .pinInvalid)
            }
            XCTAssertEqual(receiver.requestLog.count, 2)
            XCTAssertTrue(receiver.uploads.isEmpty)
        }
    }

    func testDeclinedPINAndRejectedTransfer() async throws {
        try await withReceiver { receiver, client, directory in
            let file = try makeFile(directory, name: "x.txt", bytes: 5)
            receiver.requiredPIN = "1"
            var engine = LocalSendTransferEngine(client: client, senderInfo: peer("Mac", fingerprint: own), requestPIN: { nil })
            do { try await engine.run(files: [file]) { _ in }; XCTFail() } catch {
                XCTAssertEqual(error as? LocalSendTransferError, .pinRequired)
            }
            receiver.requiredPIN = nil
            receiver.prepareStatus = 403
            engine = LocalSendTransferEngine(client: client, senderInfo: peer("Mac", fingerprint: own), requestPIN: { nil })
            do { try await engine.run(files: [file]) { _ in }; XCTFail() } catch {
                XCTAssertEqual(error as? LocalSendTransferError, .rejected)
            }
            receiver.prepareStatus = 409
            do { try await engine.run(files: [file]) { _ in }; XCTFail() } catch {
                XCTAssertEqual(error as? LocalSendTransferError, .busy)
            }
        }
    }

    func testUnreachableReceiverIsReported() async throws {
        let client = LocalSendClient(endpoint: LocalSendEndpoint(scheme: .http, host: "127.0.0.1", port: 1), expectedFingerprint: "x")
        defer { client.invalidate() }
        let engine = LocalSendTransferEngine(client: client, senderInfo: peer("Mac", fingerprint: own), requestPIN: { nil })
        let file = LocalSendOutgoingFile(id: "1", url: URL(fileURLWithPath: "/tmp/none"), name: "none", size: 1,
                                         mimeType: "text/plain", sha256: nil, modified: nil)
        do { try await engine.run(files: [file]) { _ in }; XCTFail() } catch {
            XCTAssertEqual(error as? LocalSendTransferError, .unreachable)
        }
    }

    // MARK: Feature

    @MainActor
    func testFeatureMetadataAndRegistration() throws {
        let feature = LocalNetworkSendFeature()
        XCTAssertEqual(feature.id, "local-network-send")
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.category, .files)
        XCTAssertEqual(feature.title, "Yerel ağda gönder")
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "local-network-send" })
        XCTAssertEqual(feature.paletteCommands().first?.title, "Raftakileri yerel ağda gönder…")
        XCTAssertNotNil(feature.settingsContent())
    }

    @MainActor
    func testAliasDefaultsToComputerNameAndHonorsOverride() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "LocalNetworkSendTests.\(UUID().uuidString)"))
        let store = FeatureDefaults(featureID: "local-network-send", defaults: defaults)
        XCTAssertEqual(LocalNetworkSendFeature.alias(in: store), LocalNetworkSendFeature.defaultAlias())
        store.set("  Ali’s Mac ", for: LocalNetworkSendFeature.aliasKey)
        XCTAssertEqual(LocalNetworkSendFeature.alias(in: store), "Ali’s Mac")
        store.set("   ", for: LocalNetworkSendFeature.aliasKey)
        XCTAssertEqual(LocalNetworkSendFeature.alias(in: store), LocalNetworkSendFeature.defaultAlias())
    }

    @MainActor
    func testMenuEntryIsHiddenUntilActivated() {
        XCTAssertFalse(LocalNetworkSendCoordinator.shared.isAvailable)
    }

    // MARK: Rendering

    private let margin: CGFloat = 24
    private let contentSize = NSSize(width: 440, height: 520)

    @MainActor
    private func makeModel(devices: [LocalSendDevice], state: LocalSendDiscoveryState = .searching) -> LocalSendFlowModel {
        let model = LocalSendFlowModel(
            sources: [URL(fileURLWithPath: "/tmp/a-very-long-file-name-that-keeps-going-and-going-and-going-and-going.pdf")],
            ownInfo: peer("Mac", fingerprint: own), discovery: FakeDiscovery(), requestPIN: { nil })
        model.setDevicesForPreview(devices, state: state)
        return model
    }

    private func devices(_ count: Int, alias: String = "Device") -> [LocalSendDevice] {
        (0..<count).map { index in
            LocalSendDevice(info: LocalSendPeerInfo(alias: "\(alias) \(index)", deviceModel: index % 2 == 0 ? "Pixel 9 Pro" : nil,
                                                     deviceType: [.mobile, .desktop, .web, .headless, .server][index % 5],
                                                     fingerprint: "fp-\(index)"),
                            host: "10.0.0.\(index + 2)", lastSeen: Date())
        }
    }

    @MainActor
    private func paintedMarginPixels(_ view: some View, name: String) throws -> Int {
        let size = NSSize(width: contentSize.width + margin * 2, height: contentSize.height + margin * 2)
        let wrapped = view.frame(width: contentSize.width, height: contentSize.height).padding(margin)
            .environment(\.colorScheme, .dark)
        let bitmap = try renderTestBitmap(AnyView(wrapped), size: size, scale: 2)
        if let dir = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("local-send-\(name).png"))
        }
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let inner = CGRect(x: margin * scale, y: margin * scale, width: contentSize.width * scale, height: contentSize.height * scale)
        var painted = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where !inner.contains(CGPoint(x: x, y: y)) {
                if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.01 { painted += 1 }
            }
        }
        return painted
    }

    @MainActor
    func testPickerStaysInsideItsBounds() throws {
        let cases: [(String, LocalSendFlowModel)] = [
            ("none", makeModel(devices: [])),
            ("one", makeModel(devices: devices(1))),
            ("eight", makeModel(devices: devices(8))),
            ("long", makeModel(devices: devices(3, alias: String(repeating: "Çok uzun cihaz adı ", count: 12)))),
            ("denied", makeModel(devices: [], state: .permissionDenied)),
            ("failed", makeModel(devices: [], state: .failed(String(repeating: "Ağ hatası ", count: 30))))
        ]
        for (name, model) in cases {
            if name == "one" || name == "eight" { model.selectedID = model.devices.first?.id }
            XCTAssertEqual(try paintedMarginPixels(LocalSendPickerView(model: model), name: "picker-\(name)"), 0, name)
        }
    }

    @MainActor
    func testProgressViewStaysInsideItsBounds() throws {
        func rows(_ count: Int, name: String) -> [LocalSendFileProgress] {
            (0..<count).map { index in
                var row = LocalSendFileProgress(id: "\(index)", name: "\(name) \(index).bin", size: 10_000_000)
                switch index % 5 {
                case 0: row.status = .done; row.sent = row.size
                case 1: row.status = .sending; row.sent = 4_000_000
                case 2: row.status = .skipped
                case 3: row.status = .failed(.busy)
                default: break
                }
                return row
            }
        }
        let long = String(repeating: "uzun-dosya-adi-", count: 14)
        let phases: [(String, LocalSendFlowPhase, [LocalSendFileProgress])] = [
            ("preparing", .preparing, rows(1, name: "a")),
            ("sending", .sending, rows(3, name: "a")),
            ("many", .sending, rows(14, name: long)),
            ("done", .finished, rows(2, name: "a")),
            ("failed", .failed(.rejected), rows(2, name: "a")),
            ("failed-long", .failed(.unexpectedStatus(599)), rows(1, name: long)),
            ("cancelled", .cancelled, rows(2, name: "a"))
        ]
        for (name, phase, files) in phases {
            let model = makeModel(devices: [])
            model.setProgressForPreview(phase: phase, files: files, target: String(repeating: "Telefon ", count: 12))
            XCTAssertEqual(try paintedMarginPixels(LocalSendProgressView(model: model), name: "progress-\(name)"), 0, name)
        }
    }
}
