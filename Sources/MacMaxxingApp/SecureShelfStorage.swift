import CryptoKit
import Darwin
import Foundation
import LocalAuthentication
import Security
import MacMaxxingCore

struct SecureShelfEntry: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable { case file, note }
    let id: UUID
    var name: String
    let kind: Kind
    var byteCount: Int
    let createdAt: Date
}

enum SecureShelfError: LocalizedError {
    case locked, invalidData, unsupportedFile, tooLarge, keychain(OSStatus)
    var errorDescription: String? {
        switch self {
        case .locked: L10n.tr("Önce Güvenli Raf'ın kilidini açın.")
        case .invalidData: L10n.tr("Şifreli içerik okunamadı. Mevcut veriler korunuyor.")
        case .unsupportedFile: L10n.tr("Klasörleri önce ZIP olarak sıkıştırın. Dosya, görsel, bağlantı veya metin ekleyebilirsiniz.")
        case .tooLarge: L10n.tr("Tek dosya en fazla 256 MB, not en fazla 1 MB olabilir.")
        case .keychain(let status): L10n.tr("Güvenli anahtara erişilemedi. İşlem iptal edilmiş veya uygulama imzası uygun olmayabilir.") + " (\(status))"
        }
    }
}

/// The key itself is gated by macOS user presence, not merely a UI password prompt.
enum SecureShelfKeychain {
    static func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.local.MacMaxxing.secure-shelf.v1",
         kSecAttrAccount as String: "vault-key",
         kSecUseDataProtectionKeychain as String: true]
    }

    static func key(context: LAContext, mayCreate: Bool) throws -> SymmetricKey {
        var request = query()
        request[kSecReturnData as String] = true
        request[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecSuccess, let bytes = result as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard status == errSecItemNotFound, mayCreate else { throw SecureShelfError.keychain(status) }
        var error: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly, .userPresence, &error) else {
            throw SecureShelfError.invalidData
        }
        let key = SymmetricKey(size: .bits256)
        var addition = query()
        addition[kSecAttrAccessControl as String] = access
        addition[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        let added = SecItemAdd(addition as CFDictionary, nil)
        guard added == errSecSuccess else { throw SecureShelfError.keychain(added) }
        return key
    }
}

/// Names and content share one authenticated encrypted record. Atomic replacement
/// makes note edits crash-safe; a bad record never silently resets the vault.
struct SecureShelfStorage: Sendable {
    struct Record: Codable, Sendable { var entry: SecureShelfEntry; var content: Data }
    struct StagedRecord: Sendable { let entry: SecureShelfEntry; let file: URL }
    struct ReadIssue: Equatable, Sendable {
        enum Kind: Equatable, Sendable { case damaged, unavailable, tooLarge }
        let file: URL
        let kind: Kind
        var id: UUID? { UUID(uuidString: file.deletingPathExtension().lastPathComponent) }
    }
    struct Listing: Sendable {
        let entries: [SecureShelfEntry]
        let issues: [ReadIssue]
    }
    let directory: URL
    static let maximumFileBytes = 256 * 1_024 * 1_024
    // Older JSONEncoder versions escape every '/' in base64 as '\/'. Preserve
    // those existing records while bounding their worst-case encoded size.
    static let maximumSealedBytes = sealedByteLimit(contentBytes: maximumFileBytes, escapingSlashes: true)
    static func sealedByteLimit(contentBytes: Int, escapingSlashes: Bool) -> Int {
        ((contentBytes + 2) / 3) * 4 * (escapingSlashes ? 2 : 1) + 1_024 * 1_024
    }

    var marker: URL { directory.appendingPathComponent("vault.check") }
    func prepare(key: SymmetricKey) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        var location = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try location.setResourceValues(values)
        do {
            try verifyKey(key)
        } catch where Self.isMissing(error) {
            // Never create a fresh marker over an existing vault with a lost key.
            guard try recordURLs().isEmpty else { throw SecureShelfError.invalidData }
            try write(encrypt(Data("MacMaxxing Secure Shelf 1".utf8), key: key, identity: "vault"), to: marker)
        }
    }
    func mayCreateKey() throws -> Bool {
        do {
            _ = try BoundedFileReader.read(marker, maximumBytes: 4_096)
            return false
        } catch where Self.isMissing(error) {
            return try recordURLs().isEmpty
        }
    }
    func recordURLs() throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "sealed" }
        } catch where Self.isMissing(error) { return [] }
    }
    /// Authenticate the vault before isolating individual failures. A wrong key
    /// or a damaged/missing marker must never look like an empty, unlocked vault.
    func listing(key: SymmetricKey) throws -> Listing {
        try verifyKey(key)
        var entries: [SecureShelfEntry] = []
        var issues: [ReadIssue] = []
        for file in try recordURLs().sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            try Task.checkCancellation()
            do {
                guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                      file.lastPathComponent == url(id).lastPathComponent else {
                    throw SecureShelfError.invalidData
                }
                entries.append(try autoreleasepool { try readEntry(id: id, key: key) })
            } catch is CancellationError { throw CancellationError() }
            catch {
                let kind: ReadIssue.Kind
                if (error as NSError).domain == NSCocoaErrorDomain,
                   (error as NSError).code == NSFileReadTooLargeError {
                    kind = .tooLarge
                } else if let failure = error as? SecureShelfError {
                    switch failure {
                    case .tooLarge: kind = .tooLarge
                    case .invalidData: kind = .damaged
                    default: kind = .unavailable
                    }
                } else if error is DecodingError || error is CryptoKitError {
                    kind = .damaged
                } else { kind = .unavailable }
                issues.append(ReadIssue(file: file, kind: kind))
            }
        }
        try Task.checkCancellation()
        return Listing(entries: entries.sorted { $0.createdAt > $1.createdAt }, issues: issues)
    }
    private func verifyKey(_ key: SymmetricKey) throws {
        guard try decrypt(BoundedFileReader.read(marker, maximumBytes: 4_096), key: key, identity: "vault")
                == Data("MacMaxxing Secure Shelf 1".utf8) else { throw SecureShelfError.invalidData }
    }
    private static func isMissing(_ error: Error) -> Bool {
        let failure = error as NSError
        return failure.domain == NSCocoaErrorDomain
            && [NSFileReadNoSuchFileError, NSFileNoSuchFileError].contains(failure.code)
            || failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOENT)
    }
    func entries(key: SymmetricKey) throws -> [SecureShelfEntry] {
        try recordURLs().map { url in
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { throw SecureShelfError.invalidData }
            return try autoreleasepool { try readEntry(id: id, key: key) }
        }.sorted { $0.createdAt > $1.createdAt }
    }
    func read(id: UUID, key: SymmetricKey) throws -> Record {
        let record = try SecureShelfRecordCodec.decode(plaintext(id: id, key: key), includeContent: true)
        guard record.entry.id == id else { throw SecureShelfError.invalidData }
        return record
    }
    private func readEntry(id: UUID, key: SymmetricKey) throws -> SecureShelfEntry {
        let entry = try SecureShelfRecordCodec.decode(plaintext(id: id, key: key), includeContent: false).entry
        guard entry.id == id else { throw SecureShelfError.invalidData }
        return entry
    }
    private func plaintext(id: UUID, key: SymmetricKey) throws -> Data {
        // Ciphertext is released before JSON processing. Every byte remains
        // authenticated, including when only metadata is requested.
        try AES.GCM.open(sealedBox(id: id), using: key, authenticating: Data(id.uuidString.utf8))
    }
    private func sealedBox(id: UUID) throws -> AES.GCM.SealedBox {
        // CryptoKit owns its ciphertext copy. Release the file-read buffer
        // before allocating the plaintext buffer, rather than retaining all three.
        try AES.GCM.SealedBox(combined: BoundedFileReader.read(url(id), maximumBytes: Self.maximumSealedBytes))
    }
    func save(_ record: Record, key: SymmetricKey) throws {
        let staged = try stage(record, key: key)
        defer { discard(staged) }
        try commit(staged)
    }
    func stage(_ record: Record, key: SymmetricKey) throws -> StagedRecord {
        let encrypted = try seal(record, key: key)
        return try stageSealed(encrypted, entry: record.entry)
    }
    func seal(_ record: Record, key: SymmetricKey) throws -> Data {
        try Task.checkCancellation()
        guard record.entry.byteCount == record.content.count else { throw SecureShelfError.invalidData }
        guard record.content.count <= Self.maximumFileBytes,
              record.entry.kind != .note || record.content.count <= 1_024 * 1_024 else { throw SecureShelfError.tooLarge }
        // AES.GCM.seal produces authenticated ciphertext. A second full decrypt
        // needlessly duplicates the large plaintext before atomic staging.
        let box = try sealRecord(record, key: key)
        guard let encrypted = box.combined else { throw SecureShelfError.invalidData }
        try Task.checkCancellation()
        return encrypted
    }
    private func sealRecord(_ record: Record, key: SymmetricKey) throws -> AES.GCM.SealedBox {
        // Release the JSON buffer before creating CryptoKit's combined output.
        try AES.GCM.seal(SecureShelfRecordCodec.encode(record), using: key,
                         authenticating: Data(record.entry.id.uuidString.utf8))
    }
    func stageSealed(_ encrypted: Data, entry: SecureShelfEntry) throws -> StagedRecord {
        guard encrypted.count <= Self.maximumSealedBytes else { throw SecureShelfError.tooLarge }
        let staged = StagedRecord(entry: entry, file: directory.appendingPathComponent(".pending-" + UUID().uuidString))
        do { try write(encrypted, to: staged.file) }
        catch { discard(staged); throw error }
        return staged
    }
    func commit(_ staged: StagedRecord) throws {
        guard staged.file.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else {
            throw SecureShelfError.invalidData
        }
        try Self.atomicMove(staged.file, to: url(staged.entry.id))
    }
    func discard(_ staged: StagedRecord) { try? FileManager.default.removeItem(at: staged.file) }
    static func atomicMove(_ source: URL, to target: URL) throws {
        let status = source.path.withCString { sourcePath in
            target.path.withCString { targetPath in Darwin.rename(sourcePath, targetPath) }
        }
        if status != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
    func remove(id: UUID) throws { try FileManager.default.removeItem(at: url(id)) }
    func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString + ".sealed") }
    private func write(_ bytes: Data, to url: URL) throws {
        try bytes.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    private func encrypt(_ data: Data, key: SymmetricKey, identity: String) throws -> Data {
        guard let bytes = try AES.GCM.seal(data, using: key, authenticating: Data(identity.utf8)).combined else {
            throw SecureShelfError.invalidData
        }
        return bytes
    }
    private func decrypt(_ data: Data, key: SymmetricKey, identity: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key, authenticating: Data(identity.utf8))
    }
}
