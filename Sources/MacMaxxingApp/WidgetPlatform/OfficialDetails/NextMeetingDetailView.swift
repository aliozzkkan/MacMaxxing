import AppKit
import MacMaxxingCore
import SwiftUI

/// Sıradaki Toplantı detayı: geri sayım, yaklaşan toplantıların zaman
/// dağılımı ve katılım bağlantısı.
struct NextMeetingDetailView: View {
    /// Paketin başlığı ve simgesi (ana makine paket sunumundan verir).
    var title = L10n.tr("Next Meeting")
    var symbol = "video"
    let state: PackageDetailAvailability
    /// Sıradaki toplantıya kalan süre ("12 dk sonra") ya da boş durumun başlığı.
    let primaryText: String
    /// Sıradaki toplantının adı ya da boş durumun açıklaması.
    let secondaryText: String?
    let rows: [Row]
    let onJoin: (() -> Void)?
    let onClose: () -> Void

    private let accent = Color.purple

    /// Bir toplantı satırı: `value` göreli süredir ("Şimdi", "12 dk", "1 sa 5 dk"), `detail` hizmet adıdır.
    struct Row: Identifiable {
        let id: String
        let title: String
        let value: String
        let detail: String?
    }

    private struct Meeting: Identifiable {
        let id: String
        let title: String
        let timing: String
        let service: String?
        let minutes: Int?
    }

    private var meetings: [Meeting] {
        rows.map {
            Meeting(id: $0.id, title: $0.title, timing: $0.value, service: $0.detail, minutes: WidgetDetailParsing.relativeMinutes($0.value))
        }
    }

    private var isLive: Bool { meetings.first?.minutes == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Çevrim içi toplantı bağlantısı olan etkinlikler"),
                statusTitle: isLive ? L10n.tr("Şimdi") : state.detailStatusTitle,
                statusIcon: isLive ? "video.fill" : state.detailStatusIcon,
                tint: accent,
                onClose: onClose
            )

            if meetings.isEmpty {
                WidgetDetailStatePanel(
                    icon: state == .unavailable ? "shippingbox" : "video.slash",
                    title: primaryText,
                    detail: secondaryText ?? L10n.tr("Takvimde Meet, Zoom, Teams, Webex veya Discord bağlantısı içeren bir etkinlik bulunduğunda burada görünür."),
                    tint: accent
                )
            } else {
                WidgetDetailInsight(
                    icon: isLive ? "video.fill" : "clock.badge",
                    title: isLive ? L10n.tr("\(meetings[0].title) devam ediyor") : L10n.tr("\(meetings[0].title) yaklaşıyor"),
                    detail: [meetings[0].service, onJoin == nil ? L10n.tr("Katılım bağlantısı başlangıca yakın açılır") : L10n.tr("Katılım bağlantısı hazır")]
                        .compactMap { $0 }.joined(separator: " · "),
                    tint: accent,
                    metricLabel: L10n.tr("Başlangıç"),
                    metricValue: primaryText
                )

                WidgetDetailTwoColumn(leadingWidth: 270) {
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetDetailSectionTitle(title: L10n.tr("Başlamasına kalan"), trailing: L10n.tr("Dakika"))
                        WidgetDetailBarChart(
                            items: meetings.prefix(5).compactMap { meeting in
                                guard let minutes = meeting.minutes else { return nil }
                                return WidgetDetailBarItem(
                                    id: meeting.id,
                                    title: meeting.title,
                                    value: Double(minutes),
                                    label: meeting.timing,
                                    tint: minutes <= 10 ? .pink : accent
                                )
                            },
                            domain: 0...Double(max(meetings.compactMap(\.minutes).max() ?? 60, 30)),
                            accessibilityLabel: L10n.tr("Yaklaşan toplantılara kalan süre")
                        )
                        .frame(height: 160)
                        WidgetDetailFootnote(text: L10n.tr("Süreler son yenilemedeki anlık değerdir"))
                    }
                } trailing: {
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetDetailSectionTitle(title: L10n.tr("Yaklaşan toplantılar"), trailing: "\(meetings.count)")
                        WidgetDetailMeasurementList(items: meetings.map {
                            WidgetDetailMeasurement(id: $0.id, title: $0.title, value: $0.timing, detail: $0.service, tint: $0.minutes == 0 ? .pink : nil)
                        })
                        if let onJoin {
                            WidgetDetailActionButton(title: L10n.tr("Toplantıya katıl"), icon: "video.fill", tint: accent, isProminent: true, action: onJoin)
                        }
                    }
                }
            }
        }
    }
}
