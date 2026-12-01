import Foundation
import MacMaxxingCore

/// Hızlı ayarlar karosundaki anahtarlar.
enum QuickSettingKind: String, CaseIterable, Sendable {
    case wifi, bluetooth, darkMode, focus
}

/// Karanlık Mod değiştirme sonucu (AppleScript / Otomasyon izni).
enum DarkModeToggleResult: Equatable, Sendable {
    case changed(isDark: Bool)
    case permissionDenied
    case failed
}

/// Sistem çağrılarının tamamı bu protokolün arkasındadır; görünüm ve mantık sahteyle test edilir.
@MainActor
protocol QuickSettingsService: AnyObject {
    /// Wi-Fi açık mı; arayüz yoksa nil.
    func wifiPower() -> Bool?
    @discardableResult func setWifiPower(_ on: Bool) -> Bool

    /// Özel Bluetooth güç sembolleri bulunabildi mi (bulunamazsa düğme devre dışı kalır).
    var bluetoothControllable: Bool { get }
    func bluetoothPower() -> Bool?
    @discardableResult func setBluetoothPower(_ on: Bool) -> Bool

    func isDarkMode() -> Bool
    /// Karanlık Modu arka planda değiştirir; sonuç ana iş parçacığında döner.
    func toggleDarkMode(completion: @escaping @MainActor (DarkModeToggleResult) -> Void)
    func openAutomationSettings()

    /// Okunabiliyorsa geçerli Odak durumu; okunamıyorsa nil.
    func focusStatus() -> FocusStatus?
    func openFocusSettings()
}

/// Karodaki düğmelerin anlık durumu.
struct QuickSettingsState: Equatable, Sendable {
    var wifi: Bool?
    var bluetooth: Bool?
    var bluetoothControllable = true
    var darkMode = false
    var focus: FocusStatus?
}

/// Durumu tutar ve düğme dokunuşlarını servise yönlendirir. Yoklama yapmaz: görünürken
/// `refresh()` çağrılır, her dokunuştan sonra da yeniden okunur.
@MainActor
final class QuickSettingsModel: ObservableObject {
    @Published private(set) var state = QuickSettingsState()
    /// Son dokunuşun kısa açıklaması (ör. izin reddedildi); karoda ipucu olarak gösterilir.
    @Published private(set) var notice: String?

    private let service: any QuickSettingsService
    /// Bluetooth güç değişikliği eşzamansızdır: istenen değer okunana dek (sınırlı süre) beklenir;
    /// bu sürede karo istenen durumu gösterir ve yeni dokunuşlar yok sayılır.
    private var pendingBluetooth: Bool?
    private var bluetoothSettleTask: Task<Void, Never>?
    private static let bluetoothSettleDelays: [UInt64] = [500_000_000, 1_000_000_000]

    init(service: any QuickSettingsService) {
        self.service = service
        refresh()
    }

    func refresh() {
        state = QuickSettingsState(
            wifi: service.wifiPower(),
            bluetooth: service.bluetoothControllable ? service.bluetoothPower() : nil,
            bluetoothControllable: service.bluetoothControllable,
            darkMode: service.isDarkMode(),
            focus: service.focusStatus()
        )
        if let pending = pendingBluetooth, state.bluetooth != nil {
            if state.bluetooth == pending {
                pendingBluetooth = nil
            } else {
                state.bluetooth = pending
            }
        }
    }

    /// Güç değişimi tamamlanana dek 0,5 sn ve 1,5 sn'de yeniden okur; sonra bekleyen durumu bırakır.
    private func settleBluetooth() {
        bluetoothSettleTask?.cancel()
        bluetoothSettleTask = Task { @MainActor [weak self] in
            for delay in Self.bluetoothSettleDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled, let self else { return }
                self.refresh()
                if self.pendingBluetooth == nil { return }
            }
            guard !Task.isCancelled, let self else { return }
            self.pendingBluetooth = nil
            self.refresh()
        }
    }

    func isEnabled(_ kind: QuickSettingKind) -> Bool {
        switch kind {
        case .wifi: return state.wifi != nil
        case .bluetooth: return state.bluetoothControllable && state.bluetooth != nil
        case .darkMode, .focus: return true
        }
    }

    func isOn(_ kind: QuickSettingKind) -> Bool {
        switch kind {
        case .wifi: return state.wifi ?? false
        case .bluetooth: return state.bluetooth ?? false
        case .darkMode: return state.darkMode
        case .focus: return state.focus?.isActive ?? false
        }
    }

    func tap(_ kind: QuickSettingKind) {
        notice = nil
        switch kind {
        case .wifi:
            guard let current = state.wifi else { return }
            if !service.setWifiPower(!current) { notice = L10n.tr("Wi-Fi değiştirilemedi") }
            refresh()
        case .bluetooth:
            guard state.bluetoothControllable, let current = state.bluetooth, pendingBluetooth == nil else { return }
            if service.setBluetoothPower(!current) {
                pendingBluetooth = !current
                refresh()
                if pendingBluetooth != nil { settleBluetooth() }
            } else {
                notice = L10n.tr("Bluetooth değiştirilemedi")
                refresh()
            }
        case .darkMode:
            service.toggleDarkMode { [weak self] result in self?.finishDarkMode(result) }
        case .focus:
            service.openFocusSettings()
        }
    }

    private func finishDarkMode(_ result: DarkModeToggleResult) {
        switch result {
        case .changed(let isDark):
            state.darkMode = isDark
        case .permissionDenied:
            notice = L10n.tr("Otomasyon izni gerekli")
            service.openAutomationSettings()
        case .failed:
            notice = L10n.tr("Karanlık Mod değiştirilemedi")
        }
    }
}

/// Düğme metinleri ve ipuçları; görünümden ayrı tutulur ki test edilebilsin.
enum QuickSettingsLabels {
    static func title(_ kind: QuickSettingKind) -> String {
        switch kind {
        case .wifi: return L10n.tr("Wi-Fi")
        case .bluetooth: return L10n.tr("Bluetooth")
        case .darkMode: return L10n.tr("Karanlık Mod")
        case .focus: return L10n.tr("Odak")
        }
    }

    static func symbol(_ kind: QuickSettingKind, on: Bool) -> String {
        switch kind {
        case .wifi: return on ? "wifi" : "wifi.slash"
        case .bluetooth: return "dot.radiowaves.left.and.right"
        case .darkMode: return on ? "moon.fill" : "sun.max.fill"
        case .focus: return on ? "moon.circle.fill" : "moon.circle"
        }
    }

    /// Odak düğmesi durumu dürüstçe söyler: okunamıyorsa durum yazılmaz.
    static func subtitle(_ kind: QuickSettingKind, state: QuickSettingsState) -> String? {
        switch kind {
        case .focus:
            guard let focus = state.focus else { return L10n.tr("Ayarları aç") }
            return focus.isActive ? (focus.name ?? L10n.tr("Açık")) : L10n.tr("Kapalı")
        case .wifi: return state.wifi.map { $0 ? L10n.tr("Açık") : L10n.tr("Kapalı") }
        case .bluetooth:
            guard state.bluetoothControllable else { return L10n.tr("Kullanılamıyor") }
            return state.bluetooth.map { $0 ? L10n.tr("Açık") : L10n.tr("Kapalı") }
        case .darkMode: return state.darkMode ? L10n.tr("Açık") : L10n.tr("Kapalı")
        }
    }

    static func help(_ kind: QuickSettingKind, state: QuickSettingsState) -> String {
        switch kind {
        case .wifi where state.wifi == nil: return L10n.tr("Wi-Fi arayüzü bulunamadı")
        case .bluetooth where !state.bluetoothControllable:
            return L10n.tr("Bu macOS sürümünde Bluetooth buradan değiştirilemiyor")
        case .focus: return L10n.tr("Odak ayarlarını aç (macOS Odak'ı uygulamalardan açıp kapatmaya izin vermez)")
        default: return title(kind)
        }
    }
}
