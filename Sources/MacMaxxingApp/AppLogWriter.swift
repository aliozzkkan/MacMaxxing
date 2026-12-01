import Darwin
import Foundation

/// One bounded queue owns all file operations. An append failure never falls
/// back to replacing the existing log; failed lines remain available to retry.
final class AppLogWriter: @unchecked Sendable {
    struct Limits: Sendable {
        var maximumFileBytes = 2 * 1_024 * 1_024
        var archiveCount = 3
        var maximumLineBytes = 16 * 1_024
        var maximumPendingBytes = 256 * 1_024
        var maximumPendingRecords = 1_024
        var retryDelay: TimeInterval = 30
    }
    private let fileURL: URL
    private let limits: Limits
    private let queue = DispatchQueue(label: "MacMaxxing.log-writer", qos: .utility)
    private let lock = NSLock()
    private var pending: [Data] = []
    private var pendingBytes = 0
    private var scheduled = false
    private var dropped = 0
    private let appendOverride: (@Sendable (Data) throws -> Void)?
    var maximumLineBytes: Int { limits.maximumLineBytes }

    init(fileURL: URL, limits: Limits = .init(), append: (@Sendable (Data) throws -> Void)? = nil) {
        self.fileURL = fileURL
        var checked = limits
        checked.maximumFileBytes = max(128, limits.maximumFileBytes)
        checked.maximumLineBytes = max(128, min(limits.maximumLineBytes, checked.maximumFileBytes))
        checked.maximumPendingBytes = max(checked.maximumLineBytes, limits.maximumPendingBytes)
        checked.maximumPendingRecords = max(1, limits.maximumPendingRecords)
        checked.archiveCount = max(0, min(8, limits.archiveCount))
        checked.retryDelay = max(0.05, limits.retryDelay)
        self.limits = checked
        appendOverride = append
    }

    @discardableResult func record(_ line: Data) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard line.count <= limits.maximumLineBytes,
              pending.count < limits.maximumPendingRecords,
              line.count <= limits.maximumPendingBytes - pendingBytes else {
            dropped = min(dropped, Int.max - 1) + 1
            return false
        }
        pending.append(line)
        pendingBytes += line.count
        if !scheduled {
            scheduled = true
            queue.async { [self] in drain() }
        }
        return true
    }

    var pendingSize: (records: Int, bytes: Int) {
        lock.lock(); defer { lock.unlock() }
        return (pending.count, pendingBytes)
    }

    func flush() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: drain(scheduleRetry: false)) }
        }
    }

    @discardableResult private func drain(scheduleRetry: Bool = true) -> Bool {
        while true {
            lock.lock()
            // The whole queue is written with one open and one synchronize.
            let batch = pending
            let lost = batch.isEmpty ? dropped : 0
            lock.unlock()
            guard !batch.isEmpty else {
                if lost > 0 {
                    var written = 0
                    do { try append([Data("Günlük kuyruğu doldu: \(lost) kayıt yazılamadı.\n".utf8)], written: &written) }
                    catch { return retry(scheduleRetry) }
                }
                lock.lock()
                dropped = max(0, dropped - lost)
                if pending.isEmpty { scheduled = false; lock.unlock(); return true }
                lock.unlock()
                continue
            }
            var written = 0
            var failure: (any Error)?
            autoreleasepool {
                do { try append(batch, written: &written) } catch { failure = error }
            }
            // Lines that reached the file stay out of the queue; the rest remain for the retry.
            lock.lock()
            let done = min(written, batch.count)
            pending.removeFirst(done)
            pendingBytes -= batch[..<done].reduce(0) { $0 + $1.count }
            lock.unlock()
            if failure != nil { return retry(scheduleRetry) }
        }
    }

    private func retry(_ scheduleRetry: Bool) -> Bool {
        // A forced flush can fail without spinning. Normal records retain one
        // delayed worker wake, rather than another closure for every message.
        if scheduleRetry {
            queue.asyncAfter(deadline: .now() + limits.retryDelay) { [weak self] in self?.drain() }
        }
        return false
    }

    /// Appends `lines` in order. `written` counts the lines that are safely on disk (synchronized), also
    /// when an error is thrown part-way, so the caller keeps only the rest.
    private func append(_ lines: [Data], written: inout Int) throws {
        if let appendOverride {
            for line in lines { try appendOverride(line); written += 1 }
            return
        }
        guard !lines.isEmpty else { return }
        let manager = FileManager.default
        try manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle = try openLog()
        defer { try? handle.close() }
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw POSIXError(.EIO) }
        if info.st_size > limits.maximumFileBytes {
            // Keep the newest complete lines of a preexisting oversized log.
            // Write the bounded replacement before changing the original.
            try handle.seek(toOffset: UInt64(info.st_size - off_t(limits.maximumFileBytes)))
            var tail = try handle.read(upToCount: limits.maximumFileBytes) ?? Data()
            if let newline = tail.firstIndex(of: 10) { tail.removeSubrange(...newline) }
            try replaceWithTail(tail)
            try handle.close()
            handle = try openLog()
            info.st_size = off_t(tail.count)
        }
        var size = Int(info.st_size)
        _ = try handle.seekToEnd()
        var unsynced = 0
        for line in lines {
            if size + line.count > limits.maximumFileBytes {
                if unsynced > 0 {
                    try handle.synchronize()
                    written += unsynced
                    unsynced = 0
                }
                try handle.close()
                try rotate()
                handle = try openLog()
                size = 0
                _ = try handle.seekToEnd()
            }
            try handle.write(contentsOf: line)
            size += line.count
            unsynced += 1
        }
        try handle.synchronize()
        written += unsynced
    }

    private func openLog() throws -> FileHandle {
        let descriptor = fileURL.path.withCString { Darwin.open($0, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600) }
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            Darwin.close(descriptor); throw POSIXError(.EIO)
        }
        guard fchmod(descriptor, 0o600) == 0 else { Darwin.close(descriptor); throw POSIXError(.EIO) }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private func replaceWithTail(_ tail: Data) throws {
        let temporary = fileURL.deletingLastPathComponent().appendingPathComponent(".log-" + UUID().uuidString)
        let descriptor = temporary.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600) }
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close(); try? FileManager.default.removeItem(at: temporary) }
        try handle.write(contentsOf: tail)
        try handle.synchronize()
        try SecureShelfStorage.atomicMove(temporary, to: fileURL)
    }

    private func rotate() throws {
        let manager = FileManager.default
        func archive(_ index: Int) -> URL { fileURL.appendingPathExtension(String(index)) }
        if limits.archiveCount == 0 { try manager.removeItem(at: fileURL); return }
        if manager.fileExists(atPath: archive(limits.archiveCount).path) { try manager.removeItem(at: archive(limits.archiveCount)) }
        if limits.archiveCount > 1 {
            for index in stride(from: limits.archiveCount - 1, through: 1, by: -1) {
                if manager.fileExists(atPath: archive(index).path) { try manager.moveItem(at: archive(index), to: archive(index + 1)) }
            }
        }
        try manager.moveItem(at: fileURL, to: archive(1))
    }
}
