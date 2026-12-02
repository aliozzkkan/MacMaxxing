import Foundation
import MacMaxxingCore
import SwiftUI

/// Düşük pil uyarısı politikası: bir cihazın yüzdesi ardışık okumalarda eşiğin üstünden eşiğe ya da
/// altına inince bir kez uyarır; aynı cihaz için en fazla 30 dakikada bir tekrarlar.
struct LowBatteryAlertPolicy {
    var threshold: Int
    var minimumInterval: TimeInterval
    private var lastPercent: [String: Int] = [:]
    private var lastAlert: [String: Date] = [:]

    init(threshold: Int = 20, minimumInterval: TimeInterval = 30 * 60) {
        self.threshold = threshold
        self.minimumInterval = minimumInterval
    }

    /// Okumayı kaydeder; uyarı gerekiyorsa `true` döner.
    mutating func shouldAlert(name: String, percent: Int, now: Date) -> Bool {
        defer { lastPercent[name] = percent }
        guard let previous = lastPercent[name], previous > threshold, percent <= threshold else { return false }
        if let last = lastAlert[name], now.timeIntervalSince(last) < minimumInterval { return false }
        lastAlert[name] = now
        return true
    }

    mutating func forget(name: String) { lastPercent[name] = nil }
}

/// Bluetooth cihazı bağlandığında pilini 4 sn, ayrıldığında 3 sn gösterir. Bağlanma/ayrılma
/// `IOBluetooth` olaylarıyla anında yakalanır; olay kaydı yapılamazsa (30 sn) ya da olay vermeyen
/// cihazlar için güvenlik ağı olarak (120 sn) `system_profiler` okumaları karşılaştırılır.
@MainActor
final class LiveActivityDevicesSource: LiveActivitySource {
    static let transientDuration: TimeInterval = 4
    static let disconnectDuration: TimeInterval = 3
    static let lowBatteryDuration: TimeInterval = 5

    struct Device: Equatable {
        var name: String
        var percent: Int
        var left: Int?
        var right: Int?
        var caseLevel: Int?

        init(name: String, percent: Int, left: Int? = nil, right: Int? = nil, caseLevel: Int? = nil) {
            self.name = name
            self.percent = percent
            self.left = left
            self.right = right
            self.caseLevel = caseLevel
        }

        /// "Sol %L · Sağ %R · Kutu %C" — yalnızca bilinen parçalar.
        var detailLine: String? {
            var parts: [String] = []
            if let left { parts.append(L10n.tr("Sol %\(left)")) }
            if let right { parts.append(L10n.tr("Sağ %\(right)")) }
            if let caseLevel { parts.append(L10n.tr("Kutu %\(caseLevel)")) }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    private let center: LiveActivityCenter
    private let read: @Sendable () async -> [Device]?
    private let observer: (any BluetoothConnectionObserving)?
    private let pollInterval: Duration
    private let fallbackPollInterval: Duration
    private let connectDelay: Duration
    private var task: Task<Void, Never>?
    private var connectTasks: [String: Task<Void, Never>] = [:]
    private var known: Set<String>?
    private var lowBattery: LowBatteryAlertPolicy
    private(set) var usesEvents = false

    init(
        center: LiveActivityCenter,
        pollInterval: Duration = .seconds(120),
        fallbackPollInterval: Duration = .seconds(30),
        connectDelay: Duration = .milliseconds(1500),
        observer: (any BluetoothConnectionObserving)? = nil,
        lowBattery: LowBatteryAlertPolicy = LowBatteryAlertPolicy(),
        read: @escaping @Sendable () async -> [Device]? = LiveActivityDevicesSource.readSystemDevices
    ) {
        self.center = center
        self.pollInterval = pollInterval
        self.fallbackPollInterval = fallbackPollInterval
        self.connectDelay = connectDelay
        self.observer = observer
        self.lowBattery = lowBattery
        self.read = read
    }

    /// Önceki okumada bulunmayan cihazlar; `previous == nil` ise temel okumadır, bildirim yok.
    static func newlyConnected(previous: Set<String>?, current: [Device]) -> [Device] {
        guard let previous else { return [] }
        return current.filter { !previous.contains($0.name) }
    }

    static func symbol(forName name: String) -> String {
        switch DeviceBatteriesCapability.kind(forName: name) {
        case "headphones": return "headphones"
        case "keyboard": return "keyboard.fill"
        case "trackpad": return "rectangle.and.hand.point.up.left.filled"
        case "mouse": return "computermouse.fill"
        case "watch": return "applewatch"
        case "phone": return "iphone"
        default: return "dot.radiowaves.left.and.right"
        }
    }

    static func activity(for device: Device, now: Date) -> LiveActivity {
        if HeadphoneConnection.isHeadphone(name: device.name) {
            return HeadphoneConnection.activity(for: device, now: now)
        }
        var label = L10n.tr("\(device.name) bağlandı, pil yüzde \(device.percent)")
        if let detail = device.detailLine { label += ", " + detail }
        return LiveActivity(
            id: "devices.\(device.name)",
            kind: .devices,
            priority: 40,
            leading: .symbol(symbol(forName: device.name)),
            trailing: .ring(progress: Double(device.percent) / 100, label: "%\(device.percent)"),
            tint: device.percent <= 20 ? .orange : .green,
            accessibilityLabel: label,
            expiresAt: now.addingTimeInterval(transientDuration),
            detailLines: device.detailLine.map { [$0] } ?? []
        )
    }

    /// Pil bilgisi okunamayan (ya da pili olmayan) cihazın bağlanma hapı.
    static func connectedWithoutBattery(name: String, now: Date) -> LiveActivity {
        if HeadphoneConnection.isHeadphone(name: name) {
            return HeadphoneConnection.activityWithoutBattery(name: name, now: now)
        }
        return LiveActivity(
            id: "devices.\(name)",
            kind: .devices,
            priority: 40,
            leading: .symbol(symbol(forName: name)),
            trailing: .symbol("checkmark.circle.fill"),
            tint: .green,
            accessibilityLabel: L10n.tr("\(name) bağlandı"),
            expiresAt: now.addingTimeInterval(transientDuration)
        )
    }

    static func disconnectedActivity(name: String, now: Date) -> LiveActivity {
        LiveActivity(
            id: "devices.\(name)",
            kind: .devices,
            priority: 40,
            leading: .symbol(symbol(forName: name)),
            trailing: .text(L10n.tr("ayrıldı")),
            tint: .secondary,
            accessibilityLabel: L10n.tr("\(name) ayrıldı"),
            expiresAt: now.addingTimeInterval(disconnectDuration),
            detailLines: [L10n.tr("\(name) ayrıldı")]
        )
    }

    static func lowBatteryActivity(for device: Device, now: Date) -> LiveActivity {
        LiveActivity(
            id: "devices.low.\(device.name)",
            kind: .devices,
            priority: 45,
            leading: .symbol(symbol(forName: device.name)),
            trailing: .ring(progress: Double(device.percent) / 100, label: "%\(device.percent)"),
            tint: .orange,
            accessibilityLabel: L10n.tr("\(device.name) pili düşük %\(device.percent)"),
            expiresAt: now.addingTimeInterval(lowBatteryDuration),
            detailLines: [L10n.tr("\(device.name) pili düşük %\(device.percent)")]
        )
    }

    func start() {
        guard task == nil else { return }
        known = nil
        if let observer {
            observer.onEvent = { [weak self] event in self?.handle(event) }
            usesEvents = observer.start()
        }
        let interval = usesEvents ? pollInterval : fallbackPollInterval
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let devices = await self.read()
                guard !Task.isCancelled else { return }
                if let devices { self.ingest(devices, now: Date()) }
                try? await Task.sleepWhileActive(for: interval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        for pending in connectTasks.values { pending.cancel() }
        connectTasks.removeAll()
        observer?.stop()
        observer?.onEvent = nil
        usesEvents = false
        known = nil
        center.endAll(kind: .devices)
    }

    func handle(_ event: BluetoothConnectionEvent) {
        connectTasks[event.name]?.cancel()
        connectTasks[event.name] = nil
        if event.connected {
            connectTasks[event.name] = Task { @MainActor [weak self] in
                await self?.handleConnect(name: event.name)
            }
        } else {
            known?.remove(event.name)
            lowBattery.forget(name: event.name)
            center.post(Self.disconnectedActivity(name: event.name, now: Date()))
        }
    }

    /// Bağlantıdan sonra pil değerleri biraz geç gelir: kısa bekle, TEK okuma yap, hapı göster.
    func handleConnect(name: String) async {
        try? await Task.sleep(for: connectDelay)
        guard !Task.isCancelled else { return }
        let devices = await read()
        guard !Task.isCancelled else { return }
        let now = Date()
        // Baseline yoklama bitmeden bağlanma olayı taban çizgisini OLUŞTURMAZ; yoksa ilk yoklama
        // zaten bağlı olan tüm cihazları "yeni" sayar. Taban çizgisini ilk yoklama kurar.
        if known != nil { known?.insert(name) }
        for device in devices ?? [] {
            let alert = lowBattery.shouldAlert(name: device.name, percent: device.percent, now: now)
            if device.name == name {
                center.post(Self.activity(for: device, now: now))
            } else if alert {
                center.post(Self.lowBatteryActivity(for: device, now: now))
            }
        }
        if devices?.contains(where: { $0.name == name }) != true {
            center.post(Self.connectedWithoutBattery(name: name, now: now))
        }
    }

    /// Yoklama okuması: yeni cihazlara bağlanma hapı, pil düşüşlerine uyarı.
    func ingest(_ devices: [Device], now: Date) {
        let fresh = Set(Self.newlyConnected(previous: known, current: devices).map(\.name))
        for device in devices {
            let alert = lowBattery.shouldAlert(name: device.name, percent: device.percent, now: now)
            if fresh.contains(device.name) {
                center.post(Self.activity(for: device, now: now))
            } else if alert {
                center.post(Self.lowBatteryActivity(for: device, now: now))
            }
        }
        known = Set(devices.map(\.name))
    }

    nonisolated static func readSystemDevices() async -> [Device]? {
        guard let batteries = await DeviceBatteriesCapability().latestDeviceBatteries() else { return nil }
        return HeadphoneConnection.devices(from: batteries)
    }
}
