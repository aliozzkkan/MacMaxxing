import Darwin
import Foundation

/// Signal a process group only after verifying that it belongs to this job.
/// Converter children inheriting that group are stopped with their parent.
final class VideoDownloadJob: @unchecked Sendable {
    let process: Process
    let workspace: URL
    private let group: pid_t
    private let ownsGroup: Bool
    private let stopLock = NSLock()
    private var stoppedConfirmed = false

    init(process: Process, workspace: URL) {
        self.process = process
        self.workspace = workspace
        group = process.processIdentifier
        ownsGroup = group > 0 && getpgid(group) == group && group != getpgrp()
    }

    func stopAndClean() -> Bool {
        stopLock.lock()
        defer { stopLock.unlock() }
        // If removal failed after exit, a later retry only removes the owned
        // folder. It must never signal an old process-group identifier again.
        if stoppedConfirmed { return clean() }
        guard ownsGroup else {
            // A very short successful command may already have been reaped.
            guard !process.isRunning, groupAbsent else { return false }
            stoppedConfirmed = true
            return clean()
        }
        if !groupAbsent { _ = kill(-group, SIGTERM) }
        let grace = DispatchTime.now() + 0.5
        while DispatchTime.now() < grace, !stopped { Thread.sleep(forTimeInterval: 0.02) }
        if !stopped { _ = kill(-group, SIGKILL) }
        let deadline = DispatchTime.now() + 2
        while DispatchTime.now() < deadline, !stopped { Thread.sleep(forTimeInterval: 0.02) }
        guard stopped else { return false }
        stoppedConfirmed = true
        return clean()
    }

    private var groupAbsent: Bool { kill(-group, 0) == -1 && errno == ESRCH }
    private var stopped: Bool { groupAbsent && !process.isRunning }
    private func clean() -> Bool {
        do {
            try FileManager.default.removeItem(at: workspace)
            return true
        } catch {
            let failure = error as NSError
            return failure.domain == NSCocoaErrorDomain && failure.code == NSFileNoSuchFileError
                || failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOENT)
        }
    }
}

/// Drain without waiting for EOF inherited by a child. Bound unfinished lines
/// and queued updates, preserve split UTF-8, and deliver final output before exit.
final class VideoDownloadOutputReader: @unchecked Sendable {
    private let lock = NSLock()
    private let handle: FileHandle
    private var active = true
    private var remainder = Data()
    private var lines: [String] = []
    private var discardingLine = false
    private var notificationPending = false

    init(handle: FileHandle) {
        self.handle = handle
        let flags = fcntl(handle.fileDescriptor, F_GETFL)
        _ = fcntl(handle.fileDescriptor, F_SETFL, flags | O_NONBLOCK)
    }

    func drain() -> Bool {
        lock.withLock {
            guard active else { return false }
            readAvailable()
            guard !lines.isEmpty, !notificationPending else { return false }
            notificationPending = true
            return true
        }
    }

    func takeLines() -> [String] {
        lock.withLock {
            let result = lines
            lines.removeAll(keepingCapacity: true)
            notificationPending = false
            return result
        }
    }

    func finish() -> [String] {
        handle.readabilityHandler = nil
        return lock.withLock {
            if active {
                readAvailable()
                if !remainder.isEmpty, !discardingLine { appendLine() }
                active = false
                try? handle.close()
            }
            let result = lines
            lines.removeAll()
            remainder.removeAll()
            notificationPending = false
            return result
        }
    }

    private func readAvailable() {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        // A noisy inherited writer cannot make a single drain run forever.
        for _ in 0..<16 {
            let count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count)
            if count > 0 {
                for byte in bytes.prefix(count) {
                    if byte == 10 || byte == 13 {
                        if !discardingLine { appendLine() }
                        remainder.removeAll(keepingCapacity: true)
                        discardingLine = false
                    } else if !discardingLine {
                        if remainder.count < 16_384 { remainder.append(byte) }
                        else { remainder.removeAll(keepingCapacity: true); discardingLine = true }
                    }
                }
            } else if count < 0 && errno == EINTR { continue }
            else { break }
        }
    }

    private func appendLine() {
        guard !remainder.isEmpty else { return }
        lines.append(String(decoding: remainder, as: UTF8.self))
        if lines.count > 64 { lines.removeFirst(lines.count - 64) }
    }
}
