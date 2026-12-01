import Darwin
import Foundation
import IOKit
import MacMaxxingCore

// MARK: - Raw counters and pure math (no I/O, unit-testable)

/// Cumulative host CPU ticks (user, system, idle, nice) as `host_statistics(HOST_CPU_LOAD_INFO)` reports them.
struct SystemHealthCPUTicks: Equatable, Sendable {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32
}

/// Page counts from `host_statistics64(HOST_VM_INFO64)` plus the physical memory size.
struct SystemHealthMemoryStats: Equatable, Sendable {
    var totalBytes: UInt64
    var pageSize: UInt64
    var internalPages: UInt64
    var purgeablePages: UInt64
    var wiredPages: UInt64
    var compressorPages: UInt64
    var freePages: UInt64
}

/// One network interface's 32-bit cumulative byte counters (`if_data`).
struct SystemHealthInterfaceCounters: Equatable, Sendable {
    var name: String
    var receivedBytes: UInt32
    var sentBytes: UInt32
}

enum SystemHealthMath {
    /// Busy ratio (0...1) over the interval between two tick readings; nil when no time passed.
    static func cpuUsage(previous: SystemHealthCPUTicks, current: SystemHealthCPUTicks) -> Double? {
        let user = Double(current.user &- previous.user)
        let system = Double(current.system &- previous.system)
        let nice = Double(current.nice &- previous.nice)
        let idle = Double(current.idle &- previous.idle)
        let total = user + system + nice + idle
        guard total > 0 else { return nil }
        return min(1, max(0, (user + system + nice) / total))
    }

    /// Activity Monitor's "Memory Used": app memory (internal - purgeable) + wired + compressed.
    static func memoryUsedBytes(_ stats: SystemHealthMemoryStats) -> UInt64 {
        let app = stats.internalPages > stats.purgeablePages ? stats.internalPages - stats.purgeablePages : 0
        return (app + stats.wiredPages + stats.compressorPages) * stats.pageSize
    }

    static func memoryUsage(_ stats: SystemHealthMemoryStats) -> Double? {
        guard stats.totalBytes > 0 else { return nil }
        return min(1, max(0, Double(memoryUsedBytes(stats)) / Double(stats.totalBytes)))
    }

    /// Interfaces that carry real traffic: no loopback, tunnels or peer-to-peer helper links
    /// (a VPN tunnel would otherwise count the same bytes twice).
    static func countsForNetwork(_ name: String) -> Bool {
        let ignored = ["lo", "utun", "awdl", "llw", "gif", "stf", "ap", "anpi"]
        return !ignored.contains { name.hasPrefix($0) }
    }

    /// Extracts the GPU busy percent from an IOAccelerator `PerformanceStatistics` dictionary.
    static func gpuUtilization(from statistics: [String: Any]) -> Int? {
        for key in ["Device Utilization %", "GPU Activity(%)"] {
            if let number = statistics[key] as? NSNumber { return min(max(number.intValue, 0), 100) }
        }
        return nil
    }
}

/// Turns the wrapping 32-bit per-interface counters into 64-bit monotonic totals.
struct SystemHealthNetworkAccumulator: Sendable {
    private var last: [String: SystemHealthInterfaceCounters] = [:]
    private(set) var receivedTotal: Double = 0
    private(set) var sentTotal: Double = 0

    mutating func add(_ interfaces: [SystemHealthInterfaceCounters]) -> (received: Double, sent: Double) {
        var seen: [String: SystemHealthInterfaceCounters] = [:]
        for interface in interfaces where SystemHealthMath.countsForNetwork(interface.name) {
            if let previous = last[interface.name] {
                receivedTotal += Double(interface.receivedBytes &- previous.receivedBytes)
                sentTotal += Double(interface.sentBytes &- previous.sentBytes)
            }
            seen[interface.name] = interface
        }
        last = seen
        return (receivedTotal, sentTotal)
    }
}

/// Where the reader gets raw numbers from; tests inject fakes.
struct SystemHealthSources: Sendable {
    var cpuTicks: @Sendable () -> SystemHealthCPUTicks?
    var memory: @Sendable () -> SystemHealthMemoryStats?
    var gpuUtilization: @Sendable () -> Int?
    var interfaces: @Sendable () -> [SystemHealthInterfaceCounters]
    var loadAverage: @Sendable () -> [Double]?
    /// Wait between the two tick readings of the very first CPU sample.
    var warmup: Duration = .milliseconds(150)

    static let live = SystemHealthSources(
        cpuTicks: NativeSystemCounters.cpuTicks,
        memory: NativeSystemCounters.memory,
        gpuUtilization: NativeSystemCounters.gpuUtilization,
        interfaces: NativeSystemCounters.interfaces,
        loadAverage: NativeSystemCounters.loadAverage
    )
}

/// Native readers: Mach host statistics, IOKit and getifaddrs. No child processes.
enum NativeSystemCounters {
    static func cpuTicks() -> SystemHealthCPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return SystemHealthCPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }

    static func memory() -> SystemHealthMemoryStats? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var total: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &total, &size, nil, 0) == 0, total > 0 else { return nil }
        return SystemHealthMemoryStats(
            totalBytes: total,
            pageSize: UInt64(getpagesize()),
            internalPages: UInt64(stats.internal_page_count),
            purgeablePages: UInt64(stats.purgeable_count),
            wiredPages: UInt64(stats.wire_count),
            compressorPages: UInt64(stats.compressor_page_count),
            freePages: UInt64(stats.free_count)
        )
    }

    static func gpuUtilization() -> Int? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Int?
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            guard let property = IORegistryEntryCreateCFProperty(entry, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let statistics = property as? [String: Any],
                  let value = SystemHealthMath.gpuUtilization(from: statistics) else { continue }
            best = max(best ?? 0, value)
        }
        return best
    }

    static func interfaces() -> [SystemHealthInterfaceCounters] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var result: [SystemHealthInterfaceCounters] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr,
                  Int32(address.pointee.sa_family) == AF_LINK,
                  flags & IFF_UP != 0,
                  flags & IFF_LOOPBACK == 0,
                  let data = entry.pointee.ifa_data else { continue }
            let counters = data.assumingMemoryBound(to: if_data.self).pointee
            result.append(SystemHealthInterfaceCounters(
                name: String(cString: entry.pointee.ifa_name),
                receivedBytes: counters.ifi_ibytes,
                sentBytes: counters.ifi_obytes
            ))
        }
        return result
    }

    static func loadAverage() -> [Double]? {
        var values = [Double](repeating: 0, count: 3)
        return getloadavg(&values, 3) == 3 ? values : nil
    }
}

// MARK: - Reader

actor SystemHealthDataReader {
    static let shared = SystemHealthDataReader()

    private struct NetworkSample {
        let receivedBytes: Double
        let sentBytes: Double
        let date: Date
    }

    private let sources: SystemHealthSources
    private var previousNetworkSample: NetworkSample?
    private var networkAccumulator = SystemHealthNetworkAccumulator()
    private var previousCPUTicks: SystemHealthCPUTicks?

    init(sources: SystemHealthSources = .live) {
        self.sources = sources
    }

    func read(preferences: WidgetPreferences, now: Date = Date()) async -> OfficialWidgetSnapshot {
        let cpu = await cpuUsage()
        let memoryStats = sources.memory()
        let memory = memoryStats.flatMap(SystemHealthMath.memoryUsage)
        let gpu = sources.gpuUtilization()
        let networkRate = rates(for: networkAccumulator.add(sources.interfaces()), now: now)
        let disk = diskUsage()
        let thermal = thermalStateText(ProcessInfo.processInfo.thermalState)
        let uptime = durationText(ProcessInfo.processInfo.systemUptime)

        var rows: [OfficialWidgetRow] = []
        if preferences.boolean("showCPU", default: true) {
            rows.append(.init(id: "cpu", title: L10n.tr("CPU"), value: cpu.map(percent) ?? "--", detail: loadAverage(), utilizationPercent: cpu.map(percentValue)))
        }
        if preferences.boolean("showMemory", default: true) {
            rows.append(.init(id: "memory", title: L10n.tr("Bellek"), value: memory.map(percent) ?? "--", detail: memoryStats.map(memoryDetail), utilizationPercent: memory.map(percentValue)))
        }
        if preferences.boolean("showGPU", default: true) {
            rows.append(.init(id: "gpu", title: L10n.tr("GPU"), value: gpu.map { L10n.tr("%\($0)") } ?? L10n.tr("Desteklenmiyor"), detail: L10n.tr("Apple grafik birimi"), utilizationPercent: gpu.map { min(max($0, 0), 100) }))
        }
        if preferences.boolean("showDisk", default: true) {
            rows.append(.init(id: "disk", title: L10n.tr("Disk"), value: disk.map { percent($0.usedRatio) } ?? "--", detail: disk.map { L10n.tr("\(bytes($0.available)) boş") }, utilizationPercent: disk.map { percentValue($0.usedRatio) }))
        }
        if preferences.boolean("showNetwork", default: true) {
            rows.append(.init(
                id: "network",
                title: L10n.tr("Ağ"),
                value: networkRate.map { "↓ \(rate($0.receivedPerSecond))" } ?? L10n.tr("Ölçülüyor"),
                detail: networkRate.map { "↑ \(rate($0.sentPerSecond))" }
            ))
        }
        if preferences.boolean("showThermal", default: true) {
            rows.append(.init(id: "thermal", title: L10n.tr("Termal durum"), value: thermal.title, detail: thermal.detail))
        }
        if preferences.boolean("showUptime", default: true) {
            rows.append(.init(id: "uptime", title: L10n.tr("Çalışma süresi"), value: uptime, detail: L10n.tr("Son yeniden başlatmadan beri")))
        }

        let visibleRows = Array(rows.prefix(preferences.maximumRows))
        let cpuText = cpu.map(percent) ?? "--"
        let memoryText = memory.map { "RAM \(percent($0))" } ?? "RAM --"
        return OfficialWidgetSnapshot(
            primaryText: L10n.tr("CPU \(cpuText)"),
            secondaryText: "\(memoryText) · \(thermal.title)",
            rows: visibleRows
        )
    }

    private func rates(for totals: (received: Double, sent: Double), now: Date) -> (receivedPerSecond: Double, sentPerSecond: Double)? {
        defer { previousNetworkSample = NetworkSample(receivedBytes: totals.received, sentBytes: totals.sent, date: now) }
        guard let previousNetworkSample else { return nil }
        let elapsed = now.timeIntervalSince(previousNetworkSample.date)
        guard elapsed > 0, totals.received >= previousNetworkSample.receivedBytes, totals.sent >= previousNetworkSample.sentBytes else { return nil }
        return (
            (totals.received - previousNetworkSample.receivedBytes) / elapsed,
            (totals.sent - previousNetworkSample.sentBytes) / elapsed
        )
    }

    /// Busy ratio since the previous read; the very first read measures a short window itself
    /// so it never reports the since-boot average.
    private func cpuUsage() async -> Double? {
        guard let current = sources.cpuTicks() else { return nil }
        if let previous = previousCPUTicks {
            previousCPUTicks = current
            return SystemHealthMath.cpuUsage(previous: previous, current: current)
        }
        try? await Task.sleep(for: sources.warmup)
        guard let second = sources.cpuTicks() else { previousCPUTicks = current; return nil }
        previousCPUTicks = second
        return SystemHealthMath.cpuUsage(previous: current, current: second)
    }

    private func memoryDetail(_ stats: SystemHealthMemoryStats) -> String {
        let used = ByteCountFormatter.string(fromByteCount: Int64(SystemHealthMath.memoryUsedBytes(stats)), countStyle: .memory)
        let total = ByteCountFormatter.string(fromByteCount: Int64(stats.totalBytes), countStyle: .memory)
        return "\(used) / \(total)"
    }

    private func loadAverage() -> String? {
        guard let values = sources.loadAverage() else { return nil }
        return "Load Avg: " + values.map { String(format: "%.2f", $0) }.joined(separator: ", ")
    }

    private func diskUsage() -> (usedRatio: Double, available: Int64)? {
        guard let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity,
              let available = values.volumeAvailableCapacityForImportantUsage,
              total > 0 else { return nil }
        return (1 - Double(available) / Double(total), available)
    }

    private func percentValue(_ ratio: Double) -> Int { Int((min(max(ratio, 0), 1) * 100).rounded()) }
    private func percent(_ ratio: Double) -> String { L10n.tr("%\(percentValue(ratio))") }
    private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
    private func rate(_ value: Double) -> String { L10n.tr("\(ByteCountFormatter.string(fromByteCount: Int64(max(0, value)), countStyle: .file))/sn") }

    private func durationText(_ seconds: TimeInterval) -> String {
        let days = Int(seconds) / 86_400
        let hours = (Int(seconds) % 86_400) / 3_600
        return days > 0 ? L10n.tr("\(days) gün \(hours) sa") : L10n.tr("\(hours) sa")
    }

    private func thermalStateText(_ state: ProcessInfo.ThermalState) -> (title: String, detail: String) {
        switch state {
        case .nominal: return (L10n.tr("Normal"), L10n.tr("Sistem rahat çalışıyor"))
        case .fair: return (L10n.tr("Ilık"), L10n.tr("Hafif termal baskı var"))
        case .serious: return (L10n.tr("Yüksek"), L10n.tr("Performans düşebilir"))
        case .critical: return (L10n.tr("Kritik"), L10n.tr("Mac'in soğuması gerekiyor"))
        @unknown default: return (L10n.tr("Bilinmiyor"), L10n.tr("Termal veri kullanılamıyor"))
        }
    }
}
