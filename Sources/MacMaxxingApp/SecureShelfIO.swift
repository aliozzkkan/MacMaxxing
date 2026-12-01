import CryptoKit
import Darwin
import Foundation

/// Serialize heavy vault work away from the UI. Only the small atomic commit is
/// performed after the main actor has verified the unlocked session again.
actor SecureShelfIO {
    private let storage: SecureShelfStorage
    init(storage: SecureShelfStorage) { self.storage = storage }

    func recoverExports(_ recovery: SecureShelfExportRecovery) -> SecureShelfExportRecovery.Report {
        recovery.recover()
    }

    func mayCreateKey() throws -> Bool { try storage.mayCreateKey() }
    func prepare(key: SymmetricKey) throws { try storage.prepare(key: key) }
    func listing(key: SymmetricKey) throws -> SecureShelfStorage.Listing { try storage.listing(key: key) }

    func stageFile(_ url: URL, key: SymmetricKey) throws -> SecureShelfStorage.StagedRecord {
        try Task.checkCancellation()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw SecureShelfError.unsupportedFile }
        let data = try BoundedFileReader.read(url, maximumBytes: SecureShelfStorage.maximumFileBytes)
        try Task.checkCancellation()
        return try storage.stage(.init(entry: .init(id: UUID(), name: url.lastPathComponent, kind: .file,
            byteCount: data.count, createdAt: Date()), content: data), key: key)
    }

    func stageImage(_ data: Data, name: String, key: SymmetricKey) throws -> SecureShelfStorage.StagedRecord {
        try Task.checkCancellation()
        return try storage.stage(.init(entry: .init(id: UUID(), name: name, kind: .file,
            byteCount: data.count, createdAt: Date()), content: data), key: key)
    }

    func content(id: UUID, key: SymmetricKey) throws -> Data {
        try Task.checkCancellation()
        let content = try storage.read(id: id, key: key).content
        try Task.checkCancellation()
        return content
    }

    func preview(id: UUID, key: SymmetricKey) throws -> SecureShelfLoadedPreview {
        try Task.checkCancellation()
        let record = try storage.read(id: id, key: key)
        return try SecureShelfPreviewLoader.load(record.content, name: record.entry.name)
    }

    func export(id: UUID, key: SymmetricKey, stage: SecureShelfExportStage) throws {
        guard stage.isActive else { throw SecureShelfError.locked }
        let content = try storage.read(id: id, key: key).content
        try Task.checkCancellation()
        try stage.write(content)
    }
}

/// The user's destination is replaced only after a live unlocked-session check.
/// Locking unlinks any pending plaintext immediately, including an open file
/// that a background write is still finishing.
final class SecureShelfExportStage: @unchecked Sendable {
    private let lock = NSLock()
    private var active = true
    private var isPreparing = false
    private let destination: URL
    private let recovery: SecureShelfExportRecovery
    private let prepareReceipt: @Sendable (URL, UUID) throws -> SecureShelfExportRecovery.Lease
    private var lease: SecureShelfExportRecovery.Lease?

    init(destination: URL, recovery: SecureShelfExportRecovery = .shared,
         prepareReceipt: (@Sendable (URL, UUID) throws -> SecureShelfExportRecovery.Lease)? = nil) {
        self.destination = destination
        self.recovery = recovery
        self.prepareReceipt = prepareReceipt ?? { folder, id in try recovery.begin(in: folder, id: id) }
    }
    var isActive: Bool { lock.lock(); defer { lock.unlock() }; return active }

    func write(_ data: Data) throws {
        let handle = try openTemporary()
        defer { try? handle.close() }
        for offset in stride(from: 0, to: data.count, by: 65_536) {
            try Task.checkCancellation()
            guard isActive else { throw SecureShelfError.locked }
            try handle.write(contentsOf: data[offset..<min(offset + 65_536, data.count)])
        }
        try handle.synchronize()
        guard isActive else { throw SecureShelfError.locked }
    }

    private func openTemporary() throws -> FileHandle {
        lock.lock()
        guard active else { lock.unlock(); throw SecureShelfError.locked }
        guard lease == nil, !isPreparing else { lock.unlock(); throw CocoaError(.fileWriteFileExists) }
        isPreparing = true
        lock.unlock()
        // Receipt fsync/bookmark work may be slow. Locking the vault must not
        // wait for it; an invalidated preparation never creates plaintext.
        defer { lock.lock(); isPreparing = false; lock.unlock() }
        let pending = try prepareReceipt(destination.deletingLastPathComponent(), UUID())
        lock.lock()
        defer { lock.unlock() }
        guard active else { recovery.discardUnstarted(pending); throw SecureShelfError.locked }
        lease = pending
        let descriptor = pending.temporary.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600) }
        guard descriptor >= 0 else {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            recovery.discardUnstarted(pending)
            lease = nil
            throw error
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    func commit() throws {
        lock.lock()
        defer { lock.unlock() }
        guard active, let lease else { throw SecureShelfError.locked }
        try SecureShelfStorage.atomicMove(lease.temporary, to: destination)
        active = false
        recovery.finish(lease)
        self.lease = nil
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        active = false
        if let lease { recovery.finish(lease); self.lease = nil }
    }
    deinit { cancel() }
}
