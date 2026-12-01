import Foundation
import MacMaxxingCore

enum HistoryAdmissionFailure: LocalizedError {
    case historyLimit
    case pendingLimit
    case pendingOperations

    var errorDescription: String? {
        switch self {
        case .historyLimit:
            L10n.tr("Pano geçmişinin boyut sınırına ulaşıldı. Daha küçük bir içerik kopyalayın veya gereksiz sabitlenmiş kayıtları silin.")
        case .pendingLimit:
            L10n.tr("Bekleyen pano kayıtlarının sınırına ulaşıldı. Geçmiş kaydedildikten sonra yeniden kopyalayabilirsiniz.")
        case .pendingOperations:
            L10n.tr("Bekleyen geçmiş işlemlerinin sınırına ulaşıldı. İşlemler tamamlandıktan sonra yeniden deneyin.")
        }
    }
}

/// The UI and disk worker use the writer's exact JSON budget, including image
/// base64 and the shared screenshot section. A failed admission is atomic.
enum HistoryAdmissionPolicy {
    static func encodedSize(of data: PersistedHistoryData, knownCosts: [String: Int], maximumBytes: Int) throws -> Int {
        let budget = try documentBudget(data.clipboardEntries, screenshots: data.screenshots, knownCosts: knownCosts)
        guard budget.bytes <= maximumBytes else { throw HistoryAdmissionFailure.historyLimit }
        return budget.bytes
    }

    static func fittingClipboard(_ entries: [PersistedClipboardEntry],
                                 screenshots: [ScreenshotHistoryItem],
                                 incoming: PersistedClipboardEntry, pins: Set<String>,
                                 orderedByCopyTime: Bool, maximumBytes: Int,
                                 knownCosts: [String: Int] = [:]) throws -> [PersistedClipboardEntry] {
        var result = entries
        var (bytes, costs) = try documentBudget(entries, screenshots: screenshots, knownCosts: knownCosts)
        let removable = entries.enumerated().filter {
            $0.element.item.id != incoming.item.id
                && !pins.contains($0.element.item.deduplicationKey)
                && (!orderedByCopyTime || $0.element.item.copiedAt <= incoming.item.copiedAt)
        }.sorted {
            if $0.element.item.copiedAt == $1.element.item.copiedAt { return $0.offset > $1.offset }
            return $0.element.item.copiedAt < $1.element.item.copiedAt
        }
        var index = 0
        while true {
            if bytes <= maximumBytes { return result }
            guard index < removable.count else { throw HistoryAdmissionFailure.historyLimit }
            let id = removable[index].element.item.id
            bytes -= (costs[id] ?? 0) + (result.count > 1 ? 1 : 0)
            result.removeAll { $0.item.id == id }
            index += 1
        }
    }

    private static func documentBudget(_ entries: [PersistedClipboardEntry], screenshots: [ScreenshotHistoryItem],
                                       knownCosts: [String: Int]) throws -> (bytes: Int, costs: [String: Int]) {
        // Count each payload once. Trying the whole document after every
        // removal would repeatedly scan large text histories on the UI actor.
        var bytes = try HistoryEncodingBudget.encodedSize(
            of: .init(clipboardEntries: [], screenshots: screenshots))
        var costs: [String: Int] = [:]
        for entry in entries {
            let cost = try knownCosts[entry.item.id] ?? HistoryEncodingBudget.entryEncodedSize(entry)
            costs[entry.item.id] = cost
            let (next, overflow) = bytes.addingReportingOverflow(cost)
            guard !overflow else { throw HistoryAdmissionFailure.historyLimit }
            bytes = next
        }
        let (total, overflow) = bytes.addingReportingOverflow(max(0, entries.count - 1))
        guard !overflow else { throw HistoryAdmissionFailure.historyLimit }
        return (total, costs)
    }
}
