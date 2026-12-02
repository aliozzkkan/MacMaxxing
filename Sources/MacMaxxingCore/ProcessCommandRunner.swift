import Darwin
import Foundation

private final class ProcessOutputBuffer: @unchecked Sendable { // Guarded by `lock`.
    private let lock = NSLock()
    private let statusLock = NSLock()
    private let handle: FileHandle
    private let maximumBytes: Int
    private let deadline: DispatchTime
    private var active = true
    private var failed = false
    private var cancellationRequested = false
    private var data = Data()

    init(handle: FileHandle, maximumBytes: Int, deadline: DispatchTime) {
        self.handle = handle
        self.maximumBytes = maximumBytes
        self.deadline = deadline
        let flags = fcntl(handle.fileDescriptor, F_GETFL)
        _ = fcntl(handle.fileDescriptor, F_SETFL, flags | O_NONBLOCK)
    }

    func drain() {
        lock.lock()
        defer { lock.unlock() }
        guard active else { return }
        drainLocked()
    }

    private func drainLocked() {
        var bytes = [UInt8](repeating: 0, count: 65_536)
        while active {
            // A continuously writing child must not hold this lock beyond the
            // command's deadline or allocate an unbounded stdout document.
            guard DispatchTime.now() < deadline,
                  !statusLock.withLock({ cancellationRequested }) else { failLocked(); return }
            let count = Darwin.read(handle.fileDescriptor, &bytes, min(bytes.count, maximumBytes - data.count + 1))
            if count > 0 {
                guard count <= maximumBytes - data.count else { failLocked(); return }
                data.append(contentsOf: bytes.prefix(count))
            }
            else if count < 0 && errno == EINTR { continue }
            else if count == 0 || errno == EAGAIN || errno == EWOULDBLOCK { break }
            else { failLocked(); return }
        }
    }

    private func failLocked() {
        statusLock.withLock { failed = true }
        active = false
        data.removeAll(keepingCapacity: false)
        try? handle.close()
    }

    var hasFailed: Bool { statusLock.withLock { failed } }

    func cancel() {
        // Do not wait for a continuously draining reader to request cancellation.
        statusLock.withLock { cancellationRequested = true }
        lock.withLock { failLocked() }
    }

    func finish() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        if active {
            drainLocked()
            active = false
            try? handle.close()
        }
        return hasFailed ? nil : data
    }
}

public enum ProcessCommandRunner {
    public static let maximumOutputBytes = 8 * 1_024 * 1_024

    public static func run(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval,
        maximumOutputBytes: Int = ProcessCommandRunner.maximumOutputBytes,
        standardInput: Data? = nil,
        mergeStandardError: Bool = false
    ) -> String? {
        guard timeoutSeconds.isFinite, timeoutSeconds > 0,
              maximumOutputBytes >= 0, maximumOutputBytes <= Self.maximumOutputBytes else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        // Callers consume stdout only. Never leave an unread stderr pipe that
        // can fill and stop an otherwise healthy command.
        process.standardError = mergeStandardError ? outputPipe : FileHandle.nullDevice
        let inputPipe = standardInput == nil ? nil : Pipe()
        if let inputPipe { process.standardInput = inputPipe }
        let deadline = DispatchTime.now() + min(timeoutSeconds, 86_400)
        let outputBuffer = ProcessOutputBuffer(handle: outputPipe.fileHandleForReading,
                                              maximumBytes: maximumOutputBytes, deadline: deadline)
        outputPipe.fileHandleForReading.readabilityHandler = { _ in outputBuffer.drain() }
        defer {
            outputPipe.fileHandleForReading.readabilityHandler = nil
            _ = outputBuffer.finish()
            try? outputPipe.fileHandleForWriting.close()
        }

        // `run` is synchronous by contract: callers invoke it from detached tasks or
        // background queues, never from the main actor.
        let finished = BlockingLatch()
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() }
        catch { return nil }
        try? outputPipe.fileHandleForWriting.close()
        if let inputPipe, let standardInput {
            // Secrets travel over stdin instead of argv; a dead child must not raise SIGPIPE here.
            try? inputPipe.fileHandleForReading.close()
            let descriptor = inputPipe.fileHandleForWriting.fileDescriptor
            _ = fcntl(descriptor, F_SETNOSIGPIPE, 1)
            standardInput.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let written = Darwin.write(descriptor, buffer.baseAddress! + offset, buffer.count - offset)
                    if written > 0 { offset += written }
                    else if written < 0 && errno == EINTR { continue }
                    else { break }
                }
            }
            try? inputPipe.fileHandleForWriting.close()
        }

        var completed = false
        while !Task.isCancelled, !outputBuffer.hasFailed, DispatchTime.now() < deadline {
            if finished.wait(timeout: 0.05) {
                completed = true
                break
            }
        }
        guard completed, !Task.isCancelled, !outputBuffer.hasFailed else {
            outputBuffer.cancel()
            if process.isRunning {
                process.terminate()
                if !finished.wait(timeout: 0.5), process.isRunning {
                    _ = kill(process.processIdentifier, SIGKILL)
                    _ = finished.wait(timeout: 0.5)
                }
            }
            return nil
        }
        outputPipe.fileHandleForReading.readabilityHandler = nil
        guard process.terminationStatus == 0 else { return nil }
        // Nonblocking draining also handles commands whose children inherited
        // stdout; completion must not wait indefinitely for those children.
        guard let bytes = outputBuffer.finish(), !Task.isCancelled else { return nil }
        return String(data: bytes, encoding: .utf8)
    }
}
