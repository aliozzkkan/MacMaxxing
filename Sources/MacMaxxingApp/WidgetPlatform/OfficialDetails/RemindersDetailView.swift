import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Hatırlatıcılar detayı: bugüne kadar tamamlanmamış görevlerin aciliyet
/// dağılımı ve görev listesi.
struct RemindersDetailView: View {
    /// Paketin başlığı ve simgesi (ana makine paket sunumundan verir).
    var title = L10n.tr("Reminders")
    var symbol = "checklist"
    let state: PackageDetailAvailability
    /// Bugüne kadar tamamlanmamış görevler; `dueText` "Bugün", kısa tarih ya da "Tarihsiz" olur.
    let items: [Item]
    let onRequestPermission: (() -> Void)?
    let onClose: () -> Void

    private let accent = Color.orange

    enum Urgency: CaseIterable {
        case overdue
        case today
        case undated

        var title: String {
            switch self {
            case .overdue: return L10n.tr("Gecikmiş")
            case .today: return L10n.tr("Bugün")
            case .undated: return L10n.tr("Tarihsiz")
            }
        }

        var tint: Color {
            switch self {
            case .overdue: return .red
            case .today: return .orange
            case .undated: return .gray
            }
        }

        var icon: String {
            switch self {
            case .overdue: return "exclamationmark.circle"
            case .today: return "circle"
            case .undated: return "circle.dashed"
            }
        }
    }

    struct Item: Identifiable {
        let id: String
        let title: String
        let dueText: String
    }

    struct ReminderTask: Identifiable {
        let id: String
        let title: String
        let dueText: String
        let urgency: Urgency
    }

    private var tasks: [ReminderTask] {
        guard state == .available else { return [] }
        return items.map { ReminderTask(id: $0.id, title: $0.title, dueText: $0.dueText, urgency: Self.urgency(for: $0.dueText)) }
    }

    private func count(_ urgency: Urgency) -> Int {
        tasks.filter { $0.urgency == urgency }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Bugüne kadar tamamlanmamış görevler"),
                statusTitle: state.detailStatusTitle,
                statusIcon: state.detailStatusIcon,
                tint: accent,
                onClose: onClose
            )

            switch state {
            case .needsPermission:
                WidgetDetailStatePanel(
                    icon: "checklist.unchecked",
                    title: L10n.tr("Hatırlatıcı izni gerekiyor"),
                    detail: L10n.tr("İzin verdiğinizde bugünkü ve gecikmiş görevler aciliyetlerine göre burada gruplanır. Veriler bu Mac'ten çıkmaz."),
                    tint: accent,
                    actionTitle: onRequestPermission == nil ? nil : L10n.tr("Hatırlatıcı iznini ver"),
                    actionIcon: "lock.open",
                    action: onRequestPermission
                )
            case .available where !tasks.isEmpty:
                insight
                WidgetDetailTwoColumn(leadingWidth: 250) {
                    distribution
                } trailing: {
                    taskList
                }
            default:
                WidgetDetailStatePanel(
                    icon: "checkmark.circle",
                    title: L10n.tr("Bekleyen görev yok"),
                    detail: L10n.tr("Bugüne kadar tamamlanması gereken bir hatırlatıcı bulunmuyor."),
                    tint: .green
                )
            }
        }
    }

    private var insight: some View {
        let overdue = count(.overdue)
        let today = count(.today)
        return WidgetDetailInsight(
            icon: overdue > 0 ? "exclamationmark.triangle.fill" : "checklist",
            title: overdue > 0 ? L10n.tr("\(count: overdue) görev gecikti") : L10n.tr("Bugün \(count: today) görev bekliyor"),
            detail: tasks.first.map { L10n.tr("Önce ele alınacak: \($0.title)") } ?? "",
            tint: overdue > 0 ? .red : accent,
            metricLabel: L10n.tr("Bekleyen"),
            metricValue: "\(tasks.count)"
        )
    }

    private var distribution: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetDetailSectionTitle(title: L10n.tr("Aciliyet dağılımı"), trailing: L10n.tr("Anlık"))
            WidgetDetailBarChart(
                items: Urgency.allCases.map { urgency in
                    WidgetDetailBarItem(
                        id: urgency.title,
                        title: urgency.title,
                        value: Double(count(urgency)),
                        label: "\(count(urgency))",
                        tint: urgency.tint
                    )
                },
                domain: 0...Double(max(tasks.count, 1)),
                axisValues: [],
                accessibilityLabel: L10n.tr("Görevlerin aciliyet dağılımı")
            )
            .frame(height: 150)
            WidgetDetailFootnote(text: L10n.tr("Görev sayısı; widget listesindeki görevlerle sınırlıdır"))
        }
    }

    private var taskList: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetDetailSectionTitle(title: L10n.tr("Görevler"), trailing: "\(tasks.count)")
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(tasks) { task in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Image(systemName: task.urgency.icon)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(task.urgency.tint.opacity(0.9))
                            Text(verbatim: task.title)
                                .detailFont(size: WidgetDetailStyle.bodySize, weight: .semibold)
                                .lineLimit(2)
                                .foregroundStyle(WidgetInk.fg(0.86))
                            Spacer(minLength: 6)
                            Text(verbatim: task.dueText)
                                .detailFont(size: WidgetDetailStyle.captionSize, weight: .bold)
                                .foregroundStyle(task.urgency.tint.opacity(0.86))
                        }
                        .padding(.vertical, 7)
                        .accessibilityElement(children: .combine)
                        if task.id != tasks.last?.id {
                            Rectangle().fill(WidgetInk.fg(0.065)).frame(height: 1)
                        }
                    }
                }
            }
            .appScrollStyle()
        }
    }

    static func urgency(for dueText: String) -> Urgency {
        if dueText == L10n.tr("Bugün") { return .today }
        if dueText == L10n.tr("Tarihsiz") || dueText.isEmpty { return .undated }
        // Okuyucu yalnızca bugün sonuna kadar vadesi olan görevleri getirir; bugün
        // dışındaki tarihli görevler gecikmiştir.
        return .overdue
    }
}
