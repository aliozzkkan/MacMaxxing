import MacMaxxingCore
import SwiftUI

/// Teleprompter detayı. Eski popup'ta teleprompter'ın özel bir sayfası yoktu; ortak ölçüm görünümünü
/// (başlık, özet içgörü, ölçüm ayrıntıları, tek eylem) gösteriyordu. Bu görünüm onu aynen verir.
struct TeleprompterDetailView: View {
    var title = L10n.tr("Teleprompter")
    var symbol = "text.bubble.fill"
    let status: TeleprompterStatus
    let onOpen: () -> Void
    let onClose: () -> Void

    private let accent = Color.green
    private let state = DetailWidgetState.available

    private var primaryText: String {
        if status.running {
            return L10n.tr("Çalışıyor")
        } else if status.finished {
            return L10n.tr("Tamamlandı")
        } else if status.wordCount > 0 {
            return L10n.tr("\(count: status.wordCount) kelime hazır")
        } else {
            return L10n.tr("Metin hazırla")
        }
    }

    private var rows: [WidgetDetailMeasurement] {
        var result: [WidgetDetailMeasurement] = []
        if let speed = status.speed {
            result.append(WidgetDetailMeasurement(id: "speed", title: L10n.tr("Hız"), value: L10n.tr("\(speed) px/sn"), detail: nil))
        }
        if let fontSize = status.fontSize {
            result.append(WidgetDetailMeasurement(id: "font", title: L10n.tr("Yazı"), value: "\(fontSize) pt", detail: nil))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Metni notch altında, ayarlanabilir hızla otomatik kaydırır."),
                statusTitle: state.statusTitle,
                statusIcon: state.statusIcon,
                tint: accent,
                onClose: onClose
            )

            WidgetDetailInsight(
                icon: symbol,
                title: primaryText,
                detail: status.preview,
                tint: accent
            )

            VStack(alignment: .leading, spacing: 8) {
                WidgetDetailSectionTitle(title: L10n.tr("Ölçüm ayrıntıları"), trailing: "\(rows.count)")
                if rows.isEmpty {
                    WidgetDetailStatePanel(
                        icon: "tray",
                        title: L10n.tr("Gösterilecek ayrıntı yok"),
                        detail: L10n.tr("Widget veri bildirdiğinde ayrıntılar burada listelenir."),
                        tint: accent
                    )
                } else {
                    WidgetDetailMeasurementList(items: rows)
                }
                WidgetDetailActionButton(
                    title: L10n.tr("Teleprompter'ı aç"), icon: "text.bubble.fill", tint: accent, isProminent: true, action: onOpen
                )
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}
