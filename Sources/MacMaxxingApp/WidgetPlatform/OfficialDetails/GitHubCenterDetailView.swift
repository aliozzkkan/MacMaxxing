import AppKit
import MacMaxxingCore
import SwiftUI

/// GitHub Merkezi detayı: bekleyen incelemeler, bildirimler ve CI durumunun
/// karşılaştırması; başarısız kontrole doğrudan geçiş.
struct GitHubCenterDetailView: View {
    /// Paketin başlığı ve simgesi (ana makine paket sunumundan verir).
    var title = L10n.tr("GitHub Merkezi")
    var symbol = "chevron.left.forwardslash.chevron.right"
    let state: PackageDetailAvailability
    /// Durum paneli için başlık ve açıklama (GitHub CLI yoksa ya da oturum kapalıysa).
    let primaryText: String
    let secondaryText: String?
    /// Sayaç satırları: sırasıyla inceleme, bahsedilme/atama, başarısız CI ve diğer; `value` sayıdır.
    let rows: [Row]
    let onOpenFailingRun: (() -> Void)?
    let onClose: () -> Void

    private let accent = Color.indigo

    struct Row: Identifiable {
        let id: String
        let title: String
        let value: String
    }

    private struct Metric: Identifiable {
        let id: String
        let title: String
        let count: Int
        let tint: Color
        let explanation: String
    }

    private var metrics: [Metric] {
        rows.enumerated().compactMap { index, row in
            guard let count = WidgetDetailParsing.firstNumber(in: row.value).map({ Int($0) }) else { return nil }
            let (tint, explanation): (Color, String) = switch index {
            case 0: (.cyan, L10n.tr("Sizden inceleme istenen pull request"))
            case 1: (.purple, L10n.tr("Bahsedilme veya atama bildirimi"))
            case 2: (.red, L10n.tr("Sonucu başarısız olan iş akışı"))
            default: (.orange, L10n.tr("Diğer GitHub bildirimleri"))
            }
            return Metric(id: row.id, title: row.title, count: count, tint: tint, explanation: explanation)
        }
    }

    private var failures: Int { metrics.count > 2 ? metrics[2].count : 0 }
    private var reviews: Int { metrics.first?.count ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("İncelemeler, bildirimler ve CI kontrolleri"),
                statusTitle: state.detailStatusTitle,
                statusIcon: state.detailStatusIcon,
                tint: accent,
                onClose: onClose
            )

            if metrics.isEmpty {
                WidgetDetailStatePanel(
                    icon: "shippingbox",
                    title: primaryText,
                    detail: secondaryText ?? L10n.tr("GitHub CLI oturumu açıldığında incelemeler ve CI durumu burada görünür."),
                    tint: accent
                )
            } else {
                WidgetDetailInsight(
                    icon: failures > 0 ? "xmark.octagon.fill" : (reviews > 0 ? "eye.circle.fill" : "checkmark.seal.fill"),
                    title: failures > 0
                        ? L10n.tr("\(count: failures) kontrol başarısız")
                        : (reviews > 0 ? L10n.tr("\(count: reviews) inceleme sizi bekliyor") : L10n.tr("GitHub sakin")),
                    detail: failures > 0
                        ? L10n.tr("Önce başarısız iş akışını açıp hatayı inceleyin.")
                        : L10n.tr("Başarısız kontrol yok. Bekleyen bildirimleri sırayla ele alabilirsiniz."),
                    tint: failures > 0 ? .red : accent,
                    metricLabel: L10n.tr("Toplam"),
                    metricValue: "\(metrics.reduce(0) { $0 + $1.count })"
                )

                WidgetDetailTwoColumn(leadingWidth: 270) {
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetDetailSectionTitle(title: L10n.tr("Bekleyen işler"), trailing: L10n.tr("Anlık"))
                        WidgetDetailBarChart(
                            items: metrics.map {
                                WidgetDetailBarItem(id: $0.id, title: $0.title, value: Double($0.count), label: "\($0.count)", tint: $0.tint)
                            },
                            domain: 0...Double(max(metrics.map(\.count).max() ?? 1, 1)),
                            accessibilityLabel: L10n.tr("GitHub bekleyen iş sayıları")
                        )
                        .frame(height: 170)
                        WidgetDetailFootnote(text: L10n.tr("Sayılar GitHub CLI'nin son yenilemesinden gelir"))
                    }
                } trailing: {
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetDetailSectionTitle(title: L10n.tr("Ayrıntılar"))
                        WidgetDetailMeasurementList(items: metrics.map {
                            WidgetDetailMeasurement(id: $0.id, title: $0.title, value: "\($0.count)", detail: $0.explanation, tint: $0.count > 0 ? $0.tint : nil)
                        })
                        if let onOpenFailingRun {
                            WidgetDetailActionButton(title: L10n.tr("Başarısız kontrolü aç"), icon: "arrow.up.right.square", tint: .red, isProminent: true, action: onOpenFailingRun)
                        } else if let url = URL(string: "https://github.com/notifications") {
                            WidgetDetailActionButton(title: L10n.tr("GitHub bildirimlerini aç"), icon: "bell", tint: accent) {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
            }
        }
    }
}
