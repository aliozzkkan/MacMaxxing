import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// İnternet Sağlığı detayı: canlı indirme göstergesi, bağlantı özeti ve hız testi düğmesi.
struct InternetHealthDetailView: View {
    var symbol = "network"
    var title = ""
    let content: StatusDetailContent
    var isTesting = false
    /// The live download while a test runs.
    var currentDownloadMbps: Double?
    let onClose: () -> Void
    /// Starts a speed test; nil hides the button.
    var onStartSpeedTest: (() -> Void)?

    private var accent: Color { content.state.tint }

    private var rows: [OfficialWidgetRow] {
        content.rows.filter { row in
            !row.title.isEmpty && !row.value.isEmpty
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            popupHeader

            HStack(alignment: .center, spacing: 22) {
                InternetSpeedGauge(
                    speedMbps: isTesting
                        ? currentDownloadMbps
                        : (currentDownloadMbps ?? internetDownloadSpeed),
                    isTesting: isTesting,
                    accent: accent
                )
                .frame(width: 250, height: 210)

                VStack(alignment: .leading, spacing: 10) {
                    Text(isTesting ? L10n.tr("Bağlantınız ölçülüyor") : L10n.tr("Bağlantı özeti"))
                        .detailFont(size: 16, weight: .bold)
                        .foregroundStyle(WidgetInk.fg(0.92))

                    Text(isTesting
                        ? L10n.tr("Gösterge Fast.com'un anlık indirme sonucunu canlı olarak takip ediyor.")
                        : (content.secondaryText ?? L10n.tr("Yeni bir hız testi başlatabilirsiniz.")))
                        .detailFont(size: 11, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.46))
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 7) {
                        ForEach(Array(rows.prefix(4))) { row in
                            InternetHealthDetailRow(row: row, accent: accent)
                        }
                    }

                    if let onPrimaryAction = onStartSpeedTest {
                        Button(action: onPrimaryAction) {
                            HStack(spacing: 9) {
                                if isTesting {
                                    ProgressView()
                                        .controlSize(.small)
                                        .tint(WidgetInk.fg(1))
                                } else {
                                    Image(systemName: "gauge.with.dots.needle.67percent")
                                }
                                Text(isTesting ? L10n.tr("Hız testi devam ediyor…") : L10n.tr("Hız testi yap"))
                            }
                            .detailFont(size: 12, weight: .bold)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(
                                Capsule()
                                    .fill(accent.opacity(isTesting ? 0.1 : 0.2))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isTesting)
                        .foregroundStyle(accent.opacity(isTesting ? 0.55 : 0.96))
                        .appInteractiveHover()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var internetDownloadSpeed: Double? {
        guard let row = rows.first(where: { $0.id == "download-speed" }) else { return nil }
        let normalized = row.value.replacingOccurrences(of: ",", with: ".")
        let number = normalized.prefix { $0.isNumber || $0 == "." }
        return Double(number)
    }

    private var popupHeader: some View {
        WidgetDetailHeader(
            icon: symbol,
            title: title,
            subtitle: L10n.tr("Ping, paket kaybı ve bağlantı kalitesini gösterir."),
            statusTitle: content.state.title,
            statusIcon: content.state.icon,
            tint: accent,
            onClose: onClose
        )
    }
}

struct InternetHealthDetailRow: View {
    let row: OfficialWidgetRow
    let accent: Color

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Circle()
                .fill(accent.opacity(0.8))
                .frame(width: 6, height: 6)
                .padding(.top, 7)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .detailFont(size: 12, weight: .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(WidgetInk.fg(0.82))
                Text(row.detail ?? row.value)
                    .detailFont(size: 10, weight: .semibold)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(WidgetInk.fg(0.44))
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(WidgetInk.fg(0.045))
        )
    }
}


/// Single source of truth for the Internet Health dial: the arc and needle share
/// the same 270 degree sweep, which opens at the bottom (gap centred on 6 o'clock).
enum InternetSpeedGaugeGeometry {
    /// Sweep of the dial in degrees.
    static let sweepDegrees: Double = 270
    /// Needle angle at zero, measured clockwise from 12 o'clock (lower-left).
    static let startAngleFromTop: Double = -135
    /// SwiftUI `Circle` trim starts at 3 o'clock; this rotation moves it to lower-left.
    static let arcRotationDegrees: Double = 135
    /// Needle length from the hub; its tip stays above the value label even at full sweep.
    static let needleLength: Double = 44

    static func progress(forMbps speedMbps: Double?) -> Double {
        guard let speedMbps, speedMbps.isFinite else { return 0.04 }
        return min(max(log10(max(speedMbps, 1)) / 3, 0.04), 1)
    }

    static func needleAngle(forProgress progress: Double) -> Double {
        startAngleFromTop + min(max(progress, 0), 1) * sweepDegrees
    }

    static func arcTrimEnd(forProgress progress: Double) -> Double {
        sweepDegrees / 360 * min(max(progress, 0), 1)
    }
}

struct InternetSpeedGauge: View {
    let speedMbps: Double?
    let isTesting: Bool
    let accent: Color

    private var settledProgress: Double {
        InternetSpeedGaugeGeometry.progress(forMbps: speedMbps)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isTesting)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate
            let progress = settledProgress
            let sweep = InternetSpeedGaugeGeometry.sweepDegrees / 360

            ZStack {
                Circle()
                    .trim(from: 0, to: sweep)
                    .stroke(WidgetInk.fg(0.07), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                    .rotationEffect(.degrees(InternetSpeedGaugeGeometry.arcRotationDegrees))
                    .padding(8)

                Circle()
                    .trim(from: 0, to: max(InternetSpeedGaugeGeometry.arcTrimEnd(forProgress: progress), 0.001))
                    .stroke(
                        AngularGradient(
                            colors: [accent.opacity(0.38), accent, .mint],
                            center: .center,
                            startAngle: .degrees(0),
                            endAngle: .degrees(InternetSpeedGaugeGeometry.sweepDegrees)
                        ),
                        style: StrokeStyle(lineWidth: 16, lineCap: .round)
                    )
                    .rotationEffect(.degrees(InternetSpeedGaugeGeometry.arcRotationDegrees))
                    .padding(8)
                    .shadow(color: accent.opacity(isTesting ? 0.5 : 0.25), radius: isTesting ? 13 : 7)

                ForEach(0..<9, id: \.self) { tick in
                    Capsule()
                        .fill(WidgetInk.fg(tick <= Int(progress * 8) ? 0.7 : 0.16))
                        .frame(width: 2, height: tick.isMultiple(of: 2) ? 9 : 6)
                        .offset(y: -58)
                        .rotationEffect(.degrees(InternetSpeedGaugeGeometry.startAngleFromTop + Double(tick) * InternetSpeedGaugeGeometry.sweepDegrees / 8))
                }

                let needleLength = InternetSpeedGaugeGeometry.needleLength
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.96), accent],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 4, height: needleLength)
                    .offset(y: -needleLength / 2)
                    .rotationEffect(.degrees(InternetSpeedGaugeGeometry.needleAngle(forProgress: progress)), anchor: .center)
                    .shadow(color: accent.opacity(0.55), radius: 5)

                Circle()
                    .fill(Color(red: 0.08, green: 0.09, blue: 0.1))
                    .frame(width: 20, height: 20)
                    .overlay(Circle().stroke(accent.opacity(0.8), lineWidth: 4))

                VStack(spacing: 2) {
                    Spacer(minLength: 0)
                        .frame(height: 0)
                    if isTesting, speedMbps == nil {
                        Text(verbatim: L10n.tr("BAĞLANIYOR"))
                            .detailFont(size: 10, weight: .heavy)
                            .tracking(1.4)
                            .foregroundStyle(accent)
                        HStack(spacing: 4) {
                            ForEach(0..<3, id: \.self) { index in
                                Circle()
                                    .fill(accent)
                                    .frame(width: 5, height: 5)
                                    .opacity(0.25 + 0.75 * abs(sin(phase * 3 + Double(index))))
                            }
                        }
                    } else {
                        Text(speedNumberText)
                            .detailFont(size: 26, weight: .heavy)
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .foregroundStyle(WidgetInk.fg(0.94))
                            .contentTransition(.numericText(value: speedMbps ?? 0))
                        Text(verbatim: "Mbps")
                            .detailFont(size: 10, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.5))
                        Text(isTesting ? L10n.tr("CANLI İNDİRME") : L10n.tr("İNDİRME"))
                            .detailFont(size: 8, weight: .bold)
                            .tracking(1.2)
                            .foregroundStyle(isTesting ? AnyShapeStyle(accent.opacity(0.9)) : AnyShapeStyle(WidgetInk.fg(0.34)))
                    }
                }
                .frame(width: 96)
                .offset(y: 62)
            }
            .padding(10)
            .animation(.spring(response: 0.48, dampingFraction: 0.82), value: speedMbps)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isTesting ? L10n.tr("İnternet hızı ölçülüyor") : L10n.tr("İndirme hızı \(speedText)"))
    }

    private var speedNumberText: String {
        guard let speedMbps else { return "—" }
        return String(format: speedMbps >= 100 ? "%.0f" : "%.1f", speedMbps)
    }

    private var speedText: String {
        guard let speedMbps else { return "— Mbps" }
        return String(format: speedMbps >= 100 ? "%.0f Mbps" : "%.1f Mbps", speedMbps)
    }
}
