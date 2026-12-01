import Foundation
import MacMaxxingCore
import os

/// Reads the memory the process is charged for. A seam so tests can script the readings.
public protocol WidgetFootprintSampling: Sendable {
    func footprintBytes() -> UInt64
}

/// The real sampler: `phys_footprint` from `task_info(TASK_VM_INFO)`, the number Activity Monitor shows.
public struct TaskInfoFootprintSampler: WidgetFootprintSampling {
    public init() {}

    public func footprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }
}

/// Blames script calls that make the process footprint grow too much.
///
/// All widget scripts share the process, so growth cannot be attributed exactly: while calls are running
/// the watchdog samples the footprint every `interval` (and once more when a call ends, so short calls are
/// caught too) and blames only the instances whose call was already executing when the growth happened —
/// each instance is measured from the footprint at the moment its own call began. With no call in
/// progress no timer runs and nothing is sampled.
public final class WidgetMemoryWatchdog: @unchecked Sendable {
    private struct ActiveCall {
        var depth: Int
        var baseline: UInt64
    }

    private let sampler: WidgetFootprintSampling
    private let growthLimitBytes: UInt64
    private let interval: Duration
    private let lock = NSLock()
    private var active: [WidgetInstanceID: ActiveCall] = [:]
    private var timer: DispatchSourceTimer?
    private var handlers: [WidgetInstanceID: @Sendable () -> Void] = [:]
    private var exceededCallback: (@Sendable ([WidgetInstanceID]) -> Void)?
    private var peak: UInt64 = 0

    public init(
        sampler: WidgetFootprintSampling,
        growthLimitBytes: UInt64 = 128 * 1_048_576,
        interval: Duration = .milliseconds(100)
    ) {
        self.sampler = sampler
        self.growthLimitBytes = growthLimitBytes
        self.interval = interval
    }

    deinit {
        timer?.cancel()
    }

    /// Called with the instances blamed for growth beyond the limit. Runs on the watchdog's thread
    /// (or the thread that ended the call), never under the watchdog's lock.
    public var onExceeded: (@Sendable ([WidgetInstanceID]) -> Void)? {
        get { lock.withLock { exceededCallback } }
        set { lock.withLock { exceededCallback = newValue } }
    }

    /// The largest growth seen during any single call so far.
    public var peakGrowthBytes: UInt64 {
        lock.withLock { peak }
    }

    /// Registers what happens to one instance when it is blamed (the runtime suspends its widget).
    public func setHandler(for instance: WidgetInstanceID, _ handler: (@Sendable () -> Void)?) {
        lock.withLock { handlers[instance] = handler }
    }

    public func callWillBegin(_ instance: WidgetInstanceID) {
        let sample = sampler.footprintBytes()
        lock.withLock {
            if var call = active[instance] {
                call.depth += 1
                active[instance] = call
            } else {
                active[instance] = ActiveCall(depth: 1, baseline: sample)
            }
            if timer == nil { startTimerLocked() }
        }
    }

    public func callDidEnd(_ instance: WidgetInstanceID) {
        guard lock.withLock({ active[instance] != nil }) else { return }
        let sample = sampler.footprintBytes()
        let blamed: [WidgetInstanceID] = lock.withLock {
            guard var call = active[instance] else { return [] }
            let exceeded = evaluateLocked(instance, call: &call, sample: sample)
            call.depth -= 1
            if call.depth <= 0 {
                active.removeValue(forKey: instance)
            } else {
                active[instance] = call
            }
            if active.isEmpty {
                timer?.cancel()
                timer = nil
            }
            return exceeded ? [instance] : []
        }
        notify(blamed)
    }

    // MARK: Sampling

    private func startTimerLocked() {
        let components = interval.components
        let seconds = max(0.001, Double(components.seconds) + Double(components.attoseconds) / 1e18)
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        timer.schedule(deadline: .now() + seconds, repeating: seconds)
        timer.setEventHandler { [weak self] in self?.tick() }
        self.timer = timer
        timer.resume()
    }

    private func tick() {
        guard lock.withLock({ !active.isEmpty }) else { return }
        let sample = sampler.footprintBytes()
        let blamed: [WidgetInstanceID] = lock.withLock {
            var exceeded: [WidgetInstanceID] = []
            for (instance, var call) in active {
                if evaluateLocked(instance, call: &call, sample: sample) { exceeded.append(instance) }
                active[instance] = call
            }
            return exceeded
        }
        notify(blamed)
    }

    /// Updates the peak and reports whether `call` grew past the limit. Once blamed, an instance is measured
    /// from the current footprint again so one spike is not reported on every tick.
    private func evaluateLocked(_ instance: WidgetInstanceID, call: inout ActiveCall, sample: UInt64) -> Bool {
        let growth = sample > call.baseline ? sample - call.baseline : 0
        peak = max(peak, growth)
        guard growth > growthLimitBytes else { return false }
        call.baseline = sample
        return true
    }

    private func notify(_ blamed: [WidgetInstanceID]) {
        guard !blamed.isEmpty else { return }
        let (callbacks, exceeded) = lock.withLock { (blamed.compactMap { handlers[$0] }, exceededCallback) }
        callbacks.forEach { $0() }
        exceeded?(blamed)
    }
}
