import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Time Machine detayı: son başarılı yedeklemenin yaşı, günlük ve haftalık
/// eşiklere göre değerlendirilir.
struct TimeMachineDetailView: View {
    var symbol = "clock.arrow.circlepath"
    var title = ""
    let content: StatusDetailContent
    let now: Date
    let onClose: () -> Void
    /// Opens the Time Machine pane of System Settings (the old button did it directly).
    var onOpenSettings: () -> Void = {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private let accent = Color.teal
    private static let dayHours = 24.0
    private static let weekHours = 168.0

    private var statusRow: OfficialWidgetRow? { content.rows.first }
    private var backupPath: String? { statusRow?.detail }
    private var isRunning: Bool { content.primaryText == L10n.tr("Yedekleniyor") }

    private var backupDate: Date? {
        guard let path = backupPath,
              let match = path.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.date(from: String(path[match]))
    }

    private var ageHours: Double? {
        backupDate.map { max(0, now.timeIntervalSince($0) / 3_600) }
    }

    private var health: (title: String, detail: String, icon: String, tint: Color) {
        if isRunning {
            return (L10n.tr("Yedekleme sürüyor"), L10n.tr("Time Machine şu anda yedek alıyor. İşlem bitince yaş sıfırlanır."), "arrow.triangle.2.circlepath", accent)
        }
        guard let ageHours else {
            return (L10n.tr("Yedekleme bulunamadı"), L10n.tr("Time Machine diski bağlı değilse veya hiç yedek alınmadıysa son yedek okunamaz."), "externaldrive.badge.xmark", .red)
        }
        if ageHours <= Self.dayHours {
            return (L10n.tr("Yedekler güncel"), L10n.tr("Son başarılı yedekleme son 24 saat içinde alındı."), "checkmark.shield.fill", .green)
        }
        if ageHours <= Self.weekHours {
            return (L10n.tr("Yedek bir günden eski"), L10n.tr("Yedekleme diskini bağlayıp yeni bir yedek almanız önerilir."), "exclamationmark.shield.fill", .orange)
        }
        return (L10n.tr("Yedek bir haftadan eski"), L10n.tr("Son değişiklikleriniz korunmuyor olabilir. En kısa sürede yedek alın."), "xmark.shield.fill", .red)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Son başarılı yedeklemenin yaşı"),
                statusTitle: isRunning ? L10n.tr("Çalışıyor") : content.state.title,
                statusIcon: isRunning ? "arrow.triangle.2.circlepath" : content.state.icon,
                tint: accent,
                onClose: onClose
            )

            if statusRow == nil {
                WidgetDetailStatePanel(
                    icon: "shippingbox",
                    title: content.primaryText,
                    detail: content.secondaryText ?? L10n.tr("Veri kaynağı kurulduğunda son yedekleme zamanı burada görünür."),
                    tint: accent
                )
            } else {
                WidgetDetailInsight(
                    icon: health.icon,
                    title: health.title,
                    detail: health.detail,
                    tint: health.tint,
                    metricLabel: L10n.tr("Son yedek"),
                    metricValue: content.primaryText,
                    metricTint: health.tint
                )

                WidgetDetailTwoColumn(leadingWidth: 270) {
                    VStack(alignment: .leading, spacing: 10) {
                        WidgetDetailSectionTitle(title: L10n.tr("Yedek yaşı ve eşikler"), trailing: L10n.tr("Anlık"))
                        ageThresholdBar
                        WidgetDetailFootnote(text: L10n.tr("Ölçek 0–14 gündür; işaretler 1 gün ve 1 hafta eşiğidir"))
                        Spacer(minLength: 0)
                        WidgetDetailActionButton(title: L10n.tr("Time Machine ayarlarını aç"), icon: "gearshape", tint: accent, action: onOpenSettings)
                    }
                } trailing: {
                    VStack(alignment: .leading, spacing: 8) {
                        WidgetDetailSectionTitle(title: L10n.tr("Ölçüm ayrıntıları"))
                        WidgetDetailMeasurementList(items: measurements)
                    }
                }
            }
        }
    }

    private var ageThresholdBar: some View {
        let scaleHours = 14 * Self.dayHours
        let fraction = min((ageHours ?? 0) / scaleHours, 1)
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(WidgetInk.fg(0.07))
                    Capsule().fill(health.tint.gradient)
                        .frame(width: max(8, proxy.size.width * fraction))
                        .opacity(ageHours == nil ? 0 : 1)
                    ForEach([Self.dayHours, Self.weekHours], id: \.self) { mark in
                        Rectangle()
                            .fill(WidgetInk.fg(0.55))
                            .frame(width: 1.5, height: 22)
                            .offset(x: proxy.size.width * mark / scaleHours)
                    }
                }
            }
            .frame(height: 14)
            .padding(.vertical, 4)

            GeometryReader { proxy in
                ZStack(alignment: .topLeading) {
                    Text(verbatim: L10n.tr("1 gün"))
                        .offset(x: proxy.size.width * Self.dayHours / scaleHours - 14)
                    Text(verbatim: L10n.tr("1 hafta"))
                        .offset(x: proxy.size.width * Self.weekHours / scaleHours - 20)
                }
            }
            .frame(height: 12)
            .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
            .foregroundStyle(WidgetInk.fg(0.4))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Son yedeğin yaşı"))
        .accessibilityValue(content.primaryText)
    }

    private var measurements: [WidgetDetailMeasurement] {
        var items = [WidgetDetailMeasurement(id: "state", title: L10n.tr("Durum"), value: statusRow?.value ?? "—", tint: isRunning ? accent : nil)]
        if let backupDate {
            items.append(WidgetDetailMeasurement(
                id: "date",
                title: L10n.tr("Son yedek tarihi"),
                value: backupDate.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(L10n.currentLocale))
            ))
        }
        if let backupPath {
            items.append(WidgetDetailMeasurement(
                id: "path",
                title: L10n.tr("Yedek konumu"),
                value: URL(fileURLWithPath: backupPath).lastPathComponent,
                detail: backupPath
            ))
        }
        return items
    }
}
