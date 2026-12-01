import Foundation
import MacMaxxingCore

/// Preserve the observed pasteboard value. Only its expensive derived metadata,
/// ordering and encoded-byte accounting move off the UI actor.
actor ClipboardContentCaptureWorker {
    enum Source: Sendable { case text(String), files([URL]), captured(ClipboardHistoryStore.Capture) }
    struct Plan: Sendable {
        let state: ClipboardHistoryState
        let payloads: [String: ClipboardHistoryStore.Payload]
        let costs: [String: Int]
        let mutation: HistoryPersistenceCoordinator.PreparedMutation
    }
    private let beforeMetadata: @Sendable () throws -> Void
    private let beforePlan: @Sendable () throws -> Void
    init(beforeMetadata: @escaping @Sendable () throws -> Void = {},
         beforePlan: @escaping @Sendable () throws -> Void = {}) {
        self.beforeMetadata = beforeMetadata; self.beforePlan = beforePlan
    }

    func metadata(_ source: Source) throws -> ClipboardHistoryStore.Capture {
        try Task.checkCancellation()
        try beforeMetadata()
        try Task.checkCancellation()
        switch source {
        case .captured(let capture): return capture
        case .text(let text):
            let collapsed = text.replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "\t", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let title = collapsed.isEmpty ? L10n.tr("Metin")
                : (collapsed.count <= 64 ? collapsed : "\(collapsed.prefix(61))...")
            return .init(kind: .text, title: title, detail: L10n.tr("\(text.count) karakter"),
                         searchText: text, deduplicationKey: "text:\(text)", payload: .text(text))
        case .files(let urls):
            guard let first = urls.first else { throw CocoaError(.fileReadCorruptFile) }
            let title = urls.count > 1 ? L10n.tr("\(first.lastPathComponent) ve \(count: urls.count - 1) dosya daha") : first.lastPathComponent
            let paths = urls.map(\.path)
            return .init(kind: .file, title: title, detail: first.path,
                         searchText: paths.joined(separator: " "),
                         deduplicationKey: "files:\(paths.joined(separator: "\u{1f}"))", payload: .files(urls))
        }
    }

    func plan(_ capture: ClipboardHistoryStore.Capture, state: ClipboardHistoryState,
              payloads: [String: ClipboardHistoryStore.Payload], copiedAt: Date, capacity: Int,
              pins: Set<String>, costs: [String: Int], coordinator: HistoryPersistenceCoordinator) throws -> Plan? {
        try Task.checkCancellation()
        try beforePlan()
        try Task.checkCancellation()
        if state.items.contains(where: { $0.deduplicationKey == capture.deduplicationKey && $0.copiedAt > copiedAt }) { return nil }
        var candidate = state
        let item = candidate.record(kind: capture.kind, title: capture.title, detail: capture.detail,
            searchText: capture.searchText, deduplicationKey: capture.deduplicationKey,
            copiedAt: copiedAt, capacity: capacity, preservingKeys: pins, orderedByCopyTime: true)
        guard candidate.items.contains(where: { $0.id == item.id }),
              let persisted = PersistedClipboardPayload(capture.payload) else { return nil }
        let entry = PersistedClipboardEntry(item: item, payload: persisted)
        var nextPayloads = payloads
        nextPayloads[item.id] = capture.payload
        let entries = candidate.items.compactMap { metadata -> PersistedClipboardEntry? in
            guard let payload = nextPayloads[metadata.id], let persisted = PersistedClipboardPayload(payload) else { return nil }
            return .init(item: metadata, payload: persisted)
        }
        var nextCosts = costs
        nextCosts[item.id] = try HistoryEncodingBudget.entryEncodedSize(entry)
        let retained = try HistoryAdmissionPolicy.fittingClipboard(entries,
            screenshots: coordinator.screenshotBudgetSnapshot, incoming: entry, pins: pins,
            orderedByCopyTime: true, maximumBytes: coordinator.maximumEncodedBytes, knownCosts: nextCosts)
        let ids = Set(retained.map(\.item.id))
        for metadata in candidate.items where !ids.contains(metadata.id) { candidate.delete(id: metadata.id) }
        let mutation = try coordinator.prepareMutation(.recordDelayedClipboard(entry, capacity: capacity, pins: pins))
        try Task.checkCancellation()
        return .init(state: candidate, payloads: nextPayloads.filter { ids.contains($0.key) },
                     costs: nextCosts.filter { ids.contains($0.key) }, mutation: mutation)
    }
}
