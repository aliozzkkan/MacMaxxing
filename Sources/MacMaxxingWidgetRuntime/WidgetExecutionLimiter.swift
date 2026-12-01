import Foundation
import JavaScriptCore
import os

/// Applies JavaScriptCore's per-entry execution time limit to a context group.
///
/// `JSContextGroupSetExecutionTimeLimit` is exported by JavaScriptCore but is not in the public
/// headers, so it is looked up at runtime. When it cannot be found, `isAvailable` is false and the
/// runtime refuses to run community scripts (an unbounded `while(true){}` could not be stopped).
public struct WidgetExecutionLimiter: Sendable {
    public let isAvailable: Bool

    /// The real limiter: available when the symbol resolved on this machine.
    public static let system = WidgetExecutionLimiter(isAvailable: SystemTimeLimit.function != nil)
    /// A limiter that never applies limits. Used by tests to exercise the "runtime unavailable" path.
    public static let unavailable = WidgetExecutionLimiter(isAvailable: false)

    private init(isAvailable: Bool) {
        self.isAvailable = isAvailable
    }

    /// Limits every following top-level entry into `group` to `seconds` of execution. When the limit
    /// is reached the script is terminated (it cannot catch this) and `flag` is raised.
    func apply(seconds: Double, to group: JSContextGroupRef, flag: TerminationFlag) {
        guard isAvailable, let setLimit = SystemTimeLimit.function else { return }
        setLimit(group, seconds, { _, info in
            if let info {
                Unmanaged<TerminationFlag>.fromOpaque(info).takeUnretainedValue().raise()
            }
            return true
        }, Unmanaged.passUnretained(flag).toOpaque())
    }
}

/// Raised by the time-limit callback so the runtime can tell a timeout from an ordinary exception.
final class TerminationFlag: Sendable {
    private let raised = OSAllocatedUnfairLock(initialState: false)

    func raise() { raised.withLock { $0 = true } }
    func reset() { raised.withLock { $0 = false } }
    var isRaised: Bool { raised.withLock { $0 } }
}

private enum SystemTimeLimit {
    typealias ShouldTerminate = @convention(c) (JSContextRef?, UnsafeMutableRawPointer?) -> Bool
    typealias SetLimit = @convention(c) (JSContextGroupRef?, Double, ShouldTerminate?, UnsafeMutableRawPointer?) -> Void

    static let function: SetLimit? = {
        let name = "JSContextGroupSetExecutionTimeLimit"
        let image = dlopen("/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore", RTLD_NOW)
        let symbol = image.flatMap { dlsym($0, name) }
            ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) // RTLD_DEFAULT
        return symbol.map { unsafeBitCast($0, to: SetLimit.self) }
    }()
}
