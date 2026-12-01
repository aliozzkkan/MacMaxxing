import MacMaxxingCore
import CryptoKit
import Foundation

// Written from the published LocalSend protocol document
// (https://github.com/localsend/protocol, README titled "v2.2"; the JSON `version` field on the wire is "2.0").
// This client only SENDS files: it discovers receivers, calls `prepare-upload`, `upload` and `cancel`.
// It never runs the upload server and never accepts files.

enum LocalSendProtocol {
    /// Revision of the published document this code follows.
    static let documentRevision = "2.2"
    /// Value of the `version` field in every device-info JSON we send.
    static let wireVersion = "2.0"
    static let defaultPort = 53317
    static let multicastAddress = "224.0.0.167"
    static let apiPrefix = "/api/localsend/v2"
    /// Above this size no SHA-256 is computed (it would delay the start of the transfer).
    static let checksumSizeLimit: Int64 = 16 * 1024 * 1024
}

enum LocalSendScheme: String, Codable, Equatable, Sendable {
    case http, https
}

enum LocalSendDeviceType: String, Codable, Equatable, Sendable {
    case mobile, desktop, web, headless, server

    var symbol: String {
        switch self {
        case .mobile: return "iphone"
        case .desktop: return "desktopcomputer"
        case .web: return "globe"
        case .headless: return "terminal"
        case .server: return "server.rack"
        }
    }

    var title: String {
        switch self {
        case .mobile: return L10n.tr("Telefon veya tablet")
        case .desktop: return L10n.tr("Bilgisayar")
        case .web: return L10n.tr("Tarayıcı")
        case .headless: return L10n.tr("Terminal")
        case .server: return L10n.tr("Sunucu")
        }
    }
}

/// The device-info JSON used by announcements, `register` answers and the `info` part of `prepare-upload`.
/// Decoding is lenient: unknown fields are ignored and every field except `alias` and `fingerprint` is optional.
struct LocalSendPeerInfo: Codable, Equatable, Sendable {
    var alias: String
    var version: String
    var deviceModel: String?
    /// `nil` when absent or unknown; the UI then shows a desktop icon, like the reference implementation.
    var deviceType: LocalSendDeviceType?
    var fingerprint: String
    var port: Int
    var scheme: LocalSendScheme
    var download: Bool
    /// Only present in multicast announcements.
    var announce: Bool?

    init(alias: String, version: String = LocalSendProtocol.wireVersion, deviceModel: String? = nil,
         deviceType: LocalSendDeviceType? = nil, fingerprint: String, port: Int = LocalSendProtocol.defaultPort,
         scheme: LocalSendScheme = .https, download: Bool = false, announce: Bool? = nil) {
        self.alias = alias
        self.version = version
        self.deviceModel = deviceModel
        self.deviceType = deviceType
        self.fingerprint = fingerprint
        self.port = port
        self.scheme = scheme
        self.download = download
        self.announce = announce
    }

    private enum CodingKeys: String, CodingKey {
        case alias, version, deviceModel, deviceType, fingerprint, port, download, announce
        case scheme = "protocol"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        fingerprint = try c.decode(String.self, forKey: .fingerprint)
        version = (try? c.decodeIfPresent(String.self, forKey: .version)) ?? LocalSendProtocol.wireVersion
        deviceModel = (try? c.decodeIfPresent(String.self, forKey: .deviceModel)) ?? nil
        if let raw = (try? c.decodeIfPresent(String.self, forKey: .deviceType)) ?? nil {
            deviceType = LocalSendDeviceType(rawValue: raw)
        } else {
            deviceType = nil
        }
        port = (try? c.decodeIfPresent(Int.self, forKey: .port)) ?? LocalSendProtocol.defaultPort
        let rawScheme = (try? c.decodeIfPresent(String.self, forKey: .scheme)) ?? nil
        scheme = rawScheme.flatMap(LocalSendScheme.init(rawValue:)) ?? .https
        download = (try? c.decodeIfPresent(Bool.self, forKey: .download)) ?? false
        announce = (try? c.decodeIfPresent(Bool.self, forKey: .announce)) ?? nil
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(alias, forKey: .alias)
        try c.encode(version, forKey: .version)
        try c.encode(deviceModel, forKey: .deviceModel)
        try c.encode(deviceType, forKey: .deviceType)
        try c.encode(fingerprint, forKey: .fingerprint)
        try c.encode(port, forKey: .port)
        try c.encode(scheme, forKey: .scheme)
        try c.encode(download, forKey: .download)
        try c.encodeIfPresent(announce, forKey: .announce)
    }

    /// Only protocol v2 (`/api/localsend/v2`) is implemented.
    var isSupported: Bool {
        Int(version.split(separator: ".").first ?? "") ?? 0 >= 2
    }

    func withAnnounce(_ value: Bool?) -> LocalSendPeerInfo {
        var copy = self
        copy.announce = value
        return copy
    }
}

// MARK: - Endpoints

struct LocalSendEndpoint: Equatable, Sendable {
    let scheme: LocalSendScheme
    let host: String
    let port: Int

    init(scheme: LocalSendScheme, host: String, port: Int) {
        self.scheme = scheme
        self.host = host
        self.port = port
    }

    private static let queryAllowed: CharacterSet = {
        CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    }()

    static func encodeQueryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? ""
    }

    func url(path: String, query: [(String, String)] = []) -> URL? {
        var components = URLComponents()
        components.scheme = scheme.rawValue
        components.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        components.port = port
        components.percentEncodedPath = LocalSendProtocol.apiPrefix + path
        if !query.isEmpty {
            components.percentEncodedQuery = query
                .map { "\(Self.encodeQueryValue($0.0))=\(Self.encodeQueryValue($0.1))" }
                .joined(separator: "&")
        }
        return components.url
    }

    var register: URL? { url(path: "/register") }

    func prepareUpload(pin: String?) -> URL? {
        url(path: "/prepare-upload", query: pin.map { [("pin", $0)] } ?? [])
    }

    func upload(sessionID: String, fileID: String, token: String) -> URL? {
        url(path: "/upload", query: [("sessionId", sessionID), ("fileId", fileID), ("token", token)])
    }

    func cancel(sessionID: String) -> URL? {
        url(path: "/cancel", query: [("sessionId", sessionID)])
    }
}

// MARK: - Prepare upload

struct LocalSendFileMetadata: Codable, Equatable, Sendable {
    var modified: String?
    var accessed: String?
}

struct LocalSendFileDescriptor: Codable, Equatable, Sendable {
    var id: String
    var fileName: String
    var size: Int64
    var fileType: String
    var sha256: String?
    var preview: String?
    var metadata: LocalSendFileMetadata?
}

struct LocalSendPrepareUploadRequest: Codable, Equatable, Sendable {
    var info: LocalSendPeerInfo
    var files: [String: LocalSendFileDescriptor]
}

struct LocalSendPrepareUploadResponse: Codable, Equatable, Sendable {
    var sessionId: String
    /// File id to upload token; files the receiver declined are absent.
    var files: [String: String]
}

enum LocalSendPrepareOutcome: Equatable, Sendable {
    case accepted(LocalSendPrepareUploadResponse)
    /// HTTP 204: the receiver needs nothing from us.
    case nothingToTransfer
}

// MARK: - Errors

enum LocalSendTransferError: Error, Equatable, Sendable {
    case invalidRequest
    case pinRequired
    case pinInvalid
    case rejected
    case busy
    case tooManyRequests
    case invalidToken
    case checksumMismatch
    case receiverFailed
    case unexpectedStatus(Int)
    case malformedResponse
    case timeout
    case networkLost
    case unreachable
    case certificateMismatch
    case cancelled
    case fileUnreadable(String)
    case noFiles
    case unsupportedVersion

    /// `prepare-upload` status codes. 200 and 204 are not errors.
    static func fromPrepare(status: Int) -> LocalSendTransferError? {
        switch status {
        case 200, 204: return nil
        case 400: return .invalidRequest
        case 401: return .pinRequired
        case 403: return .rejected
        case 409: return .busy
        case 429: return .tooManyRequests
        case 500: return .receiverFailed
        default: return .unexpectedStatus(status)
        }
    }

    /// `upload` status codes. Any 2xx is success.
    static func fromUpload(status: Int) -> LocalSendTransferError? {
        switch status {
        case 200..<300: return nil
        case 400: return .invalidRequest
        case 403: return .invalidToken
        case 409: return .busy
        case 422: return .checksumMismatch
        case 429: return .tooManyRequests
        case 500: return .receiverFailed
        default: return .unexpectedStatus(status)
        }
    }

    static func from(urlError: URLError, certificateRejected: Bool) -> LocalSendTransferError {
        if certificateRejected { return .certificateMismatch }
        switch urlError.code {
        case .cancelled: return .cancelled
        case .timedOut: return .timeout
        case .networkConnectionLost, .notConnectedToInternet, .dataNotAllowed: return .networkLost
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff: return .unreachable
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
             .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected:
            return .certificateMismatch
        default: return .networkLost
        }
    }

    var message: String {
        switch self {
        case .invalidRequest: return L10n.tr("Alıcı isteği anlamadı. Alıcıdaki LocalSend uygulamasını güncelleyip yeniden deneyin.")
        case .pinRequired: return L10n.tr("Alıcı bir PIN istiyor.")
        case .pinInvalid: return L10n.tr("PIN yanlış. Yeniden deneyin.")
        case .rejected: return L10n.tr("Alıcı dosyaları kabul etmedi.")
        case .busy: return L10n.tr("Alıcı şu anda başka bir aktarımla meşgul. Biraz sonra yeniden deneyin.")
        case .tooManyRequests: return L10n.tr("Alıcı çok fazla istek aldı. Biraz bekleyip yeniden deneyin.")
        case .invalidToken: return L10n.tr("Alıcı dosya aktarımını reddetti.")
        case .checksumMismatch: return L10n.tr("Dosya alıcıya bozuk ulaştı (sağlama toplamı uyuşmadı).")
        case .receiverFailed: return L10n.tr("Alıcıda bilinmeyen bir hata oluştu.")
        case .unexpectedStatus(let code): return L10n.tr("Alıcı beklenmeyen bir yanıt verdi (\(code)).")
        case .malformedResponse: return L10n.tr("Alıcının yanıtı anlaşılamadı.")
        case .timeout: return L10n.tr("Alıcı zamanında yanıt vermedi.")
        case .networkLost: return L10n.tr("Ağ bağlantısı kesildi.")
        case .unreachable: return L10n.tr("Cihaza ulaşılamadı. Aynı ağda olduklarından emin olun.")
        case .certificateMismatch: return L10n.tr("Cihazın kimliği doğrulanamadı; aktarım durduruldu.")
        case .cancelled: return L10n.tr("Aktarım iptal edildi.")
        case .fileUnreadable(let name): return L10n.tr("“\(name)” okunamadı.")
        case .noFiles: return L10n.tr("Gönderilecek dosya yok.")
        case .unsupportedVersion: return L10n.tr("Bu cihaz desteklenen LocalSend sürümünü kullanmıyor.")
        }
    }
}

// MARK: - PIN flow

/// `prepare-upload` answers 401 when a PIN is needed or the given one is wrong. We ask once, retry once with
/// the typed PIN and give up if the receiver still answers 401.
struct LocalSendPINFlow: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case initial
        case waitingForPIN
        case retrying(pin: String)
        case failed
    }

    enum Action: Equatable, Sendable {
        case askForPIN
        case fail(LocalSendTransferError)
    }

    private(set) var state: State = .initial

    /// The PIN to put in the next request, if any.
    var pin: String? {
        if case .retrying(let pin) = state { return pin }
        return nil
    }

    mutating func unauthorized() -> Action {
        switch state {
        case .initial:
            state = .waitingForPIN
            return .askForPIN
        case .retrying:
            state = .failed
            return .fail(.pinInvalid)
        case .waitingForPIN, .failed:
            state = .failed
            return .fail(.pinRequired)
        }
    }

    /// Returns false when no PIN was being asked for or the PIN is empty.
    @discardableResult
    mutating func submit(pin: String) -> Bool {
        let trimmed = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard state == .waitingForPIN, !trimmed.isEmpty else { return false }
        state = .retrying(pin: trimmed)
        return true
    }

    mutating func cancelPrompt() {
        if state == .waitingForPIN { state = .failed }
    }
}

// MARK: - Certificate fingerprint

enum LocalSendCertificatePolicy {
    /// Lower-case hex without separators.
    static func normalized(_ fingerprint: String) -> String {
        fingerprint.lowercased().filter { $0.isHexDigit }
    }

    static func fingerprint(ofCertificateData data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// An HTTPS peer is trusted only when the SHA-256 of its certificate equals the fingerprint it announced.
    static func accepts(certificateData: Data, expectedFingerprint: String) -> Bool {
        let expected = normalized(expectedFingerprint)
        guard expected.count == 64 else { return false }
        return fingerprint(ofCertificateData: certificateData) == expected
    }
}

// MARK: - Progress

struct LocalSendFileProgress: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case pending, sending, done, skipped
        case failed(LocalSendTransferError)
    }

    let id: String
    var name: String
    var size: Int64
    var sent: Int64 = 0
    var status: Status = .pending

    var fraction: Double {
        switch status {
        case .done: return 1
        case .pending, .skipped: return 0
        case .sending, .failed:
            guard size > 0 else { return 0 }
            return min(1, max(0, Double(sent) / Double(size)))
        }
    }
}

enum LocalSendProgressMath {
    /// Bytes counted for a file: all of it when done, the clamped sent bytes while sending, none when skipped.
    static func countedBytes(_ file: LocalSendFileProgress) -> Int64 {
        switch file.status {
        case .skipped: return 0
        case .done: return file.size
        case .pending: return 0
        case .sending, .failed: return min(max(file.sent, 0), file.size)
        }
    }

    static func totalBytes(_ files: [LocalSendFileProgress]) -> Int64 {
        files.filter { $0.status != .skipped }.reduce(0) { $0 + max($1.size, 0) }
    }

    static func sentBytes(_ files: [LocalSendFileProgress]) -> Int64 {
        files.reduce(0) { $0 + countedBytes($1) }
    }

    /// 0...1. Empty files carry no bytes, so a transfer made only of empty files is measured by file count.
    static func fraction(_ files: [LocalSendFileProgress]) -> Double {
        let active = files.filter { $0.status != .skipped }
        guard !active.isEmpty else { return 0 }
        let total = totalBytes(files)
        if total > 0 { return min(1, Double(sentBytes(files)) / Double(total)) }
        return Double(active.filter { $0.status == .done }.count) / Double(active.count)
    }
}
