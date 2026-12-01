import Charts
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Widget detay pencerelerinin ortak dili. Her widget kendi amacına özel içerik
/// çizer; kimlik/durum başlığı, veriden türetilen içgörü satırı, bölüm başlıkları,
/// ölçüm listesi, grafik ve eylem düğmeleri ise buradan gelir.
enum WidgetDetailStyle {
    static let iconWidth: CGFloat = 24
    static let closeButtonSize: CGFloat = 34
    static let titleSize: CGFloat = 17
    static let sectionTitleSize: CGFloat = 13
    static let bodySize: CGFloat = 11
    static let captionSize: CGFloat = 10
    static let microSize: CGFloat = 9
    static let dividerOpacity = 0.08
}

struct WidgetDetailCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .bold))
                .frame(width: WidgetDetailStyle.closeButtonSize, height: WidgetDetailStyle.closeButtonSize)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .appInteractiveHover(cornerRadius: 999)
        .foregroundStyle(WidgetInk.fg(0.76))
        .background(Circle().fill(WidgetInk.fg(0.08)))
        .accessibilityLabel(L10n.tr("Detay penceresini kapat"))
        .help(L10n.tr("Kapat"))
    }
}

/// Kimlik ve durum başlığı. Başlık metinleri isabet testine katılmaz; böylece
/// başlık alanının tamamı pencereyi sürükler.
struct WidgetDetailHeader<Accessory: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    var statusTitle: String?
    var statusIcon: String?
    let tint: Color
    let onClose: () -> Void
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(tint.opacity(0.96))
                    .frame(width: WidgetDetailStyle.iconWidth)

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .detailFont(size: WidgetDetailStyle.titleSize, weight: .bold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(WidgetInk.fg(1))
                    Text(verbatim: subtitle)
                        .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(WidgetInk.fg(0.44))
                }
            }
            .allowsHitTesting(false)
            .accessibilityElement(children: .combine)

            Spacer(minLength: 8)

            accessory

            if let statusTitle {
                WidgetDetailStatusCapsule(title: statusTitle, icon: statusIcon, tint: tint)
            }

            WidgetDetailCloseButton(action: onClose)
        }
        .frame(minHeight: 36)
    }
}

extension WidgetDetailHeader where Accessory == EmptyView {
    init(
        icon: String,
        title: String,
        subtitle: String,
        statusTitle: String? = nil,
        statusIcon: String? = nil,
        tint: Color,
        onClose: @escaping () -> Void
    ) {
        self.init(
            icon: icon,
            title: title,
            subtitle: subtitle,
            statusTitle: statusTitle,
            statusIcon: statusIcon,
            tint: tint,
            onClose: onClose,
            accessory: { EmptyView() }
        )
    }
}

struct WidgetDetailStatusCapsule: View {
    let title: String
    var icon: String?
    let tint: Color

    var body: some View {
        Group {
            if let icon {
                Label(title, systemImage: icon)
            } else {
                Text(verbatim: title)
            }
        }
        .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
        .lineLimit(1)
        .foregroundStyle(tint.opacity(0.94))
        .detailTintInk()
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .overlay(Capsule().stroke(tint.opacity(0.26), lineWidth: 1))
        .allowsHitTesting(false)
    }
}

/// Veriden türetilen kısa yorum ve baskın metrik. Alt çizgiyle gövdeden ayrılır.
struct WidgetDetailInsight: View {
    let icon: String
    let title: String
    let detail: String
    let tint: Color
    var metricLabel: String?
    var metricValue: String?
    var metricTint: Color?

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(tint.opacity(0.92))
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .detailFont(size: 14, weight: .bold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(WidgetInk.fg(0.92))
                Text(verbatim: detail)
                    .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.46))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 10)

            if let metricValue {
                VStack(alignment: .trailing, spacing: 2) {
                    if let metricLabel {
                        Text(verbatim: metricLabel.uppercased(with: L10n.currentLocale))
                            .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
                            .tracking(0.7)
                            .foregroundStyle(WidgetInk.fg(0.36))
                    }
                    Text(verbatim: metricValue)
                        .detailFont(size: 20, weight: .bold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle((metricTint ?? tint).opacity(0.96))
                        .detailTintInk()
                }
                .frame(maxWidth: 170, alignment: .trailing)
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(WidgetInk.fg(WidgetDetailStyle.dividerOpacity)).frame(height: 1)
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

struct WidgetDetailSectionTitle: View {
    let title: String
    var trailing: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(verbatim: title)
                .detailFont(size: WidgetDetailStyle.sectionTitleSize, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.88))
            Spacer(minLength: 6)
            if let trailing {
                Text(verbatim: trailing.uppercased(with: L10n.currentLocale))
                    .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
                    .tracking(0.8)
                    .monospacedDigit()
                    .foregroundStyle(WidgetInk.fg(0.34))
            }
        }
        .allowsHitTesting(false)
    }
}

struct WidgetDetailFootnote: View {
    let text: String
    var icon = "info.circle"

    var body: some View {
        Label(text, systemImage: icon)
            .detailFont(size: WidgetDetailStyle.microSize, weight: .semibold)
            .foregroundStyle(WidgetInk.fg(0.36))
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
            .allowsHitTesting(false)
    }
}

struct WidgetDetailMeasurement: Identifiable {
    let id: String
    let title: String
    let value: String
    var detail: String?
    /// nil: temanın ana mürekkebi (koyuda beyaz, açıkta koyu).
    var tint: Color?

    init(id: String? = nil, title: String, value: String, detail: String? = nil, tint: Color? = nil) {
        self.id = id ?? "\(title)-\(value)"
        self.title = title
        self.value = value
        self.detail = detail
        self.tint = tint
    }
}

/// Ölçüm ayrıntıları: kart içinde kart yerine ince ayraçlarla gruplanmış satırlar.
struct WidgetDetailMeasurementList: View {
    let items: [WidgetDetailMeasurement]

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: item.title)
                                .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                                .lineLimit(1)
                                .foregroundStyle(WidgetInk.fg(0.48))
                            Spacer(minLength: 4)
                            Text(verbatim: item.value)
                                .detailFont(size: WidgetDetailStyle.bodySize, weight: .bold)
                                .monospacedDigit()
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .foregroundStyle(item.tint.map { AnyShapeStyle($0.opacity(0.9)) } ?? AnyShapeStyle(WidgetInk.fg(0.9)))
                                .modifier(DetailTintIfPresent(present: item.tint != nil))
                                .layoutPriority(1)
                        }
                        if let detail = item.detail, !detail.isEmpty {
                            Text(verbatim: detail)
                                .detailFont(size: WidgetDetailStyle.microSize, weight: .semibold)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .foregroundStyle(WidgetInk.fg(0.32))
                        }
                    }
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)

                    if item.id != items.last?.id {
                        Rectangle().fill(WidgetInk.fg(0.065)).frame(height: 1)
                    }
                }
            }
        }
        .appScrollStyle()
    }
}

/// Çerçeveli eylem düğmesi. Birincil eylem bile güçlü dolgu yerine renkli çerçeve
/// ve hafif bir ton kullanır.
struct WidgetDetailActionButton: View {
    let title: String
    let icon: String
    let tint: Color
    var isProminent = false
    var isEnabled = true
    var height: CGFloat = 34
    let action: () -> Void
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    private var buttonStroke: AnyShapeStyle {
        if isProminent { return AnyShapeStyle(tint.opacity(isEnabled ? 0.42 : 0.07)) }
        return AnyShapeStyle(WidgetInk.fg(isEnabled ? 0.16 : 0.07))
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                Text(verbatim: title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .detailFont(size: 11, weight: .bold)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tint.opacity(isProminent && isEnabled ? 0.14 : 0))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(buttonStroke, lineWidth: surfaceStyle == .glass ? 0.8 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .foregroundStyle(isProminent ? AnyShapeStyle(tint.opacity(isEnabled ? 0.92 : 0.34)) : AnyShapeStyle(WidgetInk.fg(isEnabled ? 0.92 : 0.34)))
        .appInteractiveHover(cornerRadius: 11)
        .accessibilityLabel(title)
        .help(title)
    }
}

/// Veri yok, izin veya kurulum gibi durumlarda nedeni ve sonraki adımı anlatır.
struct WidgetDetailStatePanel: View {
    let icon: String
    let title: String
    let detail: String
    let tint: Color
    var actionTitle: String?
    var actionIcon = "arrow.up.right"
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(tint.opacity(0.82))
                .allowsHitTesting(false)
            Text(verbatim: title)
                .detailFont(size: 15, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.9))
                .multilineTextAlignment(.center)
                .allowsHitTesting(false)
            Text(verbatim: detail)
                .detailFont(size: WidgetDetailStyle.bodySize, weight: .semibold)
                .foregroundStyle(WidgetInk.fg(0.48))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
                .allowsHitTesting(false)
            if let actionTitle, let action {
                WidgetDetailActionButton(title: actionTitle, icon: actionIcon, tint: tint, isProminent: true, action: action)
                    .frame(width: 230)
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct WidgetDetailBarItem: Identifiable {
    let id: String
    let title: String
    let value: Double
    let label: String
    let tint: Color
}

/// Anlık yatay çubuk grafiği. Yalnızca ölçülen değerleri gösterir; isteğe bağlı
/// eşik çizgisi uyarı sınırını belirtir.
struct WidgetDetailBarChart: View {
    let items: [WidgetDetailBarItem]
    let domain: ClosedRange<Double>
    var axisValues: [Double] = []
    var axisLabel: (Double) -> String = { String(Int($0)) }
    var threshold: Double?
    var thresholdTint: Color = .orange
    var emptyText = L10n.tr("Ölçüm bekleniyor")
    var accessibilityLabel = L10n.tr("Anlık ölçüm grafiği")

    var body: some View {
        Chart {
            ForEach(items) { item in
                BarMark(
                    x: .value(L10n.tr("Değer"), min(max(item.value, domain.lowerBound), domain.upperBound)),
                    y: .value(L10n.tr("Öğe"), item.id)
                )
                .foregroundStyle(item.tint.gradient)
                .cornerRadius(5)
                .annotation(position: .trailing, alignment: .leading, spacing: 6) {
                    Text(verbatim: item.label)
                        .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
                        .monospacedDigit()
                        .foregroundStyle(WidgetInk.fg(0.72))
                }
            }

            if let threshold {
                RuleMark(x: .value(L10n.tr("Eşik"), threshold))
                    .foregroundStyle(thresholdTint.opacity(0.55))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
            }
        }
        .chartXScale(domain: domain.lowerBound...(domain.upperBound * 1.12))
        .chartXAxis {
            AxisMarks(values: axisValues) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7, dash: [2, 4]))
                    .foregroundStyle(WidgetInk.fg(0.07))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(verbatim: axisLabel(number))
                            .detailFont(size: WidgetDetailStyle.microSize, weight: .semibold)
                            .foregroundStyle(WidgetInk.fg(0.34))
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisValueLabel {
                    if let id = value.as(String.self) {
                        // Eksen etiketi grafik sütununu aşmamalı; uzun adlar kısaltılır.
                        Text(verbatim: Self.shortened(items.first { $0.id == id }?.title ?? id))
                            .detailFont(size: WidgetDetailStyle.captionSize, weight: .bold)
                            .lineLimit(1)
                            .foregroundStyle(WidgetInk.fg(0.66))
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .overlay {
            if items.isEmpty {
                Text(verbatim: emptyText)
                    .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.36))
            }
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(items.map { "\($0.title) \($0.label)" }.joined(separator: ", "))
    }

    static func shortened(_ title: String, limit: Int = 30) -> String {
        title.count > limit ? String(title.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…" : title
    }
}

/// Anlık oran halkası: yüzde, ilerleme veya doluluk gibi tek bir ölçülen oranı gösterir.
struct WidgetDetailRing: View {
    let progress: Double?
    let tint: Color
    let value: String
    let caption: String
    var lineWidth: CGFloat = 12

    var body: some View {
        ZStack {
            Circle()
                .stroke(WidgetInk.fg(0.07), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(max(progress ?? 0, 0), 1))
                .stroke(tint.gradient, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .opacity(progress == nil ? 0 : 1)
            VStack(spacing: 2) {
                Text(verbatim: value)
                    .detailFont(size: 26, weight: .heavy)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .foregroundStyle(WidgetInk.fg(0.94))
                // Boş açıklama satırı yüzdeyi merkezin üstüne iter.
                if !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(verbatim: caption.uppercased(with: L10n.currentLocale))
                        .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
                        .tracking(0.9)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(WidgetInk.fg(0.4))
                }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, lineWidth + 10)
        }
        .padding(lineWidth / 2)
        .animation(.spring(response: 0.4, dampingFraction: 0.86), value: progress)
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
        .accessibilityValue(value)
    }
}

/// Ortak iki sütunlu gövde: solda grafik veya ana görsel, sağda ölçüm ayrıntıları.
struct WidgetDetailTwoColumn<Leading: View, Trailing: View>: View {
    var leadingWidth: CGFloat = 270
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            leading
                .frame(width: leadingWidth, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .top)

            Rectangle()
                .fill(WidgetInk.fg(WidgetDetailStyle.dividerOpacity))
                .frame(width: 1)
                .allowsHitTesting(false)

            trailing
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

enum WidgetDetailParsing {
    /// "12,5 W", "%42", "18 dk" gibi metinlerden ilk sayıyı okur.
    static func firstNumber(in text: String) -> Double? {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        guard let range = normalized.range(of: #"-?\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(normalized[range])
    }

    /// "Şimdi", "12 dk", "1 sa 5 dk" biçimindeki göreli süreleri dakikaya çevirir.
    static func relativeMinutes(_ text: String) -> Int? {
        if text == L10n.tr("Şimdi") { return 0 }
        let numbers = text.matches(of: /\d+/).compactMap { Int($0.output) }
        guard let first = numbers.first else { return nil }
        if numbers.count >= 2 { return first * 60 + numbers[1] }
        return text.contains(L10n.tr("sa")) && !text.contains(L10n.tr("dk")) ? first * 60 : first
    }
}

private struct DetailTintIfPresent: ViewModifier {
    let present: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if present { content.detailTintInk() } else { content }
    }
}
