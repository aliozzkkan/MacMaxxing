import Foundation

/// A byte-rate limiter shared by every flow of one app in one direction.
///
/// `reserve(_:)` takes `bytes` from the bucket and returns how long the caller must wait before it
/// moves them; the bucket may go into debt, so a large chunk is delayed instead of being split.
/// The bucket holds at most one second of tokens, so an idle app cannot burst far past its limit.
public final class TokenBucket: @unchecked Sendable {
    private let lock = NSLock()
    private var bytesPerSecond: Double
    private var tokens: Double
    private var last: TimeInterval
    private let now: @Sendable () -> TimeInterval

    public init(bytesPerSecond: Int, now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.bytesPerSecond = Double(max(bytesPerSecond, 1))
        self.tokens = Double(max(bytesPerSecond, 1))
        self.now = now
        self.last = now()
    }

    public var rate: Int { lock.withLock { Int(bytesPerSecond) } }

    /// Changes the rate; tokens over the new one-second capacity are dropped.
    public func setRate(bytesPerSecond: Int) {
        lock.withLock {
            refill()
            self.bytesPerSecond = Double(max(bytesPerSecond, 1))
            tokens = min(tokens, self.bytesPerSecond)
        }
    }

    /// Seconds to wait before moving `bytes` (0 when they fit now).
    public func reserve(_ bytes: Int) -> TimeInterval {
        lock.withLock {
            refill()
            tokens -= Double(max(bytes, 0))
            return tokens >= 0 ? 0 : -tokens / bytesPerSecond
        }
    }

    private func refill() {
        let current = now()
        let elapsed = max(current - last, 0)
        last = current
        tokens = min(tokens + elapsed * bytesPerSecond, bytesPerSecond)
    }
}
