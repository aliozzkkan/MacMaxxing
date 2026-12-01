import Foundation
import MacMaxxingCore

/// Turns tracker output into live activities. Pure; the feature posts the result.
enum BrowserDownloadActivities {
    static let priority = 24
    static let maxIndividual = 3
    static let terminalLifetime: TimeInterval = 4
    static let aggregateID = "downloads.browser.all"

    static func id(forKey key: String) -> String { "downloads.browser." + key }

    static func activities(active: [BrowserDownloadEntry],
                           finished: [(finished: BrowserDownloadFinished, expiresAt: Date)],
                           now: Date) -> [LiveActivity] {
        var result: [LiveActivity] = []
        if active.count > maxIndividual {
            result.append(aggregate(active))
        } else {
            result.append(contentsOf: active.map(single))
        }
        let live = finished.filter { $0.expiresAt > now }.suffix(maxIndividual)
        result.append(contentsOf: live.map { completed($0.finished, expiresAt: $0.expiresAt) })
        return result
    }

    static func single(_ entry: BrowserDownloadEntry) -> LiveActivity {
        let name = BrowserDownloadScanner.displayName(entry.finalName)
        let trailing: LiveActivityTrailing
        if let progress = entry.progress {
            trailing = .ring(progress: progress, label: "%\(Int((progress * 100).rounded()))")
        } else {
            trailing = .text(ByteCountFormatter.string(fromByteCount: entry.bytes, countStyle: .file))
        }
        return LiveActivity(
            id: id(forKey: entry.key), kind: .downloads, priority: priority,
            leading: .symbol("arrow.down.circle"), trailing: trailing, tint: nil,
            accessibilityLabel: L10n.tr("İndiriliyor") + " " + name,
            expiresAt: nil, detailLines: [name])
    }

    static func aggregate(_ active: [BrowserDownloadEntry]) -> LiveActivity {
        let text = String(format: L10n.tr("%d indirme"), active.count)
        let known = active.compactMap(\.progress)
        let trailing: LiveActivityTrailing
        if known.isEmpty {
            trailing = .text(text)
        } else {
            let average = known.reduce(0, +) / Double(known.count)
            trailing = .ring(progress: average, label: "\(active.count)")
        }
        return LiveActivity(
            id: aggregateID, kind: .downloads, priority: priority,
            leading: .symbol("arrow.down.circle"), trailing: trailing, tint: nil,
            accessibilityLabel: text, expiresAt: nil, detailLines: [text])
    }

    static func completed(_ item: BrowserDownloadFinished, expiresAt: Date) -> LiveActivity {
        LiveActivity(
            id: id(forKey: item.key), kind: .downloads, priority: priority,
            leading: .symbol("checkmark.circle.fill"), trailing: .symbol("checkmark"), tint: .green,
            accessibilityLabel: L10n.tr("İndirildi"), expiresAt: expiresAt,
            detailLines: [BrowserDownloadScanner.displayName(item.finalName)])
    }
}
