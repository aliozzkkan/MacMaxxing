import AppKit
import Darwin
import Foundation
import MacMaxxingCore

/// Everything the tiles display, collected once per refresh while the panel is open.
struct MenuBarCenterSnapshot {
    struct Media {
        var title: String
        var artist: String?
        var isPlaying: Bool
        var artwork: NSImage?
    }

    struct Event {
        var title: String
        var timeText: String
        var meetingURL: URL?
    }

    struct Focus {
        var phaseTitle: String
        var isRunning: Bool
        var isPaused: Bool
        var totalSeconds: Int
        var remainingSeconds: Int
        var endsAt: Date?
    }

    var media: Media?
    var awakeActive = false
    var awakeEndsAt: Date?
    var focus: Focus?
    var isMuted = false
    var event: Event?
    var power: PowerMetrics?
    /// 0...1 fractions; `nil` while no reading exists.
    var cpuLoad: Double?
    var memoryUsage: Double?
    var shelfCount = 0

    static let empty = MenuBarCenterSnapshot()
}

/// User actions the tiles can trigger; the controller supplies the real implementations.
struct MenuBarCenterActions {
    var togglePlayPause: () -> Void = {}
    var nextTrack: () -> Void = {}
    var previousTrack: () -> Void = {}
    var toggleAwake: () -> Void = {}
    var focusPrimary: () -> Void = {}
    var toggleMute: () -> Void = {}
    var joinEvent: (URL) -> Void = { _ in }
    var openShelf: () -> Void = {}
    var openPalette: () -> Void = {}
    var openNotes: () -> Void = {}
    var readScreenText: () -> Void = {}
    var openSettings: () -> Void = {}
}

/// Reads CPU and memory use from the kernel. CPU is the share of busy ticks since the previous call,
/// so it needs two samples; nothing runs unless `sample()` is called.
final class MenuBarSystemLoadSampler {
    private var previous: host_cpu_load_info?

    func sample() -> (cpu: Double?, memory: Double?) {
        (cpu(), memory())
    }

    private func cpu() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        defer { previous = info }
        guard let old = previous else { return nil }
        func delta(_ new: UInt32, _ old: UInt32) -> Double { Double(new &- old) }
        let user = delta(info.cpu_ticks.0, old.cpu_ticks.0)
        let system = delta(info.cpu_ticks.1, old.cpu_ticks.1)
        let idle = delta(info.cpu_ticks.2, old.cpu_ticks.2)
        let nice = delta(info.cpu_ticks.3, old.cpu_ticks.3)
        let total = user + system + idle + nice
        guard total > 0 else { return nil }
        return min(max((user + system + nice) / total, 0), 1)
    }

    private func memory() -> Double? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard total > 0 else { return nil }
        let pageSize = Double(getpagesize())
        let used = Double(stats.active_count + stats.wire_count + stats.compressor_page_count) * pageSize
        return min(max(used / total, 0), 1)
    }
}
