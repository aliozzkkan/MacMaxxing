import MacMaxxingCore
import SwiftUI

/// Cihaz Pilleri detayı: bağlı Bluetooth cihazlarının pil seviyeleri ortak
/// %0–100 ölçeğinde ve düşük pil eşiğiyle karşılaştırılır.
struct DeviceBatteriesDetailView: View {
    var symbol = "airpodspro"
    var title = ""
    let content: StatusDetailContent
    let onClose: () -> Void

    private let accent = Color.mint
    private let lowThreshold = 20

    private var devices: [(row: OfficialWidgetRow, level: Int)] {
        content.rows.compactMap { row in
            guard let level = row.remainingPercent else { return nil }
            return (row, min(max(level, 0), 100))
        }
        .sorted { $0.level < $1.level }
    }

    private func tint(for level: Int) -> Color {
        if level <= lowThreshold { return .red }
        if level <= 40 { return .orange }
        return accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Bağlı Bluetooth cihazlarının pil seviyesi"),
                statusTitle: content.state.title,
                statusIcon: content.state.icon,
                tint: accent,
                onClose: onClose
            )

            if devices.isEmpty {
                WidgetDetailStatePanel(
                    icon: content.state == .unavailable ? "shippingbox" : "airpodspro",
                    title: content.primaryText,
                    detail: content.secondaryText ?? L10n.tr("Pil bilgisi bildiren bir Bluetooth cihazı bağlandığında seviyesi burada görünür."),
                    tint: accent
                )
            } else {
                insight
                WidgetDetailTwoColumn(leadingWidth: 290) {
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetDetailSectionTitle(title: L10n.tr("Pil seviyeleri"), trailing: L10n.tr("Anlık"))
                        WidgetDetailBarChart(
                            items: devices.map {
                                WidgetDetailBarItem(id: $0.row.id, title: $0.row.title, value: Double($0.level), label: L10n.tr("%\($0.level)"), tint: tint(for: $0.level))
                            },
                            domain: 0...100,
                            axisValues: [0, 50, 100],
                            axisLabel: { L10n.tr("%\(Int($0))") },
                            threshold: Double(lowThreshold),
                            thresholdTint: .red,
                            accessibilityLabel: L10n.tr("Cihaz pil seviyeleri grafiği")
                        )
                        .frame(height: 170)
                        WidgetDetailFootnote(text: L10n.tr("Kesikli çizgi %20 düşük pil eşiğidir"))
                    }
                } trailing: {
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetDetailSectionTitle(title: L10n.tr("Cihazlar"), trailing: "\(devices.count)")
                        WidgetDetailMeasurementList(items: devices.map {
                            WidgetDetailMeasurement(
                                id: $0.row.id,
                                title: $0.row.title,
                                value: L10n.tr("%\($0.level)"),
                                detail: $0.level <= lowThreshold ? L10n.tr("Şarj etmeniz önerilir") : nil,
                                tint: tint(for: $0.level)
                            )
                        })
                    }
                }
            }
        }
    }

    private var insight: some View {
        let lowest = devices.first
        let lowCount = devices.filter { $0.level <= lowThreshold }.count
        return WidgetDetailInsight(
            icon: lowCount > 0 ? "battery.25percent" : "battery.100percent",
            title: lowCount > 0 ? L10n.tr("\(count: lowCount) cihazın pili düşük") : L10n.tr("Tüm cihazların pili yeterli"),
            detail: lowest.map { L10n.tr("En düşük seviye \($0.row.title) cihazında.") } ?? "",
            tint: lowCount > 0 ? .red : accent,
            metricLabel: L10n.tr("En düşük"),
            metricValue: lowest.map { L10n.tr("%\($0.level)") },
            metricTint: lowest.map { tint(for: $0.level) }
        )
    }
}
