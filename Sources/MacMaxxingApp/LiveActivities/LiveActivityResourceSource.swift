import AppKit
import Darwin
import MacMaxxingCore
import SwiftUI

/// Uzun süre çok işlemci ya da çok bellek kullanan uygulamaları izleyen saf karar mantığı.
/// Yardımcı süreçler (ör. tarayıcı sekme süreçleri) en dıştaki `.app` paketine toplanır; paket
/// dışındaki komut satırı araçları (ör. Homebrew ile gelen `ffmpeg`) kendi yoluyla sayılır.
/// Sistem klasöründeki süreçler kullanıcı bir şey yapamayacağı için sayılmaz.
struct ResourceHogTracker {
    struct AppUsage: Equatable {
        var bundlePath: String
        var name: String
        /// Süreçlerin toplam kullanıcı + sistem işlemci süresi (sn).
        var cpuSeconds: Double
        var footprintBytes: UInt64
    }

    enum Reason: Equatable { case cpu, memory }

    struct Alert: Equatable {
        var bundlePath: String
        var name: String
        var reason: Reason
        /// 100 = bir çekirdeğin tamamı.
        var cpuPercent: Double
        var footprintBytes: UInt64
        /// Yüksek işlemcinin sürdüğü süre (bellek uyarısında 0).
        var duration: TimeInterval
    }

    static let cpuThresholdPercent: Double = 90
    static let sustainedDuration: TimeInterval = 120
    static let cooldown: TimeInterval = 30 * 60
    static let minimumMemoryThreshold: UInt64 = 3 * 1_073_741_824
    /// Aynı uygulama için bellek uyarısı ancak kullanım bu kat artarsa tekrarlanır.
    static let memoryGrowthFactor = 1.5

    let memoryThreshold: UInt64
    private var previous: [String: Double] = [:]
    private var previousTime: Date?
    private var streakStart: [String: Date] = [:]
    private var lastAlert: [String: Date] = [:]
    private var lastMemoryAlert: [String: UInt64] = [:]

    init(physicalMemory: UInt64 = ProcessInfo.processInfo.physicalMemory) {
        memoryThreshold = max(Self.minimumMemoryThreshold, physicalMemory / 4)
    }

    static let systemPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/Library/Apple/", "/private/", "/Library/Developer/CommandLineTools/"]

    /// Yürütülebilir dosya yolundan uyarının ait olacağı yolu bulur: en dıştaki uygulama paketi
    /// ya da paket dışındaki araç için kendi yolu. Sistem süreçleri için `nil`.
    static func bundlePath(forExecutable path: String) -> String? {
        guard path.hasPrefix("/"), !systemPrefixes.contains(where: path.hasPrefix) else { return nil }
        guard let range = path.range(of: ".app/") else { return path }
        return String(path[..<range.lowerBound]) + ".app"
    }

    static func displayName(forPath path: String) -> String {
        let last = (path as NSString).lastPathComponent
        return last.hasSuffix(".app") ? String(last.dropLast(4)) : last
    }

    /// Yeni bir ölçümü işler; uyarı gerekiyorsa en önemli tek uyarıyı döndürür.
    mutating func ingest(_ usages: [AppUsage], now: Date) -> Alert? {
        let elapsed = previousTime.map { now.timeIntervalSince($0) } ?? 0
        let intervalStart = previousTime ?? now
        previousTime = now
        var alerts: [Alert] = []
        var seen: Set<String> = []

        for usage in usages {
            let key = usage.bundlePath
            seen.insert(key)
            let before = previous[key]
            previous[key] = usage.cpuSeconds

            var percent = 0.0
            if let before, elapsed > 0, usage.cpuSeconds >= before {
                percent = (usage.cpuSeconds - before) / elapsed * 100
            }
            if percent >= Self.cpuThresholdPercent {
                let start = streakStart[key] ?? intervalStart
                streakStart[key] = start
                let duration = now.timeIntervalSince(start)
                if duration >= Self.sustainedDuration, canAlert(key, .cpu, now) {
                    alerts.append(Alert(bundlePath: key, name: usage.name, reason: .cpu, cpuPercent: percent,
                                        footprintBytes: usage.footprintBytes, duration: duration))
                }
            } else {
                streakStart[key] = nil
            }

            if usage.footprintBytes >= memoryThreshold,
               lastMemoryAlert[key].map({ Double(usage.footprintBytes) >= Double($0) * Self.memoryGrowthFactor }) ?? true {
                alerts.append(Alert(bundlePath: key, name: usage.name, reason: .memory, cpuPercent: percent,
                                    footprintBytes: usage.footprintBytes, duration: 0))
            }
        }
        // Kapanan uygulama yeniden açılınca bellek uyarısı baştan değerlendirilir.
        for key in previous.keys where !seen.contains(key) {
            previous[key] = nil
            streakStart[key] = nil
            lastMemoryAlert[key] = nil
        }

        // Bellek uyarısı daha acildir; aynı türde en yüksek değer seçilir.
        guard let alert = alerts.max(by: { lhs, rhs in
            if lhs.reason != rhs.reason { return lhs.reason == .cpu }
            return lhs.reason == .memory ? lhs.footprintBytes < rhs.footprintBytes : lhs.cpuPercent < rhs.cpuPercent
        }) else { return nil }
        lastAlert[cooldownKey(alert.bundlePath, alert.reason)] = now
        if alert.reason == .memory { lastMemoryAlert[alert.bundlePath] = alert.footprintBytes }
        return alert
    }

    private func cooldownKey(_ key: String, _ reason: Reason) -> String {
        key + (reason == .cpu ? "#cpu" : "#memory")
    }

    private func canAlert(_ key: String, _ reason: Reason, _ now: Date) -> Bool {
        guard let last = lastAlert[cooldownKey(key, reason)] else { return true }
        return now.timeIntervalSince(last) >= Self.cooldown
    }
}

/// `.resourceHogs`: yoğun kaynak kullanan uygulama uyarısı. Kaynak yalnızca tür açıkken çalışır;
/// 15 sn'de bir, arka plan kuyruğunda kullanıcının süreçlerini `proc_pid_rusage` ile okur.
@MainActor
final class LiveActivityResourceSource: LiveActivitySource {
    static let activityID = "alerts.resource"
    static let sampleInterval: TimeInterval = 15
    static let alertDuration: TimeInterval = 12

    static func activity(for alert: ResourceHogTracker.Alert, icon: NSImage?, now: Date) -> LiveActivity {
        let memory = ByteCountFormatter.string(fromByteCount: Int64(alert.footprintBytes), countStyle: .memory)
        let cpu = Int(alert.cpuPercent.rounded())
        let value = alert.reason == .cpu ? L10n.tr("%\(cpu) işlemci") : L10n.tr("\(memory) bellek")
        let minutes = max(1, Int((alert.duration / 60).rounded()))
        var lines = [alert.reason == .cpu
            ? L10n.tr("\(minutes) dakikadır yoğun işlemci kullanıyor")
            : L10n.tr("Belleğin büyük bölümünü kullanıyor")]
        lines.append(L10n.tr("İşlemci %\(cpu) · Bellek \(memory)"))
        lines.append(L10n.tr("Etkinlik Monitörü'nü aç"))
        return LiveActivity(
            id: activityID, kind: .resourceHogs, priority: 78,
            leading: icon.map { .image($0) } ?? .symbol(alert.reason == .cpu ? "flame.fill" : "memorychip.fill"),
            trailing: .twoLine(alert.name, value),
            tint: .orange,
            accessibilityLabel: L10n.tr("\(alert.name) yoğun kaynak kullanıyor: \(value)"),
            expiresAt: now.addingTimeInterval(alertDuration),
            detailLines: lines,
            tapAction: { openActivityMonitor() }
        )
    }

    static func openActivityMonitor() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ActivityMonitor") {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private let center: LiveActivityCenter
    private let sample: @Sendable () -> [ResourceHogTracker.AppUsage]
    private var tracker = ResourceHogTracker()
    private var timer: Timer?
    private var inFlight = false

    init(center: LiveActivityCenter,
         sample: @escaping @Sendable () -> [ResourceHogTracker.AppUsage] = LiveActivityResourceSource.readUsage) {
        self.center = center
        self.sample = sample
    }

    func start() {
        guard timer == nil else { return }
        tracker = ResourceHogTracker()
        let timer = Timer(timeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 3
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        center.end(id: Self.activityID)
    }

    private func tick() {
        guard !inFlight else { return }
        inFlight = true
        let sample = sample
        Task.detached(priority: .utility) { [weak self] in
            let usages = sample()
            await MainActor.run {
                guard let self else { return }
                self.inFlight = false
                guard self.timer != nil else { return }
                let now = Date()
                if let alert = self.tracker.ingest(usages, now: now) {
                    let icon = NSWorkspace.shared.icon(forFile: alert.bundlePath)
                    self.center.post(Self.activity(for: alert, icon: icon, now: now))
                }
            }
        }
    }

    // MARK: Okuma

    nonisolated private static let timebase: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    /// Bu kullanıcının süreçlerini uygulama paketine göre toplar. Okunamayan süreçler atlanır.
    nonisolated static func readUsage() -> [ResourceHogTracker.AppUsage] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = pids.withUnsafeMutableBufferPointer {
            proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size))
        }
        guard filled > 0 else { return [] }
        let own = getpid()
        let uid = getuid()
        var totals: [String: ResourceHogTracker.AppUsage] = [:]
        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)

        for pid in pids.prefix(Int(filled)) where pid > 0 && pid != own {
            var info = proc_bsdshortinfo()
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdshortinfo>.size)) > 0,
                  info.pbsi_uid == uid else { continue }
            let length = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            guard length > 0 else { continue }
            let path = String(cString: pathBuffer)
            guard let bundle = ResourceHogTracker.bundlePath(forExecutable: path) else { continue }

            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard result == 0 else { continue }
            let seconds = Double(usage.ri_user_time + usage.ri_system_time) * timebase / 1_000_000_000
            var entry = totals[bundle] ?? ResourceHogTracker.AppUsage(
                bundlePath: bundle, name: ResourceHogTracker.displayName(forPath: bundle), cpuSeconds: 0, footprintBytes: 0)
            entry.cpuSeconds += seconds
            entry.footprintBytes += usage.ri_phys_footprint
            totals[bundle] = entry
        }
        return Array(totals.values)
    }
}
