import Charts
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

private let islandSuccessColor = WidgetSurfaceMetrics.headerIconColor

/// What the Power Center detail shows: the strings and series the old hero carried.
struct PowerCenterDetailHero: Equatable {
    var primaryValue = "--"
    var inputValue = L10n.tr("Bilinmiyor")
    var outputValue = L10n.tr("Bilinmiyor")
    var batteryValue = "--"
    var batteryTimeRemainingValue = L10n.tr("Süre belirlenemedi")
    var history: PowerHistory.NormalizedPoints?
    var insight: PowerInsight?
}

/// One line of the "most used" list (an app and its estimated watts).
struct PowerCenterProcessLine: Equatable, Identifiable {
    let id: String
    let title: String
    let value: String
    let detail: String?

    init(id: String? = nil, title: String, value: String, detail: String? = nil) {
        self.id = id ?? "\(title)-\(value)-\(detail ?? "")"
        self.title = title
        self.value = value
        self.detail = detail
    }
}

enum PowerCenterDetailData {
    static func hero(metrics: PowerMetrics?, history: PowerHistory) -> PowerCenterDetailHero {
        guard let metrics else { return PowerCenterDetailHero() }
        return PowerCenterDetailHero(
            primaryValue: instantWatts(metrics),
            inputValue: approximateWatts(metrics.incomingWatts, emptyText: L10n.tr("Yok")),
            outputValue: approximateWatts(metrics.systemLoadWatts, emptyText: L10n.tr("Bilinmiyor")),
            batteryValue: metrics.batteryPercent.map { L10n.tr("%\($0)") } ?? L10n.tr("Bilinmiyor"),
            batteryTimeRemainingValue: PowerMetricsFormatter.batteryTimeRemaining(for: metrics),
            history: history.normalizedPoints(),
            insight: PowerInsight.make(from: metrics, history: history)
        )
    }

    static func processLines(_ estimates: [ProcessPowerEstimate]) -> [PowerCenterProcessLine] {
        estimates.prefix(5).map { estimate in
            PowerCenterProcessLine(
                title: estimate.name,
                value: approximateWatts(estimate.estimatedWatts, emptyText: L10n.tr("Bilinmiyor")),
                detail: L10n.tr("%\(oneDecimal(estimate.cpuPercent)) CPU")
            )
        }
    }

    static func approximateWatts(_ value: Double?, emptyText: String) -> String {
        guard let value else { return emptyText }
        return L10n.tr("~\(oneDecimal(value)) W")
    }

    private static func instantWatts(_ metrics: PowerMetrics) -> String {
        guard let watts = metrics.batteryWatts else { return "--" }
        let sign: String
        if watts > 0 {
            sign = "+"
        } else if watts < 0 {
            sign = "-"
        } else {
            sign = metrics.isCharging ? "+" : "-"
        }
        return L10n.tr("\(sign)\(oneDecimal(abs(watts))) W")
    }

    static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }
}

struct IslandPowerFlowDonut: View {
    let inputValue: String
    let outputValue: String
    let primaryValue: String

    private struct Segment: Identifiable {
        let id: String
        let value: Double
        let color: Color
    }

    private var segments: [Segment] {
        [
            Segment(id: "input", value: max(watts(from: inputValue) ?? 0, 0), color: .cyan),
            Segment(id: "output", value: max(watts(from: outputValue) ?? 0, 0), color: .orange)
        ]
    }

    private var hasPowerData: Bool {
        segments.contains { $0.value > 0 }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(WidgetInk.fg(0.055), lineWidth: 10)

            if hasPowerData {
                Chart(segments) { segment in
                    SectorMark(
                        angle: .value(L10n.tr("Güç"), segment.value),
                        innerRadius: .ratio(0.68),
                        angularInset: 2
                    )
                    .cornerRadius(5)
                    .foregroundStyle(segment.color.gradient)
                }
                .chartLegend(.hidden)
            }

            Text(primaryValue)
                .detailWidgetFont(size: 14, weight: .bold)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.52)
                .foregroundStyle(WidgetInk.fg(0.94))
                .padding(10)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Anlık güç"))
        .accessibilityValue(L10n.tr("\(primaryValue), giren \(inputValue), çıkan \(outputValue)"))
    }

    private func watts(from text: String) -> Double? {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        let number = normalized.split { character in
            !character.isNumber && character != "." && character != "-"
        }.first
        return number.flatMap { Double($0) }.map(abs)
    }
}

struct IslandPowerDetailPopup: View {
    let hero: PowerCenterDetailHero
    let processes: [PowerCenterProcessLine]
    let processCount: Int
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            HStack(alignment: .top, spacing: 18) {
                powerOverview
                    .frame(width: 330, alignment: .topLeading)
                    .frame(maxHeight: .infinity, alignment: .top)

                Divider()
                    .overlay(WidgetInk.fg(0.08))

                processOverview
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(18)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "bolt.fill")
                .widgetFont(size: 14, weight: .bold)
                .foregroundStyle(islandSuccessColor)

            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.tr("Güç Merkezi"))
                    .detailTitleFont(size: 17, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(1))
                Text(L10n.tr("Enerji akışı ve uygulama tüketimi"))
                    .detailWidgetFont(size: 10, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.42))
            }

            Spacer(minLength: 0)

            statusBadge
            closeButton
        }
    }

    private var powerOverview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 16) {
                IslandPowerFlowDonut(
                    inputValue: hero.inputValue,
                    outputValue: hero.outputValue,
                    primaryValue: hero.primaryValue
                )
                .frame(width: 104, height: 104)

                VStack(alignment: .leading, spacing: 7) {
                    Text(hero.insight?.title ?? L10n.tr("Güç durumu"))
                        .detailWidgetFont(size: 15, weight: .bold)
                        .foregroundStyle(insightTint.opacity(0.94))

                    Text(hero.insight?.detail ?? L10n.tr("Anlık güç verileri toplanıyor."))
                        .detailWidgetFont(size: 10, weight: .semibold)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(WidgetInk.fg(0.48))

                    if let trend = hero.insight?.trend {
                        Label(trend, systemImage: "chart.line.uptrend.xyaxis")
                            .detailWidgetFont(size: 10, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.62))
                    }
                }
            }

            HStack(spacing: 0) {
                powerFlowMetric(title: L10n.tr("Giren"), value: hero.inputValue, tint: .cyan)
                metricDivider
                powerFlowMetric(title: L10n.tr("Çıkan"), value: hero.outputValue, tint: .orange)
                metricDivider
                powerFlowMetric(title: L10n.tr("Pil"), value: hero.batteryValue, tint: .mint)
                metricDivider
                powerFlowMetric(title: L10n.tr("Tahmini"), value: hero.batteryTimeRemainingValue, tint: nil)
            }

            powerBalance

            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(L10n.tr("GÜÇ AKIŞI"))
                        .detailWidgetFont(size: 10, weight: .bold)
                        .tracking(0.8)
                        .foregroundStyle(WidgetInk.fg(0.42))
                    Spacer()
                    chartLegend(.cyan, L10n.tr("Giren"))
                    chartLegend(.orange, L10n.tr("Çıkan"))
                    chartLegend(.green, L10n.tr("Batarya"))
                }

                IslandPowerDetailChart(points: hero.history)
                    .frame(minHeight: 96, maxHeight: 170)

                HStack {
                    Text(L10n.tr("ÖNCE"))
                    Spacer()
                    Text(L10n.tr("SON ÖLÇÜM"))
                }
                .detailWidgetFont(size: 10, weight: .bold)
                .tracking(0.6)
                .foregroundStyle(WidgetInk.fg(0.42))
            }
        }
    }

    private var powerBalance: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: balanceIcon)
                    .foregroundStyle(balanceTint.opacity(0.9))
                Text(balanceTitle)
                    .foregroundStyle(WidgetInk.fg(0.72))
                Spacer(minLength: 6)
                Text(balanceDetail)
                    .monospacedDigit()
                    .foregroundStyle(balanceTint.opacity(0.86))
            }
            .detailWidgetFont(size: 10, weight: .bold)

            GeometryReader { proxy in
                let macWidth = proxy.size.width * macPowerFraction
                HStack(spacing: 2) {
                    Capsule()
                        .fill(Color.orange.opacity(0.72))
                        .frame(width: max(3, macWidth - 1))
                    Capsule()
                        .fill(islandSuccessColor.opacity(0.68))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipShape(Capsule())
                .background(Capsule().fill(WidgetInk.fg(0.055)))
            }
            .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(L10n.tr("Enerji dengesi, \(balanceTitle), \(balanceDetail)")))
    }

    private var processOverview: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("En Çok Kullananlar"))
                        .detailWidgetFont(size: 13, weight: .bold)
                        .foregroundStyle(WidgetInk.fg(0.88))
                    Text(L10n.tr("Tahmini uygulama payı"))
                        .detailWidgetFont(size: 10, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.5))
                }
                Spacer(minLength: 4)
                Text("\(processCount)")
                    .detailWidgetFont(size: 10, weight: .bold)
                    .monospacedDigit()
                    .foregroundStyle(WidgetInk.fg(0.48))
            }

            if processes.isEmpty {
                Label(L10n.tr("Uygulama verisi bekleniyor"), systemImage: "hourglass")
                    .detailWidgetFont(size: 10, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.42))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(processes.prefix(5).enumerated()), id: \.element.id) { index, process in
                        VStack(spacing: 5) {
                            IslandProcessRow(process: process)
                                .frame(height: 36)
                            GeometryReader { proxy in
                                Capsule()
                                    .fill(WidgetInk.fg(0.055))
                                    .overlay(alignment: .leading) {
                                        Capsule()
                                            .fill(islandSuccessColor.opacity(0.68 - Double(index) * 0.09))
                                            .frame(width: proxy.size.width * processBarFraction(for: process))
                                    }
                            }
                            .frame(height: 3)
                        }
                        .padding(.vertical, 5)
                    }
                }
            }

            Spacer(minLength: 0)

            Label(L10n.tr("Değerler CPU yükünden tahmin edilir"), systemImage: "info.circle")
                .detailWidgetFont(size: 10, weight: .semibold)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(WidgetInk.fg(0.46))
        }
    }

    private func powerFlowMetric(title: String, value: String, tint: Color?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .detailWidgetFont(size: 10, weight: .bold)
                .foregroundStyle(tint.map { AnyShapeStyle($0.opacity(0.72)) } ?? AnyShapeStyle(WidgetInk.fg(0.72)))
            Text(value)
                .detailWidgetFont(size: 12, weight: .bold)
                .monospacedDigit()
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(WidgetInk.fg(0.9))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(L10n.tr("\(title), \(value)")))
    }

    private var metricDivider: some View {
        Rectangle()
            .fill(WidgetInk.fg(0.08))
            .frame(width: 1, height: 30)
            .padding(.horizontal, 7)
    }

    private var statusBadge: some View {
        Label(L10n.tr("Anlık"), systemImage: insightIcon)
            .detailWidgetFont(size: 10, weight: .bold)
            .lineLimit(1)
            .truncationMode(.tail)
            
            .foregroundStyle(insightTint.opacity(0.92))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay {
                Capsule().stroke(insightTint.opacity(0.24), lineWidth: 1)
            }
    }

    private func chartLegend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(title)
                .detailWidgetFont(size: 10, weight: .semibold)
                .foregroundStyle(WidgetInk.fg(0.55))
        }
    }

    private func processBarFraction(for process: PowerCenterProcessLine) -> CGFloat {
        guard let value = watts(from: process.value),
              let maximum = processes.compactMap({ watts(from: $0.value) }).max(),
              maximum > 0 else { return 0.08 }
        return max(0.08, min(1, value / maximum))
    }

    private var inputWatts: Double? { watts(from: hero.inputValue) }
    private var outputWatts: Double? { watts(from: hero.outputValue) }

    private var macPowerFraction: CGFloat {
        guard let inputWatts, inputWatts > 0, let outputWatts else { return 1 }
        return min(1, max(0.04, outputWatts / inputWatts))
    }

    private var balanceTitle: String {
        guard let inputWatts, inputWatts > 0 else { return L10n.tr("Batarya Mac’i besliyor") }
        guard let outputWatts else { return L10n.tr("Enerji dengesi ölçülüyor") }
        if outputWatts > inputWatts + 0.5 { return L10n.tr("Adaptör + batarya birlikte") }
        if inputWatts > outputWatts + 0.5 { return L10n.tr("Artan güç bataryaya gidiyor") }
        return L10n.tr("Gelen güç tüketimi karşılıyor")
    }

    private var balanceDetail: String {
        guard let inputWatts, let outputWatts else { return "--" }
        let difference = inputWatts - outputWatts
        if abs(difference) < 0.5 { return L10n.tr("Dengede") }
        let amount = String(format: "%.1f", abs(difference))
        return difference > 0
            ? L10n.tr("≈ \(amount) W artıyor")
            : L10n.tr("≈ \(amount) W eksik")
    }

    private var balanceIcon: String {
        guard let inputWatts, inputWatts > 0 else { return "battery.75percent" }
        guard let outputWatts else { return "arrow.left.arrow.right" }
        return inputWatts >= outputWatts ? "battery.badge.plus" : "bolt.trianglebadge.exclamationmark.fill"
    }

    private var balanceTint: Color {
        guard let inputWatts, inputWatts > 0 else { return .orange }
        guard let outputWatts else { return .cyan }
        return inputWatts + 0.5 >= outputWatts ? islandSuccessColor : .orange
    }

    private func watts(from text: String) -> Double? {
        let normalized = text.replacingOccurrences(of: ",", with: ".")
        let number = normalized.split { character in
            !character.isNumber && character != "." && character != "-"
        }.first
        return number.flatMap { Double($0) }.map(abs)
    }

    private var insightTint: Color {
        switch hero.insight?.level {
        case .good: return islandSuccessColor
        case .warning: return .yellow
        case .critical: return .red
        case .neutral, .none: return .cyan
        }
    }

    private var insightIcon: String {
        switch hero.insight?.level {
        case .good: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .critical: return "bolt.trianglebadge.exclamationmark.fill"
        case .neutral, .none: return "waveform.path.ecg"
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .widgetFont(size: 12, weight: .bold)
                .frame(width: 34, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .widgetInteractiveHover()
        .foregroundStyle(WidgetInk.fg(0.76))
        .background(Circle().fill(WidgetInk.fg(0.08)))
    }
}

private struct IslandPowerDetailChart: View {
    let points: PowerHistory.NormalizedPoints?

    private struct Point: Identifiable {
        let id: String
        let series: String
        let x: Double
        let y: Double
    }

    private var chartPoints: [Point] {
        guard let points else { return [] }
        return makePoints(points.incoming, seriesID: "incoming", series: L10n.tr("Giren"))
            + makePoints(points.systemLoad, seriesID: "load", series: L10n.tr("Çıkan"))
            + makePoints(points.battery, seriesID: "battery", series: L10n.tr("Batarya"))
    }

    var body: some View {
        Chart(chartPoints) { point in
            if point.id.hasPrefix("battery-") {
                AreaMark(
                    x: .value(L10n.tr("Zaman"), point.x),
                    y: .value(L10n.tr("Güç"), point.y)
                )
                .foregroundStyle(
                    LinearGradient(
                        colors: [islandSuccessColor.opacity(0.22), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }

            LineMark(
                x: .value(L10n.tr("Zaman"), point.x),
                y: .value(L10n.tr("Güç"), point.y),
                series: .value(L10n.tr("Seri"), point.series)
            )
            .foregroundStyle(by: .value(L10n.tr("Seri"), point.series))
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.catmullRom)
        }
        .chartForegroundStyleScale([
            L10n.tr("Giren"): Color.cyan,
            L10n.tr("Çıkan"): Color.orange,
            L10n.tr("Batarya"): islandSuccessColor
        ])
        .chartXScale(domain: 0...1)
        .chartYScale(domain: -1.15...1.15)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(values: [-1, 0, 1]) { _ in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 0.7, dash: [3, 4]))
                    .foregroundStyle(WidgetInk.fg(0.08))
            }
        }
        .chartLegend(.hidden)
        .chartPlotStyle { plot in
            plot
                .background(WidgetInk.fg(0.025))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .overlay {
            if chartPoints.isEmpty {
                Text(L10n.tr("Güç geçmişi hazırlanıyor"))
                    .detailWidgetFont(size: 10, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.46))
            }
        }
        .accessibilityLabel(L10n.tr("Son güç akışı grafiği"))
    }

    private func makePoints(_ source: [PowerHistory.NormalizedPoint], seriesID: String, series: String) -> [Point] {
        source.enumerated().map { index, point in
            Point(id: "\(seriesID)-\(index)", series: series, x: point.x, y: point.y)
        }
    }
}

struct IslandProcessRow: View {
    let process: PowerCenterProcessLine

    var body: some View {
        HStack(spacing: 8) {
            IslandProcessIcon(title: process.title)

            Text(process.title)
                .detailWidgetFont(size: 12, weight: .semibold)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(WidgetInk.fg(0.8))

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 1) {
                Text(process.value)
                    .detailWidgetFont(size: 12, weight: .semibold)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(WidgetInk.fg(0.9))

                Text(process.detail ?? "")
                    .detailWidgetFont(size: 10, weight: .semibold)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(WidgetInk.fg(0.56))
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(2)
        }
    }
}

struct IslandProcessIcon: View {
    let title: String

    private static func symbol(for title: String) -> String? {
        let name = title.lowercased()
        if name.contains("windowserver") { return "macwindow" }
        if name.contains("xcode") { return "hammer.fill" }
        if name.contains("trustd") || name.contains("security") { return "checkmark.shield.fill" }
        if name.contains("kernel") { return "cpu" }
        if name.contains("finder") { return "folder.fill" }
        if name.contains("safari") { return "safari.fill" }
        if name.contains("chrome") || name.contains("firefox") { return "globe" }
        if name.contains("terminal") || name.contains("iterm") { return "terminal.fill" }
        return nil
    }

    var body: some View {
        ZStack {
            if title.localizedCaseInsensitiveContains("slack") {
                SlackGlyph()
            } else if title.localizedCaseInsensitiveContains("edge") {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [.cyan, .blue, .green],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(verbatim: L10n.tr("e"))
                    .detailWidgetFont(size: 16, weight: .bold)
                    .foregroundStyle(.black.opacity(0.58))
            } else if let symbol = Self.symbol(for: title) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(WidgetInk.fg(0.09))
                Image(systemName: symbol)
                    .widgetFont(size: 12, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.78))
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(WidgetInk.fg(0.08))
                Text(String(title.prefix(1)).uppercased())
                    .detailWidgetFont(size: 11, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.72))
            }
        }
        .frame(width: 26, height: 26)
    }
}

struct SlackGlyph: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(Color.red).frame(width: 7, height: 16).offset(x: -5, y: -2)
            RoundedRectangle(cornerRadius: 3).fill(Color.blue).frame(width: 16, height: 7).offset(x: 2, y: -7)
            RoundedRectangle(cornerRadius: 3).fill(Color.yellow).frame(width: 7, height: 16).offset(x: 5, y: 2)
            RoundedRectangle(cornerRadius: 3).fill(Color.green).frame(width: 16, height: 7).offset(x: -2, y: 7)
        }
    }
}
