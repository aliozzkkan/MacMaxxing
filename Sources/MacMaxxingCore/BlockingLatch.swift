import Foundation

/// A single-use latch for the few synchronous APIs that must wait for a
/// callback (EventKit permission prompts, bounded HTTP reads for synchronous
/// widget readers, child-process termination).
///
/// Waiting blocks the calling thread, so it must never be used from the main
/// actor or from the Swift cooperative pool; those callers have to use an
/// `async` API with a continuation instead. Every current caller runs on a
/// detached task, a dedicated `Thread`, or a GCD worker. (It is not asserted at
/// runtime because synchronous unit tests legitimately call these APIs from the
/// test thread.)
public final class BlockingLatch: @unchecked Sendable { // All state is guarded by `condition`.
    private let condition = NSCondition()
    private var isOpen = false

    public init() {}

    /// Opens the latch. Safe to call more than once and from any thread.
    public func signal() {
        condition.lock()
        isOpen = true
        condition.broadcast()
        condition.unlock()
    }

    public var isSignaled: Bool {
        condition.lock()
        defer { condition.unlock() }
        return isOpen
    }

    /// Blocks until `signal()` or until `timeout` seconds elapse.
    /// - Returns: `true` when the latch was opened, `false` on timeout.
    @discardableResult
    public func wait(timeout: TimeInterval) -> Bool {
        let limit = Date(timeIntervalSinceNow: max(0, timeout))
        condition.lock()
        defer { condition.unlock() }
        while !isOpen {
            if !condition.wait(until: limit) { return isOpen }
        }
        return true
    }

    /// Blocks without a timeout. Only for short hand-offs that are guaranteed to be signalled
    /// (for example waiting for a freshly started thread to reach its run loop).
    public func wait() {
        condition.lock()
        defer { condition.unlock() }
        while !isOpen { condition.wait() }
    }
}
