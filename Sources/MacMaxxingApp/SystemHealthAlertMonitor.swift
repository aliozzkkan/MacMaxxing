import Foundation
import MacMaxxingCore
import UserNotifications

@MainActor
final class SystemHealthAlertMonitor {
    static let shared = SystemHealthAlertMonitor()
    private var since: [String: Date] = [:]
    private var lastNotification: [String: Date] = [:]
    private var askedPermission = false

    func evaluate(_ snapshot: OfficialWidgetSnapshot, preferences: WidgetPreferences, now: Date = Date()) {
        guard preferences.boolean(ProductivityPreferences.systemHealthAlerts, default: false) else {
            since.removeAll()
            return
        }
        if !askedPermission {
            askedPermission = true
            Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        }

        let rows = Dictionary(uniqueKeysWithValues: snapshot.rows.map { ($0.id, $0) })
        let cpu = rows["cpu"].flatMap { Self.percent($0.value) }
        let memory = rows["memory"].flatMap { Self.percent($0.value) }
        let disk = rows["disk"].flatMap { Self.percent($0.value) }
        check("cpu", active: (cpu ?? 0) >= 90, sustained: 60,
              title: L10n.tr("CPU uzun süredir yoğun"), body: L10n.tr("İşlemci kullanımı %90'ın üzerinde."), now: now)
        check("memory", active: (memory ?? 0) >= 95, sustained: 60,
              title: L10n.tr("Bellek kullanımı yüksek"), body: L10n.tr("Kullanılan bellek %95'in üzerinde."), now: now)
        check("disk", active: (disk ?? 0) >= 90, sustained: 0,
              title: L10n.tr("Disk alanı azalıyor"), body: L10n.tr("Diskin en az %90'ı dolu."), now: now)
        let thermal = ProcessInfo.processInfo.thermalState
        check("thermal", active: thermal == .serious || thermal == .critical, sustained: 30,
              title: L10n.tr("Mac fazla ısınıyor"), body: L10n.tr("Sistem ciddi bir termal durum bildiriyor."), now: now)
    }

    private static func percent(_ value: String) -> Int? {
        Int(value.filter(\.isNumber))
    }

    private func check(_ key: String, active: Bool, sustained: TimeInterval,
                       title: String, body: String, now: Date) {
        guard active else { since.removeValue(forKey: key); return }
        if since[key] == nil { since[key] = now }
        guard now.timeIntervalSince(since[key] ?? now) >= sustained,
              now.timeIntervalSince(lastNotification[key] ?? .distantPast) >= 3600 else { return }
        lastNotification[key] = now
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: "macmaxxing.health.\(key).\(Int(now.timeIntervalSince1970))",
                                            content: content, trigger: nil)
        Task { try? await UNUserNotificationCenter.current().add(request) }
    }
}
