import Darwin
import Foundation

/// A durable receipt is written before any plaintext. Its open, exclusively
/// locked descriptor also prevents another recovery pass from touching a live export.
final class SecureShelfExportRecovery: @unchecked Sendable {
    static let shared = SecureShelfExportRecovery(directory: FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("MacMaxxing/SecureShelf/ExportRecovery", isDirectory: true))

    struct Report: Sendable {
        var removed = 0
        var unresolved = 0
    }

    private struct Receipt: Codable {
        let id: UUID
        let folderBookmark: Data
    }

    final class Lease {
        let temporary: URL
        fileprivate let receiptURL: URL
        fileprivate let handle: FileHandle
        fileprivate init(temporary: URL, receiptURL: URL, handle: FileHandle) {
            self.temporary = temporary
            self.receiptURL = receiptURL
            self.handle = handle
        }
        // A crash releases this lock in the kernel. An unfinished receipt stays
        // recoverable even when normal cleanup fails because a disk disconnects.
        deinit { try? handle.close() }
    }

    let directory: URL
    init(directory: URL) { self.directory = directory }

    func begin(in folder: URL, id: UUID) throws -> Lease {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let metadata = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard metadata.isDirectory == true, metadata.isSymbolicLink != true else { throw CocoaError(.fileWriteNoPermission) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        var root = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)

        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let bookmark: Data
        do { bookmark = try folder.bookmarkData(options: .withSecurityScope) }
        catch { bookmark = try folder.bookmarkData(options: .minimalBookmark) }
        let receipt = Receipt(id: id, folderBookmark: bookmark)
        let data = try JSONEncoder().encode(receipt)
        guard data.count <= 1_024 * 1_024 else { throw CocoaError(.fileWriteOutOfSpace) }
        let url = directory.appendingPathComponent(id.uuidString).appendingPathExtension("json")
        let descriptor = url.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600) }
        guard descriptor >= 0 else { throw Self.posixError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        do {
            guard flock(descriptor, LOCK_EX) == 0 else { throw Self.posixError() }
            try handle.write(contentsOf: data)
            try handle.synchronize()
            // Persist the directory entry as well as the receipt contents before
            // allowing the plaintext file to be created on another volume.
            let rootDescriptor = directory.path.withCString { Darwin.open($0, O_RDONLY | O_DIRECTORY | O_NOFOLLOW) }
            guard rootDescriptor >= 0 else { throw Self.posixError() }
            defer { Darwin.close(rootDescriptor) }
            guard fsync(rootDescriptor) == 0 else { throw Self.posixError() }
            return Lease(temporary: folder.appendingPathComponent(Self.temporaryName(id)), receiptURL: url, handle: handle)
        } catch {
            try? FileManager.default.removeItem(at: url)
            try? handle.close()
            throw error
        }
    }

    /// Release a receipt only after the temporary name has been removed or
    /// committed. Leave it intact on failure so a later launch can retry.
    func finish(_ lease: Lease) {
        do {
            try Self.removeTemporary(lease.temporary)
            try FileManager.default.removeItem(at: lease.receiptURL)
        } catch { /* Preserve the receipt for recovery. */ }
        try? lease.handle.close()
    }

    func discardUnstarted(_ lease: Lease) {
        // O_EXCL refused the plaintext name. That file belongs to someone else.
        try? FileManager.default.removeItem(at: lease.receiptURL)
        try? lease.handle.close()
    }

    func recover() -> Report {
        var report = Report()
        let receipts: [URL]
        do {
            let metadata = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard metadata.isDirectory == true, metadata.isSymbolicLink != true else { throw CocoaError(.fileReadNoPermission) }
            receipts = try FileManager.default.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        } catch {
            if Self.isMissing(error) { return report }
            report.unresolved = 1
            return report
        }
        for url in receipts where url.pathExtension == "json" {
            guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { continue }
            let descriptor = url.path.withCString { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK) }
            if descriptor < 0 {
                if errno != ENOENT { report.unresolved += 1 }
                continue
            }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else {
                if errno != EWOULDBLOCK && errno != EAGAIN { report.unresolved += 1 }
                continue
            }
            do {
                var attributes = stat()
                guard fstat(descriptor, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
                      attributes.st_size <= 1_024 * 1_024 else { throw CocoaError(.fileReadTooLarge) }
                // Read the locked descriptor rather than reopening a path that
                // could have been replaced between validation and reading.
                let data = try handle.read(upToCount: 1_024 * 1_024 + 1) ?? Data()
                guard data.count <= 1_024 * 1_024 else { throw CocoaError(.fileReadTooLarge) }
                let receipt = try JSONDecoder().decode(Receipt.self, from: data)
                guard receipt.id == id else { throw CocoaError(.fileReadCorruptFile) }
                var stale = false
                let folder: URL
                do {
                    folder = try URL(resolvingBookmarkData: receipt.folderBookmark,
                                     options: [.withSecurityScope, .withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
                } catch {
                    folder = try URL(resolvingBookmarkData: receipt.folderBookmark,
                                     options: [.withoutUI, .withoutMounting], bookmarkDataIsStale: &stale)
                }
                guard folder.isFileURL else { throw CocoaError(.fileReadCorruptFile) }
                let scoped = folder.startAccessingSecurityScopedResource()
                defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
                // A disconnected folder is not proof that its plaintext is gone.
                let info = try folder.resourceValues(forKeys: [.isDirectoryKey])
                guard info.isDirectory == true else { throw CocoaError(.fileReadNoSuchFile) }
                try Self.removeTemporary(folder.appendingPathComponent(Self.temporaryName(id)))
                try FileManager.default.removeItem(at: url)
                report.removed += 1
            } catch { report.unresolved += 1 }
        }
        return report
    }

    private static func temporaryName(_ id: UUID) -> String { ".MacMaxxing-export-" + id.uuidString }
    private static func removeTemporary(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch {
            guard isMissing(error) else { throw error }
            // A removed/unmounted parent must retain its receipt for reconnection.
            let folder = try url.deletingLastPathComponent().resourceValues(forKeys: [.isDirectoryKey])
            guard folder.isDirectory == true else { throw error }
        }
    }
    private static func isMissing(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == NSCocoaErrorDomain && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(value.code)
            || value.domain == NSPOSIXErrorDomain && value.code == Int(ENOENT)
    }
    private static func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
