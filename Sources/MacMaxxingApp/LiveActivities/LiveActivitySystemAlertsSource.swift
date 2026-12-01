import Foundation
import IOKit.ps
import MacMaxxingCore
import SwiftUI

/// Kritik pil, dolmak üzere disk ve aşırı ısınma uyarıları (`.systemAlerts`).
/// Pil ve ısı olay güdümlüdür (IOPS / `thermalStateDidChangeNotification`); disk tek bir
/// 10 dakikalık zamanlayıcıyla denetlenir.
@MainActor
final class LiveActivitySystemAlertsSource: LiveActivitySource {
    static let batteryID = "alerts.battery"
    static let diskID = "alerts.disk"
    static let thermalID = "alerts.thermal"
    static let criticalBatteryThreshold = 10
    static let diskAlertDuration: TimeInterval = 8
    static let diskCheckInterval: TimeInterval = 10 * 60
    static let diskMinimumBytes: Int64 = 5 * 1_000_000_000
    static let diskMinimumFraction = 0.05

    // MARK: Saf kararlar

    static func isBatteryCritical(_ state: LiveActivityChargingSource.PowerState) -> Bool {
        !state.onAC && state.percent <= criticalBatteryThreshold
    }

    static func isDiskLow(available: Int64, total: Int64) -> Bool {
        guard total > 0 else { return false }
        return available < diskMinimumBytes || Double(available) < Double(total) * diskMinimumFraction
    }

    /// Disk uyarısı yalnızca kurulu iken tetiklenir; düzelince yeniden kurulur.
    static func diskDecision(low: Bool, armed: Bool) -> (alert: Bool, armed: Bool) {
        if low { return (armed, false) }
        return (false, true)
    }

    enum Thermal: Equatable {
        case serious
        case critical
    }

    static func thermal(_ state: ProcessInfo.ThermalState) -> Thermal? {
        switch state {
        case .serious: return .serious
        case .critical: return .critical
        default: return nil
        }
    }

    static func batteryActivity(percent: Int) -> LiveActivity {
        LiveActivity(
            id: batteryID, kind: .systemAlerts, priority: 90,
            leading: .symbol("battery.0percent"), trailing: .text("%\(percent)"), tint: .red,
            accessibilityLabel: L10n.tr("Pil kritik, yüzde \(percent). Şarja takın"),
            expiresAt: nil, detailLines: [L10n.tr("Şarja takın")]
        )
    }

    static func formattedBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func diskActivity(available: Int64, now: Date) -> LiveActivity {
        let free = formattedBytes(available)
        return LiveActivity(
            id: diskID, kind: .systemAlerts, priority: 80,
            leading: .symbol("internaldrive.fill"), trailing: .text(free), tint: .orange,
            accessibilityLabel: L10n.tr("Disk neredeyse dolu, \(free) boş"),
            expiresAt: now.addingTimeInterval(diskAlertDuration)
        )
    }

    static func thermalActivity(_ level: Thermal) -> LiveActivity {
        let critical = level == .critical
        let text = critical ? L10n.tr("Çok sıcak") : L10n.tr("Sıcak")
        return LiveActivity(
            id: thermalID, kind: .systemAlerts, priority: critical ? 89 : 82,
            leading: .symbol(critical ? "thermometer.high" : "thermometer.medium"),
            trailing: .text(text), tint: critical ? .red : .orange,
            accessibilityLabel: critical ? L10n.tr("Mac aşırı ısındı") : L10n.tr("Mac ısınıyor"),
            expiresAt: nil
        )
    }

    // MARK: Kaynak

    private let center: LiveActivityCenter
    private let readPower: () -> LiveActivityChargingSource.PowerState?
    private let readDisk: () -> (available: Int64, total: Int64)?
    private let readThermal: () -> ProcessInfo.ThermalState
    private var runLoopSource: CFRunLoopSource?
    private var diskTimer: Timer?
    private var thermalObserver: NSObjectProtocol?
    private var diskArmed = true
    private var running = false

    init(
        center: LiveActivityCenter,
        readPower: @escaping () -> LiveActivityChargingSource.PowerState? = LiveActivityChargingSource.readSystemState,
        readDisk: @escaping () -> (available: Int64, total: Int64)? = LiveActivitySystemAlertsSource.readStartupVolume,
        readThermal: @escaping () -> ProcessInfo.ThermalState = { ProcessInfo.processInfo.thermalState }
    ) {
        self.center = center
        self.readPower = readPower
        self.readDisk = readDisk
        self.readThermal = readThermal
    }

    func start() {
        guard !running else { return }
        running = true
        diskArmed = true
        checkBattery()
        checkDisk()
        checkThermal()

        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let owner = Unmanaged<LiveActivitySystemAlertsSource>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.checkBattery() }
        }, context)?.takeRetainedValue() {
            runLoopSource = source
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        }

        thermalObserver = NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkThermal() }
        }

        let interval = Self.diskCheckInterval
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDisk() }
        }
        timer.tolerance = 30
        RunLoop.main.add(timer, forMode: .common)
        diskTimer = timer
    }

    func stop() {
        running = false
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
            CFRunLoopSourceInvalidate(runLoopSource)
        }
        runLoopSource = nil
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
        thermalObserver = nil
        diskTimer?.invalidate()
        diskTimer = nil
        center.end(id: Self.batteryID)
        center.end(id: Self.diskID)
        center.end(id: Self.thermalID)
    }

    func checkBattery() {
        guard let state = readPower() else { return }
        if Self.isBatteryCritical(state) {
            center.post(Self.batteryActivity(percent: state.percent))
        } else {
            center.end(id: Self.batteryID)
        }
    }

    func checkDisk(now: Date = Date()) {
        guard let volume = readDisk() else { return }
        let low = Self.isDiskLow(available: volume.available, total: volume.total)
        let decision = Self.diskDecision(low: low, armed: diskArmed)
        diskArmed = decision.armed
        if decision.alert { center.post(Self.diskActivity(available: volume.available, now: now)) }
    }

    func checkThermal() {
        if let level = Self.thermal(readThermal()) {
            center.post(Self.thermalActivity(level))
        } else {
            center.end(id: Self.thermalID)
        }
    }

    nonisolated static func readStartupVolume() -> (available: Int64, total: Int64)? {
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]),
              let available = values.volumeAvailableCapacityForImportantUsage,
              let total = values.volumeTotalCapacity else { return nil }
        return (available, Int64(total))
    }
}
