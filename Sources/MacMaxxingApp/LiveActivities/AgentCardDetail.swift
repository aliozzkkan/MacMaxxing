import MacMaxxingCore
import SwiftUI

/// Genişleyen ajan kartındaki tek adım satırı: kullanıcının okuyacağı cümle ve sayılar.
struct AgentCardRow: Equatable, Sendable {
    var tool: String
    var target: String?
    var added: Int
    var removed: Int
    var at: Date?
    /// Satırda gösterilen cümle ("Cart.swift düzenleniyor", "Testler çalıştırılıyor").
    var title: String
    /// Art arda aynı cümleyle birleşen adım sayısı.
    var count = 1

    init(tool: String, target: String?, added: Int = 0, removed: Int = 0, at: Date? = nil, title: String? = nil, count: Int = 1) {
        self.tool = tool
        self.target = target
        self.added = added
        self.removed = removed
        self.at = at
        self.title = title ?? [tool, target].compactMap { $0 }.joined(separator: " ")
        self.count = count
    }

    init(_ step: AgentStep, showNotes: Bool = true) {
        self.init(tool: step.tool, target: step.target, added: step.added, removed: step.removed, at: step.at,
                  title: AgentNarration.sentence(step, showNotes: showNotes))
    }

    /// Art arda aynı cümleyi taşıyan satırları birleştirir (sayılar toplanır, en yeni zaman kalır).
    static func merged(_ rows: [AgentCardRow]) -> [AgentCardRow] {
        var result: [AgentCardRow] = []
        for row in rows {
            if var last = result.last, last.title == row.title {
                last.count += row.count
                last.added += row.added
                last.removed += row.removed
                last.at = [last.at, row.at].compactMap { $0 }.max()
                result[result.count - 1] = last
            } else {
                result.append(row)
            }
        }
        return result
    }
}

/// Çentikten onay beklenen tek istek özeti. Komutun yalnızca ilk sözcüğü ya da dosya adı taşınır.
struct AgentApprovalPrompt: Equatable, Sendable {
    var id: String
    var tool: String
    var target: String?
    /// Sırada bekleyen diğer isteklerin sayısı.
    var queued = 0
}

/// Genişleyen kartın verisi; saf değer.
struct AgentCardDetail: Equatable, Sendable {
    static let maximumRows = 4

    var providerName: String
    var project: String?
    var startedAt: Date?
    var added = 0
    var removed = 0
    /// En yeni adımlar dışındaki son adımlar, yeniden eskiye, birleştirilmiş.
    var rows: [AgentCardRow] = []
    var approval: AgentApprovalPrompt?
    /// Ajanın şu anda ne yaptığını söyleyen cümle.
    var headline: String?
    /// Görev listesi varsa ilerleme.
    var plan: AgentPlan?
    /// "2 dosya değişti · 4 komut" gibi kısa özet.
    var summary: String?
    var provider: AgentProvider?
    /// Düğmenin geçeceği uygulama.
    var host: AgentHost?
}

/// Kart metinlerinin biçimleri; saf.
enum AgentCardFormat {
    /// Araç adına uygun SF Symbol.
    static func symbol(forTool tool: String) -> String {
        switch tool {
        case "Read": return "doc.text"
        case "Edit", "MultiEdit", "NotebookEdit": return "pencil"
        case "Write": return "square.and.pencil"
        case "Bash": return "terminal"
        case "Grep", "Glob": return "magnifyingglass"
        case "Delete": return "trash"
        case "WebFetch", "WebSearch": return "globe"
        default: return "wrench.and.screwdriver"
        }
    }

    /// İlk adımdan bu yana geçen süre: 0:42, 12:05, 1:02:03.
    static func elapsed(since start: Date?, now: Date) -> String? {
        guard let start else { return nil }
        return LiveActivityFormat.countdown(max(0, now.timeIntervalSince(start)).rounded(.down))
    }

    /// Kısa göreli zaman: "şimdi", "12 sn", "3 dk", "2 sa".
    static func relative(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 5 { return L10n.tr("şimdi") }
        if seconds < 60 { return L10n.tr("\(seconds) sn") }
        if seconds < 3_600 { return L10n.tr("\(seconds / 60) dk") }
        return L10n.tr("\(seconds / 3_600) sa")
    }

    static func counts(added: Int, removed: Int) -> String { "+\(added) \u{2212}\(removed)" }
}

/// `+N −M`: yeşil / kırmızı, sabit genişlikli rakamlar. İsteğe bağlı öneki gri yazar.
struct AgentChangeCountsText: View {
    let added: Int
    let removed: Int
    var prefix: String?
    var size: CGFloat = 11

    private static let green = Color(red: 0.36, green: 0.86, blue: 0.46)
    private static let red = Color(red: 1.0, green: 0.42, blue: 0.40)

    var body: some View {
        HStack(spacing: 3) {
            if let prefix {
                Text(prefix).foregroundStyle(.white.opacity(0.6))
            }
            Text("+\(added)").foregroundStyle(Self.green)
            Text("\u{2212}\(removed)").foregroundStyle(Self.red)
        }
        .font(.system(size: size, weight: .semibold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("\(added) satır eklendi, \(removed) satır silindi"))
    }
}
