import Foundation
import MacMaxxingCore
import SwiftUI

// MARK: - Ayarlar

/// Bağlantı ve disk canlı aktivitelerinin olay bazlı anahtarları; hepsi varsayılan açıktır.
struct ConnectivityPreferences {
    enum Key {
        static let wifi = "connectivity.wifi"
        static let offline = "connectivity.offline"
        static let vpn = "connectivity.vpn"
        static let drives = "connectivity.drives"
    }

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func bool(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

    var wifi: Bool {
        get { bool(Key.wifi) }
        nonmutating set { defaults.set(newValue, forKey: Key.wifi) }
    }

    var offline: Bool {
        get { bool(Key.offline) }
        nonmutating set { defaults.set(newValue, forKey: Key.offline) }
    }

    var vpn: Bool {
        get { bool(Key.vpn) }
        nonmutating set { defaults.set(newValue, forKey: Key.vpn) }
    }

    var drives: Bool {
        get { bool(Key.drives) }
        nonmutating set { defaults.set(newValue, forKey: Key.drives) }
    }
}

// MARK: - Çevrimdışı ayrık süzgeci

/// Yol uzun süre `unsatisfied` kalırsa uyarı verir. Saf durum makinesi; zamanlayıcıyı çağıran kurar
/// (tek seferlik bir bekleme, yoklama değil).
struct OfflineTracker: Equatable {
    static let threshold: TimeInterval = 5

    enum Action: Equatable {
        case none
        /// Verilen süre sonra `check` çağrılmalı.
        case scheduleCheck(after: TimeInterval)
        case show
        case hide
    }

    private(set) var unsatisfiedSince: Date?
    private(set) var isShowing = false

    mutating func update(satisfied: Bool, now: Date) -> Action {
        if satisfied {
            unsatisfiedSince = nil
            guard isShowing else { return .none }
            isShowing = false
            return .hide
        }
        guard unsatisfiedSince == nil else { return .none }
        unsatisfiedSince = now
        return .scheduleCheck(after: Self.threshold)
    }

    /// Bekleme dolunca çağrılır; hâlâ bağlantı yoksa ve süre geçtiyse uyarıyı gösterir.
    mutating func check(now: Date) -> Action {
        guard !isShowing, let since = unsatisfiedSince, now.timeIntervalSince(since) >= Self.threshold else { return .none }
        isShowing = true
        return .show
    }
}

// MARK: - VPN

/// Ağ arayüzü anlık görüntüsü: birincil arayüz ve etkin hizmetlerin arayüz adları.
struct NetworkInterfaceSnapshot: Equatable {
    var primary: String?
    var serviceInterfaces: [String] = []

    var hasVPN: Bool {
        VPNTracker.isVPNInterface(primary) || serviceInterfaces.contains { VPNTracker.isVPNInterface($0) }
    }
}

/// VPN bağlanma/ayrılma geçişlerini arayüz anlık görüntülerinden çıkarır.
struct VPNTracker: Equatable {
    enum Transition: Equatable {
        case connected(Date)
        case disconnected(duration: TimeInterval)
    }

    static let prefixes = ["utun", "ipsec", "ppp", "tun", "tap", "wg"]

    static func isVPNInterface(_ name: String?) -> Bool {
        guard let name else { return false }
        return prefixes.contains { name.hasPrefix($0) }
    }

    private(set) var connectedSince: Date?
    private var hasBaseline = false

    /// İlk okuma temeldir: VPN zaten açıksa süre sayılır ama geçiş bildirilmez.
    mutating func update(_ snapshot: NetworkInterfaceSnapshot, now: Date) -> Transition? {
        let active = snapshot.hasVPN
        defer { hasBaseline = true }
        switch (connectedSince, active) {
        case (nil, true):
            connectedSince = now
            return hasBaseline ? .connected(now) : nil
        case let (since?, false):
            connectedSince = nil
            return .disconnected(duration: max(0, now.timeIntervalSince(since)))
        default:
            return nil
        }
    }
}

// MARK: - Wi-Fi

struct WiFiSnapshot: Equatable {
    var isUp: Bool
    var ssid: String?
}

enum WiFiTransition: Equatable {
    case connected(ssid: String?)
    case disconnected
}

enum WiFiTracker {
    /// `previous == nil` temel okumadır; geçiş yoktur.
    static func transition(from previous: WiFiSnapshot?, to current: WiFiSnapshot) -> WiFiTransition? {
        guard let previous else { return nil }
        switch (previous.isUp, current.isUp) {
        case (false, true): return .connected(ssid: current.ssid)
        case (true, false): return .disconnected
        case (true, true):
            return previous.ssid != current.ssid && current.ssid != nil ? .connected(ssid: current.ssid) : nil
        case (false, false): return nil
        }
    }
}

// MARK: - Süre biçimi

enum ConnectivityFormat {
    /// "1 dakikadan az", "12 dk", "2 sa 5 dk", "1 gün 3 sa".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds))
        let minutes = total / 60
        guard minutes > 0 else { return L10n.tr("1 dakikadan az") }
        let days = minutes / 1440
        let hours = (minutes % 1440) / 60
        let mins = minutes % 60
        if days > 0 { return hours > 0 ? L10n.tr("\(days) gün \(hours) sa") : L10n.tr("\(days) gün") }
        if hours > 0 { return mins > 0 ? L10n.tr("\(hours) sa \(mins) dk") : L10n.tr("\(hours) sa") }
        return L10n.tr("\(mins) dk")
    }

    static func capacity(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

// MARK: - Disk

struct DriveInfo: Equatable {
    var name: String
    var path: String
    var capacityBytes: Int64?
    var isRemovable: Bool
    var isEjectable: Bool
    var isInternal: Bool
    var isLocal: Bool = true
}

struct DrivePillContent: Equatable {
    var title: String
    var detail: String?
    /// Çıkar düğmesi (hapa dokunmak diski çıkarır) yalnızca çıkarılabilir diskte görünür.
    var showsEject: Bool
}

enum DrivePillPolicy {
    /// Yalnızca yerel ve harici/çıkarılabilir diskler için; iç disk ve ağ paylaşımları için `nil`.
    static func content(for drive: DriveInfo) -> DrivePillContent? {
        guard drive.isLocal, !drive.isInternal || drive.isRemovable || drive.isEjectable else { return nil }
        return DrivePillContent(
            title: drive.name,
            detail: drive.capacityBytes.map(ConnectivityFormat.capacity),
            showsEject: drive.isRemovable || drive.isEjectable
        )
    }
}

// MARK: - Hap oluşturucular

enum ConnectivityActivityBuilder {
    static let transientDuration: TimeInterval = 3
    static let failureDuration: TimeInterval = 6
    static let driveDuration: TimeInterval = 8

    static let idPrefix = "connectivity."
    static let wifiID = "connectivity.wifi"
    static let offlineID = "connectivity.offline"
    static let vpnEventID = "connectivity.vpn.event"
    static let vpnStatusID = "connectivity.vpn.status"

    static func driveID(_ path: String) -> String { "connectivity.drive.\(path)" }

    static func wifi(_ transition: WiFiTransition, now: Date) -> LiveActivity {
        switch transition {
        case let .connected(ssid):
            let text = ssid.map { L10n.tr("Wi-Fi: \($0)") } ?? L10n.tr("Wi-Fi bağlandı")
            return LiveActivity(
                id: wifiID, kind: .devices, priority: 42, leading: .symbol("wifi"),
                trailing: .text(ssid ?? L10n.tr("Bağlandı")), tint: .green, accessibilityLabel: text,
                expiresAt: now.addingTimeInterval(transientDuration), detailLines: [text])
        case .disconnected:
            return LiveActivity(
                id: wifiID, kind: .devices, priority: 42, leading: .symbol("wifi.slash"),
                trailing: .text(L10n.tr("Ayrıldı")), tint: .secondary, accessibilityLabel: L10n.tr("Wi-Fi bağlantısı kesildi"),
                expiresAt: now.addingTimeInterval(transientDuration), detailLines: [L10n.tr("Wi-Fi bağlantısı kesildi")])
        }
    }

    static func offline() -> LiveActivity {
        LiveActivity(
            id: offlineID, kind: .devices, priority: 55, leading: .symbol("wifi.exclamationmark"),
            trailing: .text(L10n.tr("Çevrimdışı")), tint: .orange, accessibilityLabel: L10n.tr("Çevrimdışı"),
            expiresAt: nil, detailLines: [L10n.tr("İnternet bağlantısı yok")])
    }

    static func vpnEvent(connected: Bool, duration: TimeInterval?, now: Date) -> LiveActivity {
        let text = connected ? L10n.tr("VPN bağlandı") : L10n.tr("VPN ayrıldı")
        var lines = [text]
        if !connected, let duration { lines.append(L10n.tr("Bağlı kalınan süre: \(ConnectivityFormat.duration(duration))")) }
        return LiveActivity(
            id: vpnEventID, kind: .devices, priority: 44,
            leading: .symbol(connected ? "lock.shield.fill" : "lock.open.fill"),
            trailing: .text(connected ? L10n.tr("Bağlandı") : L10n.tr("Ayrıldı")),
            tint: connected ? .green : .secondary, accessibilityLabel: text,
            expiresAt: now.addingTimeInterval(transientDuration), detailLines: lines)
    }

    /// VPN bağlıyken kalıcı, düşük öncelikli hap; kart satırında bağlı kalma süresi görünür.
    static func vpnStatus(since: Date, now: Date) -> LiveActivity {
        let line = L10n.tr("VPN bağlı: \(ConnectivityFormat.duration(now.timeIntervalSince(since)))")
        return LiveActivity(
            id: vpnStatusID, kind: .devices, priority: 12, leading: .symbol("lock.shield.fill"),
            trailing: .symbol("checkmark.circle.fill"), tint: .green, accessibilityLabel: line,
            expiresAt: nil, detailLines: [line])
    }

    static func drive(_ drive: DriveInfo, content: DrivePillContent, now: Date, eject: (@MainActor () -> Void)?) -> LiveActivity {
        var lines = [content.title]
        if let detail = content.detail { lines.append(detail) }
        return LiveActivity(
            id: driveID(drive.path), kind: .devices, priority: 46, leading: .symbol("externaldrive.fill"),
            trailing: content.showsEject ? .text(L10n.tr("Çıkar")) : .text(content.detail ?? L10n.tr("Takıldı")),
            tint: .blue,
            accessibilityLabel: content.showsEject ? L10n.tr("\(content.title) takıldı, çıkarmak için dokunun") : L10n.tr("\(content.title) takıldı"),
            expiresAt: now.addingTimeInterval(content.showsEject ? driveDuration : transientDuration),
            detailLines: lines, tapAction: content.showsEject ? eject : nil)
    }

    static func driveEjected(_ drive: DriveInfo, now: Date) -> LiveActivity {
        LiveActivity(
            id: driveID(drive.path), kind: .devices, priority: 46, leading: .symbol("externaldrive.fill"),
            trailing: .symbol("checkmark.circle.fill"), tint: .green, accessibilityLabel: L10n.tr("Güvenle çıkarıldı"),
            expiresAt: now.addingTimeInterval(transientDuration), detailLines: [L10n.tr("Güvenle çıkarıldı"), drive.name])
    }

    static func driveEjectFailed(_ drive: DriveInfo, message: String, now: Date) -> LiveActivity {
        LiveActivity(
            id: driveID(drive.path), kind: .devices, priority: 48, leading: .symbol("externaldrive.badge.exclamationmark"),
            trailing: .text(L10n.tr("Çıkarılamadı")), tint: .orange, accessibilityLabel: message,
            expiresAt: now.addingTimeInterval(failureDuration), detailLines: [drive.name, message])
    }

    static func driveRemoved(_ drive: DriveInfo, now: Date) -> LiveActivity {
        LiveActivity(
            id: driveID(drive.path), kind: .devices, priority: 46, leading: .symbol("externaldrive.fill"),
            trailing: .text(L10n.tr("Ayrıldı")), tint: .secondary, accessibilityLabel: L10n.tr("\(drive.name) ayrıldı"),
            expiresAt: now.addingTimeInterval(transientDuration), detailLines: [L10n.tr("\(drive.name) ayrıldı")])
    }
}
