import Foundation
import os

/// A value protected by an unfair lock. Replaces `nonisolated(unsafe) static var`
/// caches: the closure form keeps every read and write inside the critical section.
public final class LockedValue<Value>: @unchecked Sendable { // Access is serialized by `lock`.
    private let lock: OSAllocatedUnfairLock<Value>

    public init(_ value: Value) {
        lock = OSAllocatedUnfairLock(uncheckedState: value)
    }

    @discardableResult
    public func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        try lock.withLockUnchecked(body)
    }

    public var value: Value {
        get { lock.withLockUnchecked { $0 } }
        set { lock.withLockUnchecked { $0 = newValue } }
    }
}
