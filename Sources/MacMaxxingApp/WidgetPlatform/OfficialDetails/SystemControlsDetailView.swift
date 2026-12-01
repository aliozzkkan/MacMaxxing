import AppKit
import MacMaxxingCore
import SwiftUI

/// Sistem Kontrolleri detayı: ölçülen çıkış sesi ve sık kullanılan ses/ekran
/// kontrolleri.
struct SystemControlsDetailView: View {
    var symbol = "speaker.wave.2.fill"
    var title = ""
    /// Output volume 0...100, nil when it could not be read.
    let volume: Int?
    let isMuted: Bool
    var state: StatusDetailState = .available
    let onMute: () -> Void
    let onVolumeDown: () -> Void
    let onVolumeUp: () -> Void
    let onDisplaySleep: () -> Void
    let onClose: () -> Void
    /// Opens the Sound pane of System Settings (the old button did it directly).
    var onOpenSettings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private let accent = Color.blue

    /// The rows the old Sistem Kontrolleri section carried.
    private var rows: [OfficialWidgetRow] {
        [
            OfficialWidgetRow(title: L10n.tr("Seviye"), value: levelWord),
            OfficialWidgetRow(title: L10n.tr("Sessiz"), value: isMuted ? L10n.tr("Açık") : L10n.tr("Kapalı")),
            OfficialWidgetRow(title: L10n.tr("Ekran"), value: L10n.tr("Uyutulabilir"))
        ]
    }

    private var levelWord: String {
        guard let volume else { return L10n.tr("Bilinmiyor") }
        if isMuted || volume == 0 { return L10n.tr("Kapalı") }
        return volume < 34 ? L10n.tr("Düşük") : (volume < 67 ? L10n.tr("Orta") : L10n.tr("Yüksek"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Ses çıkışı ve ekran için hızlı kontroller"),
                statusTitle: isMuted ? L10n.tr("Sessiz") : state.title,
                statusIcon: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                tint: accent,
                onClose: onClose
            )

            WidgetDetailInsight(
                icon: isMuted ? "speaker.slash.circle.fill" : "speaker.wave.2.circle.fill",
                title: isMuted ? L10n.tr("Ses kapalı") : L10n.tr("Ses açık"),
                detail: isMuted
                    ? L10n.tr("Bildirimler ve medya sessiz. Sesi açmak için Sessiz düğmesini kullanın.")
                    : L10n.tr("Kontroller sistem çıkış aygıtının sesini değiştirir."),
                tint: isMuted ? .orange : accent
            )

            WidgetDetailTwoColumn(leadingWidth: 200) {
                VStack(spacing: 8) {
                    WidgetDetailRing(
                        progress: volume.map { Double(isMuted ? 0 : $0) / 100 },
                        tint: isMuted ? .orange : accent,
                        value: isMuted ? L10n.tr("Sessiz") : (volume.map { L10n.tr("%\($0)") } ?? "—"),
                        caption: L10n.tr("Anlık ses")
                    )
                    .frame(width: 196, height: 196)
                    WidgetDetailFootnote(text: L10n.tr("Değer son yenilemede okunan seviyedir"))
                }
                .frame(maxWidth: .infinity)
            } trailing: {
                VStack(alignment: .leading, spacing: 8) {
                    WidgetDetailSectionTitle(title: L10n.tr("Kontroller"))
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        WidgetDetailActionButton(title: isMuted ? L10n.tr("Sesi aç") : L10n.tr("Sessize al"), icon: isMuted ? "speaker.wave.2" : "speaker.slash", tint: accent, isProminent: isMuted, height: 48, action: onMute)
                        WidgetDetailActionButton(title: L10n.tr("Ekranı uyut"), icon: "display", tint: accent, height: 48, action: onDisplaySleep)
                        WidgetDetailActionButton(title: L10n.tr("Sesi kıs"), icon: "speaker.wave.1", tint: accent, height: 48, action: onVolumeDown)
                        WidgetDetailActionButton(title: L10n.tr("Sesi artır"), icon: "speaker.wave.3", tint: accent, height: 48, action: onVolumeUp)
                    }
                    WidgetDetailMeasurementList(items: rows.map {
                        WidgetDetailMeasurement(id: $0.id, title: $0.title, value: $0.value)
                    })
                    WidgetDetailActionButton(title: L10n.tr("Ses ayarlarını aç"), icon: "gearshape", tint: accent, height: 40, action: onOpenSettings)
                }
            }
        }
    }
}
