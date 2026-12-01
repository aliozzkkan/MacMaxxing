import Foundation
import MacMaxxingCore
import SwiftUI

/// Uyanık Tut (keep-awake) geri sayımı. Olay güdümlüdür: durum `LiveActivitySources.awakeChanged`
/// ile gelir, kendi zamanlayıcısı yoktur. Odak zamanlayıcısının çalışan/duraklayan hapını
/// `FocusTimerService` yayımlar (`focusActivity`); bu kaynak ise servisi dinleyip evre bitince
/// kısa bir geçici duyuru gösterir.
@MainActor
final class LiveActivityTimersSource: LiveActivitySource {
    static let awakeActivityID = "timers.awake"

    private let center: LiveActivityCenter
    private let awakeState: () -> LiveActivitySources.AwakeState
    private let now: () -> Date
    private let focusService: FocusTimerService?
    private var focusToken: UUID?
    private var lastFocus: FocusTimerSnapshot?

    init(
        center: LiveActivityCenter,
        awakeState: @escaping () -> LiveActivitySources.AwakeState,
        focusService: FocusTimerService? = nil,
        now: @escaping () -> Date = Date.init
    ) {
        self.center = center
        self.awakeState = awakeState
        self.focusService = focusService
        self.now = now
    }

    func start() {
        refresh()
        guard let focusService, focusToken == nil else { return }
        let initial = focusService.snapshot()
        lastFocus = initial
        // Etkinlikler kapatılınca `endAll(kind:)` odak hapını da siler; servis yalnızca durum
        // değişince yayımladığı için çalışan oturumun hapını burada yeniden yayımla.
        if let focusActivity = Self.focusActivity(for: initial) {
            center.post(focusActivity)
        }
        focusToken = focusService.addObserver { [weak self] in self?.focusChanged() }
    }

    func stop() {
        center.end(id: Self.awakeActivityID)
        center.end(id: Self.focusTransientID)
        if let focusService, let focusToken { focusService.removeObserver(focusToken) }
        focusToken = nil
        lastFocus = nil
    }

    private func focusChanged() {
        guard let focusService else { return }
        let current = focusService.snapshot()
        let nowDate = now()
        if let previous = lastFocus,
           let transient = Self.phaseEndTransient(previous: previous, current: current, now: nowDate) {
            center.post(transient)
        }
        lastFocus = current
    }

    func refresh() {
        guard let activity = Self.activity(for: awakeState(), now: now()) else {
            center.end(id: Self.awakeActivityID)
            return
        }
        center.post(activity)
    }

    static func activity(for state: LiveActivitySources.AwakeState, now: Date) -> LiveActivity? {
        guard state.isActive else { return nil }
        if let endsAt = state.endsAt, endsAt <= now { return nil }
        return LiveActivity(
            id: awakeActivityID,
            kind: .timers,
            priority: 10,
            leading: .symbol("cup.and.saucer.fill"),
            trailing: state.endsAt.map { .countdown(to: $0) } ?? .symbol("infinity"),
            tint: .orange,
            accessibilityLabel: L10n.tr("Uyanık Tut açık"),
            expiresAt: state.endsAt
        )
    }

    // MARK: Odak zamanlayıcısı

    static let focusTransientID = "timers.focus.phaseEnd"
    static let focusTransientDuration: TimeInterval = 6
    static let focusTransientPriority = 55

    /// Çalışan: evre simgesi + bitişe geri sayım. Duraklayan: kalan süre metin olarak. Boşta: yok.
    static func focusActivity(for snapshot: FocusTimerSnapshot) -> LiveActivity? {
        let trailing: LiveActivityTrailing
        switch snapshot.runState {
        case .idle:
            return nil
        case .running:
            guard let endsAt = snapshot.endsAt else { return nil }
            trailing = .countdown(to: endsAt)
        case .paused:
            trailing = .text(clockText(snapshot.remainingSeconds))
        }
        let phase = snapshot.phase
        let label = L10n.tr("Odak zamanlayıcı") + ": " + phase.title
        return LiveActivity(
            id: FocusTimerService.activityID,
            kind: .timers,
            priority: 15,
            leading: .symbol(phase.activitySymbol),
            trailing: trailing,
            tint: phase.tint,
            accessibilityLabel: label,
            expiresAt: nil
        )
    }

    static func clockText(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let minutes = total / 60
        let rest = total % 60
        let restText = rest < 10 ? "0\(rest)" : "\(rest)"
        return "\(minutes):\(restText)"
    }

    /// Önceki durum çalışıyordu, bitişi geçti ve evre değişti: doğal bitiş. Atlama/sıfırlama
    /// bitiş zamanından önce olduğu için duyuru çıkarmaz.
    static func phaseEndTransient(
        previous: FocusTimerSnapshot, current: FocusTimerSnapshot, now: Date
    ) -> LiveActivity? {
        guard previous.runState == .running, let endedAt = previous.endsAt, endedAt <= now,
              previous.phase != current.phase else { return nil }
        let title: String
        let subtitle: String
        let symbol: String
        if previous.phase == .focus {
            title = L10n.tr("Mola zamanı")
            subtitle = current.runState == .running ? current.phase.title : L10n.tr("Başlatmak için dokun")
            symbol = current.phase.activitySymbol
        } else {
            title = L10n.tr("Mola bitti")
            subtitle = L10n.tr("Odak — devam?")
            symbol = FocusPhase.focus.activitySymbol
        }
        return LiveActivity(
            id: focusTransientID,
            kind: .timers,
            priority: focusTransientPriority,
            leading: .symbol(symbol),
            trailing: .twoLine(title, subtitle),
            tint: current.phase.tint,
            accessibilityLabel: title + ". " + subtitle,
            expiresAt: now.addingTimeInterval(focusTransientDuration)
        )
    }
}
