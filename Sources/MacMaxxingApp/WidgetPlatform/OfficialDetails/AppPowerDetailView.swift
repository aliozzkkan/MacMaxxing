import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Uygulama Gücü detayı: en çok güç tüketen uygulamaların anlık, tahmini dağılımı.
struct AppPowerDetailView: View {
    var symbol = "gauge.with.dots.needle.67percent"
    var title = ""
    let content: StatusDetailContent
    /// The old widget preference (default 6) that caps the listed apps.
    var maximumRows = 6
    let onClose: () -> Void

    private var accent: Color { content.state.tint }

    private var rows: [OfficialWidgetRow] {
        content.rows.filter { row in
            !row.title.isEmpty && !row.value.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            popupHeader

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(content.primaryText)
                        .detailFont(size: 24, weight: .semibold)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(WidgetInk.fg(0.94))
                    Text(content.secondaryText ?? L10n.tr("Anlık uygulama tüketimi"))
                        .detailFont(size: 11, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.46))
                    Text(appPowerInsight)
                        .detailFont(size: 11, weight: .semibold)
                        .foregroundStyle(accent.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Label(L10n.tr("Watt değerleri tahminidir"), systemImage: "info.circle")
                        .detailFont(size: 9, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.38))
                }
                .frame(width: 210, alignment: .topLeading)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(verbatim: L10n.tr("Anlık güç dağılımı"))
                            .detailFont(size: 13, weight: .bold)
                        Spacer()
                        Text(verbatim: L10n.tr("TAHMİNİ"))
                            .detailFont(size: 9, weight: .bold)
                            .tracking(0.7)
                            .foregroundStyle(WidgetInk.fg(0.36))
                    }
                    ForEach(Array(appPowerRows.prefix(maximumRows))) { row in
                        detailDistributionRow(row, maximum: appPowerMaximum)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
    }

    private var popupHeader: some View {
        WidgetDetailHeader(
            icon: symbol,
            title: title,
            subtitle: L10n.tr("Anlık güç kartı açıldığında en çok güç kullanan uygulamaları gösterir."),
            statusTitle: content.state.title,
            statusIcon: content.state.icon,
            tint: accent,
            onClose: onClose
        )
    }

    private var appPowerRows: [OfficialWidgetRow] {
        rows.filter { appPowerAmount($0.value) != nil }
    }

    private var appPowerMaximum: Double {
        max(appPowerRows.compactMap { appPowerAmount($0.value) }.max() ?? 1, 0.1)
    }

    private var appPowerInsight: String {
        guard let top = appPowerRows.first,
              let topValue = appPowerAmount(top.value) else {
            return L10n.tr("Uygulama tüketimi hazırlanıyor.")
        }
        let total = appPowerRows.compactMap { appPowerAmount($0.value) }.reduce(0, +)
        let share = total > 0 ? Int((topValue / total * 100).rounded()) : 0
        return L10n.tr("En yüksek tüketim \(top.title) üzerinde; görünen tüketimin yaklaşık %\(share)’i.")
    }

    private func appPowerAmount(_ text: String) -> Double? {
        // Row values read "~5,0 W": the approximation mark has to be skipped or no row has an amount.
        let normalized = text.replacingOccurrences(of: ",", with: ".").drop { $0 == "~" || $0 == " " }
        let number = normalized.prefix { $0.isNumber || $0 == "." }
        return Double(number)
    }

    private func detailDistributionRow(_ row: OfficialWidgetRow, maximum: Double) -> some View {
        let amount = appPowerAmount(row.value) ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(row.title)
                    .detailFont(size: 10, weight: .semibold)
                    .lineLimit(1)
                    .foregroundStyle(WidgetInk.fg(0.70))
                Spacer(minLength: 6)
                Text(row.value)
                    .detailFont(size: 11, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(WidgetInk.fg(0.90))
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(WidgetInk.fg(0.07))
                    Capsule().fill(accent.opacity(0.8))
                        .frame(width: proxy.size.width * CGFloat(amount / maximum))
                }
            }
            .frame(height: 5)
        }
    }
}
