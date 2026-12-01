import Charts
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Sistem Sağlığı detayı. Veri, `system.health` yeteneğinin en son ölçümünden gelir; ölçüm
/// yoksa (`rows` boş) grafik ve yorum "hazırlanıyor" durumunu gösterir.
struct SystemHealthDetailView: View {
    var symbol = "waveform.path.ecg"
    let rows: [OfficialWidgetRow]
    var accent: Color = .green
    let onClose: () -> Void

    private var utilizationMetrics: [SystemHealthUtilizationMetric] {
        rows.compactMap(SystemHealthUtilizationMetric.init(row:))
    }

    private var peakMetric: SystemHealthUtilizationMetric? {
        utilizationMetrics.max { $0.percentage < $1.percentage }
    }

    private var pressuredMetric: SystemHealthUtilizationMetric? {
        utilizationMetrics
            .filter { $0.severity > 0 }
            .max { lhs, rhs in
                lhs.severity == rhs.severity
                    ? lhs.percentage < rhs.percentage
                    : lhs.severity < rhs.severity
            }
    }

    private var thermalRow: OfficialWidgetRow? {
        rows.first { $0.id == "thermal" }
    }

    private var diagnostic: (title: String, detail: String, icon: String, tint: Color) {
        if thermalRow?.value == L10n.tr("Kritik") || pressuredMetric?.severity == 2 {
            return (
                L10n.tr("Kaynak baskısı kritik"),
                L10n.tr("\(pressuredMetric?.title ?? L10n.tr("Termal durum")) kritik eşiğe ulaştı. Ağır işleri azaltıp Mac’in soğumasına izin verin."),
                "exclamationmark.triangle.fill",
                .red
            )
        }
        if thermalRow?.value == L10n.tr("Yüksek") || thermalRow?.value == L10n.tr("Ilık") || pressuredMetric?.severity == 1 {
            return (
                L10n.tr("Yük yakından izlenmeli"),
                L10n.tr("\(pressuredMetric?.title ?? L10n.tr("Termal durum")) anlık olarak yükseldi. Süreklilik gösterirse etkin uygulamaları kontrol edin."),
                "waveform.path.ecg.rectangle",
                .orange
            )
        }
        if utilizationMetrics.isEmpty {
            return (
                L10n.tr("Ölçümler hazırlanıyor"),
                L10n.tr("Kaynak kullanımı okununca anlık baskı ve olası darboğaz burada açıklanacak."),
                "hourglass",
                .cyan
            )
        }
        return (
            L10n.tr("Sistem dengeli çalışıyor"),
            L10n.tr("Ölçülen kaynaklarda belirgin baskı görünmüyor. En yüksek anlık kullanım \(peakMetric?.title ?? L10n.tr("kaynak")) üzerinde."),
            "checkmark.circle.fill",
            accent
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            overview

            HStack(alignment: .top, spacing: 18) {
                resourceChart
                    .frame(width: 300)

                Divider()
                    .overlay(WidgetInk.fg(0.08))

                metricDetails
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        WidgetDetailHeader(
            icon: symbol,
            title: L10n.tr("Sistem Sağlığı"),
            subtitle: L10n.tr("İşlemci, bellek, grafik, disk ve termal görünüm"),
            statusTitle: thermalRow?.value ?? L10n.tr("İzleniyor"),
            statusIcon: diagnostic.icon,
            tint: diagnostic.tint,
            onClose: onClose
        )
    }

    private var overview: some View {
        HStack(spacing: 14) {
            Image(systemName: diagnostic.icon)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(diagnostic.tint.opacity(0.92))
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(diagnostic.title)
                    .detailFont(size: 14, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.92))
                Text(diagnostic.detail)
                    .detailFont(size: 10, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.46))
                    .lineLimit(2)
            }

            Spacer(minLength: 10)

            if let peakMetric {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(verbatim: L10n.tr("EN YÜKSEK YÜK"))
                        .detailFont(size: 9, weight: .bold)
                        .tracking(0.7)
                        .foregroundStyle(WidgetInk.fg(0.36))
                    Text(verbatim: L10n.tr("\(WidgetDetailBarChart.shortened(peakMetric.title, limit: 18))  %\(peakMetric.percentage)"))
                        .detailFont(size: 13, weight: .bold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(peakMetric.tint.opacity(0.94))
                }
                .frame(maxWidth: 170, alignment: .trailing)
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(WidgetInk.fg(0.08)).frame(height: 1)
        }
    }

    private var resourceChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: L10n.tr("Kaynak kullanımı"))
                    .detailFont(size: 13, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.88))
                Spacer()
                Text(verbatim: L10n.tr("ANLIK"))
                    .detailFont(size: 9, weight: .bold)
                    .tracking(0.8)
                    .foregroundStyle(WidgetInk.fg(0.34))
            }

            VStack(spacing: 14) {
                ForEach(utilizationMetrics) { metric in
                    usageRow(metric)
                }
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, minHeight: 176, alignment: .top)
            .background(alignment: .top) { scaleGrid }
            .overlay {
                if utilizationMetrics.isEmpty {
                    Text(verbatim: L10n.tr("Kaynak ölçümleri hazırlanıyor"))
                        .detailFont(size: 10, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.36))
                }
            }

            HStack {
                ForEach([0, 25, 50, 75, 100], id: \.self) { tick in
                    Text(verbatim: L10n.tr("%\(tick)"))
                        .detailFont(size: 9, weight: .semibold)
                        .monospacedDigit()
                        .foregroundStyle(WidgetInk.fg(0.42))
                        .frame(maxWidth: .infinity, alignment: tick == 0 ? .leading : (tick == 100 ? .trailing : .center))
                }
            }

            Label(L10n.tr("Tüm kaynaklar ortak %0–100 ölçeğinde gösterilir"), systemImage: "info.circle")
                .detailFont(size: 9, weight: .semibold)
                .foregroundStyle(WidgetInk.fg(0.34))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Anlık sistem kaynak kullanımı grafiği"))
    }

    /// Dikey ızgara çizgileri: %25, %50 ve %75 (çubuk izleriyle aynı genişlikte).
    private var scaleGrid: some View {
        GeometryReader { proxy in
            ForEach([0.25, 0.5, 0.75], id: \.self) { fraction in
                Rectangle()
                    .fill(WidgetInk.fg(0.07))
                    .frame(width: 1, height: proxy.size.height)
                    .offset(x: proxy.size.width * fraction)
            }
        }
    }

    private func usageRow(_ metric: SystemHealthUtilizationMetric) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: metric.chartTitle)
                    .detailFont(size: 11, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.78))
                Spacer(minLength: 4)
                Text(verbatim: L10n.tr("%\(metric.percentage)"))
                    .detailFont(size: 11, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(metric.tint.opacity(0.95))
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(WidgetInk.fg(0.08))
                    Capsule()
                        .fill(metric.tint.gradient)
                        .frame(width: max(8, proxy.size.width * CGFloat(metric.percentage) / 100))
                }
            }
            .frame(height: 10)
        }
        .accessibilityElement(children: .combine)
    }

    private var metricDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: L10n.tr("Ölçüm ayrıntıları"))
                    .detailFont(size: 13, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.88))
                Spacer()
                Text("\(rows.count)")
                    .detailFont(size: 10, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(WidgetInk.fg(0.42))
            }

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(row.title)
                                    .detailFont(size: 10, weight: .semibold)
                                    .lineLimit(1)
                                    .foregroundStyle(WidgetInk.fg(0.58))
                                Spacer(minLength: 4)
                                Text(row.value)
                                    .detailFont(size: 11, weight: .bold)
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .layoutPriority(1)
                                    .foregroundStyle(metricTint(for: row).map { AnyShapeStyle($0.opacity(0.9)) } ?? AnyShapeStyle(WidgetInk.fg(0.9)))
                            }
                            if let detail = row.detail, !detail.isEmpty {
                                Text(cleanedDetail(detail))
                                    .detailFont(size: 9, weight: .semibold)
                                    .lineLimit(2)
                                    .foregroundStyle(WidgetInk.fg(0.44))
                            }
                        }
                        .padding(.vertical, 2)

                        if row.id != rows.last?.id {
                            Rectangle().fill(WidgetInk.fg(0.065)).frame(height: 1)
                        }
                    }
                }
            }
            .appScrollStyle()
        }
    }

    private func metricTint(for row: OfficialWidgetRow) -> Color? {
        if let metric = SystemHealthUtilizationMetric(row: row) { return metric.tint }
        if row.id == "thermal" {
            switch row.value {
            case L10n.tr("Kritik"): return .red
            case L10n.tr("Yüksek"), L10n.tr("Ilık"): return .orange
            default: return accent
            }
        }
        return nil
    }

    private func cleanedDetail(_ detail: String) -> String {
        detail.replacingOccurrences(of: "Load Avg: ", with: L10n.tr("Yük ortalaması "))
    }
}

struct SystemHealthUtilizationMetric: Identifiable {
    let id: String
    let title: String
    let percentage: Int

    init?(row: OfficialWidgetRow) {
        guard ["cpu", "memory", "gpu", "disk"].contains(row.id),
              let value = row.utilizationPercent else { return nil }
        id = row.id
        title = row.title
        percentage = min(max(value, 0), 100)
    }

    /// Eksen etiketi grafik sütununu aşmamalı; uzun adlar kısaltılır.
    var chartTitle: String { WidgetDetailBarChart.shortened(title, limit: 14) }

    var tint: Color {
        switch severity {
        case 2: return .red
        case 1: return .orange
        default: return .green
        }
    }

    var severity: Int {
        if id == "disk" {
            if percentage >= 97 { return 2 }
            if percentage >= 90 { return 1 }
            return 0
        }
        if percentage >= 90 { return 2 }
        if percentage >= 75 { return 1 }
        return 0
    }
}
