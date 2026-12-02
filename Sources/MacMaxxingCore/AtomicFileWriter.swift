import Foundation

/// One implementation of the "private file, fully written, then made visible"
/// pattern used by logs, history, recovery receipts, the secure shelf and tool
/// manifests.
///
/// All files are created with `O_CREAT | O_EXCL | O_NOFOLLOW` so an attacker-placed
/// file or symlink is never followed or overwritten, and are flushed with
/// `FileHandle.synchronize()` (fsync) before the call returns.
public enum AtomicFileWriter {
    /// Creates a new file that must not exist yet and returns an owning handle.
    /// - Throws: `POSIXError` carrying the `errno` of the failed `open(2)`.
    public static func openExclusive(at url: URL, permissions: mode_t = 0o600) throws -> FileHandle {
        let descriptor = url.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, permissions) }
        guard descriptor >= 0 else { throw posixError() }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// Flushes a directory entry to stable storage (needed after creating or renaming a file
    /// when the entry itself must survive a crash).
    public static func syncDirectory(_ directory: URL, followSymlinks: Bool = false) throws {
        let flags = O_RDONLY | O_DIRECTORY | (followSymlinks ? 0 : O_NOFOLLOW)
        let descriptor = directory.path.withCString { Darwin.open($0, flags) }
        guard descriptor >= 0 else { throw posixError() }
        defer { Darwin.close(descriptor) }
        guard fsync(descriptor) == 0 else { throw posixError() }
    }

    /// Writes `data` to a new file and fsyncs it.
    /// - Parameters:
    ///   - syncParentDirectory: also fsync the containing directory so the new name is durable.
    ///   - removeOnFailure: delete the partially written file when any step fails.
    public static func writeNewFile(
        _ data: Data,
        to url: URL,
        permissions: mode_t = 0o600,
        syncParentDirectory: Bool = false,
        followParentSymlinks: Bool = false,
        removeOnFailure: Bool = false
    ) throws {
        let handle = try openExclusive(at: url, permissions: permissions)
        var complete = false
        defer {
            try? handle.close()
            if removeOnFailure, !complete { try? FileManager.default.removeItem(at: url) }
        }
        try handle.write(contentsOf: data)
        try handle.synchronize()
        if syncParentDirectory {
            try syncDirectory(url.deletingLastPathComponent(), followSymlinks: followParentSymlinks)
        }
        complete = true
    }

    /// Replaces `destination` atomically: the new contents are written and fsynced to a
    /// temporary sibling first, then renamed over the destination. A crash leaves either
    /// the old or the new file, never a mixture. The temporary is removed on failure.
    public static func replaceFile(
        at destination: URL,
        with data: Data,
        permissions: mode_t = 0o600,
        temporaryPrefix: String = ".pending-",
        syncParentDirectory: Bool = false
    ) throws {
        let directory = destination.deletingLastPathComponent()
        let pending = directory.appendingPathComponent(temporaryPrefix + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: pending) }
        try writeNewFile(data, to: pending, permissions: permissions)
        let status = pending.path.withCString { source in
            destination.path.withCString { Darwin.rename(source, $0) }
        }
        guard status == 0 else { throw posixError() }
        if syncParentDirectory { try syncDirectory(directory) }
    }

    private static func posixError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
