import Foundation
import MacMaxxingCore
import SwiftUI

/// Bekleyen onay isteklerini canlı aktiviteye çevirir ve yanıtları yardımcıya iletir.
/// Yanıtlanmayan istek yardımcının bekleme süresiyle birlikte sona erer ve sessizce düşer
/// (Claude Code normal izin istemini gösterir).
@MainActor
final class AgentApprovalBroker {
    static let activityID = "agents.approval"
    static let priority = 60

    struct Pending {
        var id: String
        var request: AgentApprovalRequest
        var expires: Date
        var reply: AgentApprovalServerReply
    }

    private let center: LiveActivityCenter
    private let timeout: TimeInterval
    private let clock: () -> Date
    private(set) var pending: [Pending] = []
    private var expiryTask: Task<Void, Never>?

    init(center: LiveActivityCenter, timeout: TimeInterval = TimeInterval(AgentApprovalProtocol.helperWaitSeconds), clock: @escaping () -> Date = Date.init) {
        self.center = center
        self.timeout = timeout
        self.clock = clock
    }

    func receive(_ request: AgentApprovalRequest, reply: @escaping AgentApprovalServerReply) {
        pending.append(Pending(id: UUID().uuidString, request: request, expires: clock().addingTimeInterval(timeout), reply: reply))
        publish()
    }

    /// Kartın düğmeleri çağırır. Bilinmeyen kimlik yok sayılır.
    func answer(id: String, allow: Bool) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        let item = pending.remove(at: index)
        item.reply(allow ? .allow : .deny)
        publish()
    }

    /// Süresi dolanları yanıtsız bırakır.
    func expireStale() {
        let now = clock()
        let expired = pending.filter { $0.expires <= now }
        guard !expired.isEmpty else { return }
        pending.removeAll { $0.expires <= now }
        expired.forEach { $0.reply(nil) }
        publish()
    }

    /// Özellik kapanırken hepsi yanıtsız bırakılır.
    func shutdown() {
        let all = pending
        pending = []
        all.forEach { $0.reply(nil) }
        expiryTask?.cancel()
        expiryTask = nil
        center.end(id: Self.activityID)
    }

    private func publish() {
        if let activity = Self.activity(for: pending) { center.post(activity) } else { center.end(id: Self.activityID) }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        guard let next = pending.map(\.expires).min() else { expiryTask = nil; return }
        let delay = max(0, next.timeIntervalSince(clock())) + 0.05
        expiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.expireStale()
        }
    }

    static func activity(for pending: [Pending]) -> LiveActivity? {
        guard let first = pending.first else { return nil }
        let text = [first.request.tool, first.request.target].compactMap { $0 }.joined(separator: " ")
        let name = "Claude"
        return LiveActivity(
            id: activityID,
            kind: .agents,
            priority: priority,
            leading: AIUsageProviderIconAsset.image(for: name).map { .image($0) } ?? .symbol("hand.raised.fill"),
            trailing: .twoLine(L10n.tr("İzin iste"), [first.request.tool, first.request.target].compactMap { $0 }.joined(separator: " ")),
            tint: .orange,
            accessibilityLabel: L10n.tr("\(name) izin istiyor: \(text)"),
            expiresAt: pending.map(\.expires).min(),
            detailLines: pending.prefix(AgentActivityPolicy.maximumCardLines).map {
                [$0.request.tool, $0.request.target].compactMap { $0 }.joined(separator: " ")
            },
            agentDetail: AgentCardDetail(
                providerName: name,
                approval: AgentApprovalPrompt(id: first.id, tool: first.request.tool, target: first.request.target, queued: pending.count - 1),
                provider: .claude
            )
        )
    }
}

typealias AgentApprovalServerReply = @Sendable (AgentApprovalDecision?) -> Void
