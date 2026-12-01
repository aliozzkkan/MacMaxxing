import AppKit
import MacMaxxingCore
import SwiftUI

/// Uyanık Tut'un yüzeylerce okunabilen anlık durumu. `AppDelegate` başlatıp durdururken günceller.
@MainActor
final class AwakeStatusStore {
    static let shared = AwakeStatusStore()

    struct State: Equatable, Sendable {
        var isActive = false
        /// `nil` ve etkin: süresiz.
        var endsAt: Date?
    }

    private(set) var state = State()

    func update(isActive: Bool, endsAt: Date?) {
        state = State(isActive: isActive, endsAt: isActive ? endsAt : nil)
    }
}

/// Kilit ekranı satırının gösterdiği içerik: Uyanık Tut ve (okunabiliyorsa) Odak.
struct LockScreenStatus: Equatable, Sendable {
    var awake = AwakeStatusStore.State()
    var focus: FocusStatus?

    /// Uyanık Tut için kısa değer metni: "Kapalı", "Süresiz" ya da bitiş saati.
    func awakeValueText(locale: Locale = L10n.currentLocale) -> String {
        guard awake.isActive else { return L10n.tr("Kapalı") }
        guard let endsAt = awake.endsAt else { return L10n.tr("Süresiz") }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return L10n.tr("Bitiş \(formatter.string(from: endsAt))")
    }

    /// Odak parçası; durum okunamıyorsa `nil` (satır yalnızca Uyanık Tut'u gösterir).
    var focusValueText: String? {
        guard let focus else { return nil }
        guard focus.isActive else { return L10n.tr("Kapalı") }
        return focus.name ?? L10n.tr("Açık")
    }
}
