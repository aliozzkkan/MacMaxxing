import SwiftUI
import MacMaxxingWidgetFoundation
import MacMaxxingCore

enum AIUsageTimelineLayout {
    struct Label {
        let x: CGFloat
        let width: CGFloat
    }
    static func labels(positions: [Double], width: CGFloat) -> [Label] {
        guard !positions.isEmpty, width > 0 else { return [] }
        let gap: CGFloat = 4
        let labelWidth = min(90, max(1, (width - gap * CGFloat(positions.count - 1)) / CGFloat(positions.count)))
        let step = labelWidth + gap
        var starts = positions.map { min(max(0, 24 + max(0, width - 48) * CGFloat($0) - 14), width - labelWidth) }
        for index in 1..<starts.count { starts[index] = max(starts[index], starts[index - 1] + step) }
        starts[starts.count - 1] = min(starts[starts.count - 1], width - labelWidth)
        if starts.count > 1 {
            for index in stride(from: starts.count - 2, through: 0, by: -1) {
                starts[index] = min(starts[index], starts[index + 1] - step)
            }
        }
        return starts.map { Label(x: $0, width: labelWidth) }
    }
}

struct AIUsageTimelinePanel: View {
    let events: [AIUsageTimelineEvent]
    let accent: Color

    private var dayLabels: [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: Locale.preferredLanguages.first ?? "en")
        formatter.dateFormat = "EEE"
        let calendar = Calendar.current
        return (0..<8).map { offset in
            guard offset > 0,
                  let date = calendar.date(byAdding: .day, value: offset, to: Date()) else {
                return L10n.tr("Şimdi")
            }
            return formatter.string(from: date).capitalized(with: formatter.locale)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.tr("Akıllı Zaman Çizgisi"))
                    .detailFont(size: 13, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.94))
                Text(L10n.tr("Hangi limit önce sıfırlanacak?"))
                    .detailFont(size: 10, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.5))
            }

            GeometryReader { proxy in
                let inset: CGFloat = 24
                let lineWidth = max(1, proxy.size.width - (inset * 2))
                let lineY: CGFloat = 48
                let labels = AIUsageTimelineLayout.labels(positions: events.map(\.position), width: proxy.size.width)

                ZStack(alignment: .topLeading) {
                    Capsule()
                        .fill(WidgetInk.fg(0.31))
                        .frame(width: lineWidth, height: 1)
                        .offset(x: inset, y: lineY)

                    ForEach(Array(dayLabels.enumerated()), id: \.offset) { index, label in
                        let progress = CGFloat(index) / CGFloat(max(dayLabels.count - 1, 1))
                        VStack(spacing: 4) {
                            Circle()
                                .fill(timelineStyle(index == 0, accent, 0.55))
                                .frame(width: index == 0 ? 7 : 4, height: index == 0 ? 7 : 4)
                                .shadow(color: index == 0 ? accent.opacity(0.65) : .clear, radius: 4)
                            Text(label)
                                .detailFont(size: 9, weight: .semibold)
                                .foregroundStyle(timelineStyle(index == 0, accent, 0.48))
                                .frame(width: 34)
                        }
                        .offset(x: inset + (lineWidth * progress) - 17, y: lineY - (index == 0 ? 3 : 1))
                    }

                    ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                        let eventX = inset + (lineWidth * CGFloat(event.position))
                        let label = labels[index]
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 4) {
                                AIUsageProviderIcon(providerName: event.providerName, size: 12)
                                Text(event.providerName)
                                    .detailFont(size: 9.5, weight: .bold)
                                    .foregroundStyle(WidgetInk.fg(0.92))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            Text(event.metric)
                                .detailFont(size: 9, weight: .semibold)
                                .foregroundStyle(WidgetInk.fg(0.55))
                                .lineLimit(1)
                            Text(event.resetText)
                                .detailFont(size: 9.5, weight: .bold)
                                .foregroundStyle(event.style.color)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(width: label.width, alignment: .leading)
                        .offset(x: label.x, y: 0)

                        Path { path in
                            path.move(to: CGPoint(x: label.x + 14, y: 38))
                            path.addLine(to: CGPoint(x: eventX, y: lineY))
                        }
                        .stroke(event.style.color.opacity(0.82), lineWidth: 1)

                        Circle()
                            .fill(event.style.color)
                            .frame(width: 5, height: 5)
                            .offset(x: eventX - 2, y: lineY - 2)
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(DetailInsetFill(0.22))
                .overlay {
                    LinearGradient(
                        colors: [Color.white.opacity(0.04), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(WidgetInk.fg(0.10), lineWidth: 0.7)
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Akıllı zaman çizgisi"))
    }
}

/// Seçili (ilk) noktada vurgu, diğerlerinde tema mürekkebi.
private func timelineStyle(_ highlighted: Bool, _ accent: Color, _ inkAlpha: Double) -> AnyShapeStyle {
    highlighted ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(inkAlpha))
}
