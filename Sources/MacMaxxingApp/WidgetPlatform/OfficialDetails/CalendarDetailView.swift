import Charts
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Takvim detayı: bugünkü etkinliklerin gün içindeki dağılımı, sıradaki
/// etkinliğe kalan süre ve etkinlik listesi.
struct CalendarDetailView: View {
    /// Paketin başlığı ve simgesi (ana makine paket sunumundan verir).
    var title = L10n.tr("Calendar")
    var symbol = "calendar"
    let state: PackageDetailAvailability
    /// Bugünün saatli etkinlikleri; `timeText` başlangıç saatidir ("09:30").
    let rows: [Event]
    let now: Date
    let onRequestPermission: (() -> Void)?
    let onClose: () -> Void

    private let accent = Color.orange

    struct Event: Identifiable {
        let id: String
        let title: String
        let timeText: String
        let minuteOfDay: Int?

        init(id: String, title: String, timeText: String) {
            self.id = id
            self.title = title
            self.timeText = timeText
            self.minuteOfDay = CalendarDetailView.minuteOfDay(timeText)
        }
    }

    private var events: [Event] {
        state == .available ? rows : []
    }

    private var nowMinute: Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: now)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    private var nextEvent: Event? {
        events.first { ($0.minuteOfDay ?? -1) >= nowMinute }
    }

    private var hourDomain: ClosedRange<Double> {
        let hours = events.compactMap(\.minuteOfDay).map { Double($0) / 60 } + [Double(nowMinute) / 60]
        let lower = min(8, (hours.min() ?? 8).rounded(.down))
        let upper = max(20, (hours.max() ?? 20).rounded(.up) + 1)
        return max(0, lower)...min(24, upper)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: now.formatted(Date.FormatStyle().weekday(.wide).day().month(.wide).locale(L10n.currentLocale)),
                statusTitle: state.detailStatusTitle,
                statusIcon: state.detailStatusIcon,
                tint: accent,
                onClose: onClose
            )

            switch state {
            case .needsPermission:
                WidgetDetailStatePanel(
                    icon: "calendar.badge.exclamationmark",
                    title: L10n.tr("Takvim izni gerekiyor"),
                    detail: L10n.tr("İzin verdiğinizde bugünkü etkinlikler, başlangıç saatleri ve sıradaki etkinliğe kalan süre burada görünür. Veriler bu Mac'ten çıkmaz."),
                    tint: accent,
                    actionTitle: onRequestPermission == nil ? nil : L10n.tr("Takvim iznini ver"),
                    actionIcon: "lock.open",
                    action: onRequestPermission
                )
            case .available where !events.isEmpty:
                insight
                WidgetDetailTwoColumn(leadingWidth: 270) {
                    dayChart
                } trailing: {
                    eventList
                }
            default:
                WidgetDetailStatePanel(
                    icon: "calendar",
                    title: L10n.tr("Bugün etkinlik yok"),
                    detail: L10n.tr("Takviminiz bugün için saatli bir etkinlik göstermiyor. Tüm gün etkinlikleri bu görünümde listelenmez."),
                    tint: accent
                )
            }
        }
    }

    private var insight: some View {
        let remaining = nextEvent.flatMap { event in event.minuteOfDay.map { $0 - nowMinute } }
        return WidgetDetailInsight(
            icon: nextEvent == nil ? "checkmark.circle.fill" : "calendar.badge.clock",
            title: nextEvent.map { L10n.tr("Sıradaki: \($0.title)") } ?? L10n.tr("Bugünün etkinlikleri başladı"),
            detail: nextEvent.map { L10n.tr("\($0.timeText) başlıyor · bugün \(count: events.count) etkinlik") }
                ?? L10n.tr("Listelenen \(count: events.count) etkinliğin başlangıç saati geçti."),
            tint: accent,
            metricLabel: remaining == nil ? L10n.tr("Toplam") : L10n.tr("Başlamasına"),
            metricValue: remaining.map(Self.durationText) ?? "\(events.count)"
        )
    }

    private var dayChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetDetailSectionTitle(title: L10n.tr("Günün akışı"), trailing: L10n.tr("Başlangıç"))

            Chart {
                ForEach(events) { event in
                    if let minute = event.minuteOfDay {
                        RuleMark(x: .value(L10n.tr("Saat"), Double(minute) / 60))
                            .foregroundStyle(minute < nowMinute ? AnyShapeStyle(WidgetInk.fg(0.28)) : AnyShapeStyle(accent.gradient))
                            .lineStyle(StrokeStyle(lineWidth: 3, lineCap: .round))
                            .annotation(position: .top, spacing: 3) {
                                Text(verbatim: event.timeText)
                                    .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
                                    .monospacedDigit()
                                    .foregroundStyle(WidgetInk.fg(minute < nowMinute ? 0.4 : 0.8))
                            }
                    }
                }
                RuleMark(x: .value(L10n.tr("Şimdi"), Double(nowMinute) / 60))
                    .foregroundStyle(WidgetInk.fg(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .bottom, spacing: 3) {
                        Text(verbatim: L10n.tr("Şimdi"))
                            .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.6))
                    }
            }
            .chartXScale(domain: hourDomain)
            .chartXAxis {
                AxisMarks(values: .stride(by: 4)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7, dash: [2, 4]))
                        .foregroundStyle(WidgetInk.fg(0.07))
                    AxisValueLabel {
                        if let hour = value.as(Double.self) {
                            Text(verbatim: String(format: "%02d:00", Int(hour)))
                                .detailFont(size: WidgetDetailStyle.microSize, weight: .semibold)
                                .foregroundStyle(WidgetInk.fg(0.34))
                        }
                    }
                }
            }
            .chartYAxis(.hidden)
            // Üstteki saat etiketleri bölüm başlığıyla çakışmasın.
            .padding(.top, 16)
            .frame(height: 150)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.tr("Bugünkü etkinliklerin başlangıç saatleri"))
            .accessibilityValue(events.map { "\($0.title) \($0.timeText)" }.joined(separator: ", "))

            WidgetDetailFootnote(text: L10n.tr("Her çizgi bir etkinliğin başlangıç saatidir; tüm gün etkinlikleri hariç"))
        }
    }

    private var eventList: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetDetailSectionTitle(title: L10n.tr("Bugünkü etkinlikler"), trailing: "\(events.count)")
            WidgetDetailMeasurementList(items: events.map { event in
                let delta = event.minuteOfDay.map { $0 - nowMinute }
                return WidgetDetailMeasurement(
                    id: event.id,
                    title: event.title,
                    value: event.timeText,
                    detail: delta.map { $0 >= 0 ? L10n.tr("\(Self.durationText($0)) sonra") : L10n.tr("Başladı") },
                    tint: (delta ?? 0) >= 0 ? accent : nil
                )
            })
        }
    }

    static func minuteOfDay(_ text: String) -> Int? {
        guard let match = text.firstMatch(of: /(\d{1,2})[:.](\d{2})/),
              let hour = Int(match.1), let minute = Int(match.2),
              (0..<24).contains(hour), (0..<60).contains(minute) else { return nil }
        return hour * 60 + minute
    }

    static func durationText(_ minutes: Int) -> String {
        let minutes = max(0, minutes)
        if minutes < 60 { return L10n.tr("\(minutes) dk") }
        let remainder = minutes % 60
        return remainder == 0 ? L10n.tr("\(minutes / 60) sa") : L10n.tr("\(minutes / 60) sa \(remainder) dk")
    }
}
