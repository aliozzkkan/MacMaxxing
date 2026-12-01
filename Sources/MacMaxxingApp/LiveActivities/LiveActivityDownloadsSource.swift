import Foundation
import MacMaxxingCore
import SwiftUI

/// Video İndirici ilerlemesi. Olay güdümlüdür: durum `LiveActivitySources.downloadChanged` ile
/// gelir, kendi zamanlayıcısı yoktur. Bitiş/hata hapı 4 sn sonra merkezin süre dolumuyla kalkar.
@MainActor
final class LiveActivityDownloadsSource: LiveActivitySource {
    static let activityID = "downloads.video"
    static let priority = 25
    static let terminalLifetime: TimeInterval = 4

    struct State: Equatable {
        var phase: VideoDownloadPhase = .idle
        var progress: Double = 0
        var title: String?
    }

    private let center: LiveActivityCenter
    private let state: () -> State
    private let now: () -> Date
    private var terminalPhase: VideoDownloadPhase?
    private var terminalExpiry: Date?

    init(center: LiveActivityCenter, state: @escaping () -> State, now: @escaping () -> Date = Date.init) {
        self.center = center
        self.state = state
        self.now = now
    }

    func start() { refresh() }

    func stop() {
        terminalPhase = nil
        terminalExpiry = nil
        center.end(id: Self.activityID)
    }

    func refresh() {
        let current = state()
        let date = now()
        switch current.phase {
        case .completed, .failed:
            // Aynı sonuç için süre uzatılmaz; yeni bir sonuç yeni 4 sn başlatır.
            if terminalPhase != current.phase {
                terminalPhase = current.phase
                terminalExpiry = date.addingTimeInterval(Self.terminalLifetime)
            }
        default:
            terminalPhase = nil
            terminalExpiry = nil
        }
        if let expiry = terminalExpiry, expiry <= date {
            center.end(id: Self.activityID)
            return
        }
        guard let activity = Self.activity(for: current, expiresAt: terminalExpiry) else {
            center.end(id: Self.activityID)
            return
        }
        center.post(activity)
    }

    static func activity(for state: State, expiresAt: Date?) -> LiveActivity? {
        let details = state.title.flatMap { $0.isEmpty ? nil : [$0] } ?? []
        switch state.phase {
        case .idle:
            return nil
        case .preparing, .downloading:
            let progress = min(max(state.progress, 0), 1)
            let label: String? = state.phase == .downloading ? "%\(Int((progress * 100).rounded()))" : nil
            return LiveActivity(
                id: activityID, kind: .downloads, priority: priority,
                leading: .symbol("arrow.down.circle"),
                trailing: .ring(progress: progress, label: label),
                tint: nil,
                accessibilityLabel: label.map { L10n.tr("Video indiriliyor") + " " + $0 } ?? L10n.tr("İndirme hazırlanıyor"),
                expiresAt: nil, detailLines: details
            )
        case .completed:
            return LiveActivity(
                id: activityID, kind: .downloads, priority: priority,
                leading: .symbol("checkmark.circle.fill"), trailing: .symbol("checkmark"),
                tint: .green, accessibilityLabel: L10n.tr("Video indirildi"),
                expiresAt: expiresAt, detailLines: details
            )
        case .failed:
            return LiveActivity(
                id: activityID, kind: .downloads, priority: priority,
                leading: .symbol("exclamationmark.triangle"), trailing: .text(L10n.tr("Hata")),
                tint: .orange, accessibilityLabel: L10n.tr("Video indirilemedi"),
                expiresAt: expiresAt, detailLines: details
            )
        }
    }
}
