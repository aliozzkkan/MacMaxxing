import Charts
import MacMaxxingCore
import SwiftUI

// Component Kit parts. They draw content only — never the card's surface, border,
// corner or shadow. Inner surfaces appear only on interactive targets, chart canvases and `panel` groups.
// Every text truncates so recipe content cannot push past the safe inset: on one line,
// except `body` text (sentences such as a short commentary), which wraps to two lines.

/// Liquid Glass type and mark policy shared by every kit part, so packages read as one family:
/// default-design SF, light/medium hero numerals, quiet regular labels, neutral icons and labels
/// (the accent colour is kept for data marks only). `.solid` keeps the rounded bold look.
extension WidgetCardSurfaceStyle {
    var design: Font.Design { self == .glass ? .default : .rounded }
    func weight(solid: Font.Weight, glass: Font.Weight) -> Font.Weight { self == .glass ? glass : solid }
}

struct ComponentKitText: View {
    static func lineLimit(for style: WidgetTextStyle) -> Int {
        style == .body ? 2 : 1
    }

    static func minimumScale(for style: WidgetTextStyle) -> CGFloat {
        switch style {
        case .hero: 0.4
        case .value: 0.5
        case .title: 0.8
        case .body, .caption: 1
        }
    }

    /// Point size of a style, before the widget's text-size preference.
    static func pointSize(for style: WidgetTextStyle) -> CGFloat {
        switch style {
        case .hero: 34
        case .title: 15
        case .value: 20
        case .body: 11
        case .caption: WidgetSurfaceMetrics.bodyFontSize
        }
    }

    let text: String
    let style: WidgetTextStyle
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        Text(verbatim: text)
            .widgetFont(size: size, weight: weight, design: surfaceStyle.design)
            .monospacedDigit()
            .lineLimit(Self.lineLimit(for: style))
            .truncationMode(.tail)
            // Only large styles may shrink; small text truncates to stay readable.
            .minimumScaleFactor(Self.minimumScale(for: style))
            .foregroundStyle(WidgetInk.fg(opacity))
            // Descenders ("g", "ğ", "y") at larger text sizes stay inside the part's frame.
            .padding(.bottom, 1)
    }

    private var size: CGFloat { Self.pointSize(for: style) }

    private var weight: Font.Weight {
        if surfaceStyle == .glass {
            switch style {
            case .hero: return .light
            case .title, .value: return .medium
            case .body, .caption: return .regular
            }
        }
        switch style {
        case .hero, .title, .value: return .bold
        case .body, .caption: return .semibold
        }
    }

    private var opacity: Double {
        switch style {
        case .hero, .title, .value: 0.96
        case .body: 0.78
        case .caption: 0.46
        }
    }
}

struct ComponentKitValue: View {
    let label: String
    let value: String
    let unit: String?
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value)
                    .widgetFont(size: 14, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                    .monospacedDigit()
                    .foregroundStyle(WidgetInk.fg(0.9))
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
                if let unit, !unit.isEmpty {
                    Text(verbatim: unit)
                        .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                        .foregroundStyle(WidgetInk.fg(0.46))
                }
            }
            Text(verbatim: label)
                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                .foregroundStyle(WidgetInk.fg(0.42))
        }
        .lineLimit(1)
        .truncationMode(.tail)
        // Keeps descenders of the small label (for example "ğ", "y") inside the part's frame,
        // so a value pinned to the bottom of a card stays clear of the safe inset.
        .padding(.bottom, 1)
        .accessibilityElement(children: .combine)
    }
}

struct ComponentKitSymbol: View {
    let name: String
    let accent: WidgetAccentRole
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        Image(systemName: name)
            .widgetFont(size: 13, weight: surfaceStyle.weight(solid: .semibold, glass: .regular))
            .foregroundStyle(surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.6)) : AnyShapeStyle(accent.color(actionColor: actionColor)))
            .accessibilityHidden(true)
    }
}

private struct WidgetContentExpandedKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// True on tiles with at least three rows and three columns and in detail popups: parts that can scale
    /// (the `ring`) then grow with the room they get instead of staying at their compact size.
    var widgetContentExpanded: Bool {
        get { self[WidgetContentExpandedKey.self] }
        set { self[WidgetContentExpandedKey.self] = newValue }
    }
}

/// Circular capacity gauge, matching the dashboard's `accessoryCircularCapacity` ring.
/// It is 52 pt on compact tiles; on expanded ones (`widgetContentExpanded`: 3x3 and larger, detail) it grows with
/// the room it is given (up to `maxDiameter`), scaling its stroke and text with it.
struct ComponentKitRing: View {
    static let diameter: CGFloat = 60
    static let maxDiameter: CGFloat = 132
    let label: String
    let fraction: Double
    let accent: WidgetAccentRole
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetContentExpanded) private var expanded
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        GeometryReader { proxy in
            gauge(diameter: min(proxy.size.width, proxy.size.height))
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(minWidth: expanded ? 84 : Self.diameter, maxWidth: expanded ? Self.maxDiameter : Self.diameter, minHeight: expanded ? 84 : Self.diameter, maxHeight: expanded ? Self.maxDiameter : Self.diameter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: ComponentKitFormat.percent(fraction)))
    }

    private func gauge(diameter: CGFloat) -> some View {
        let tint = accent.color(actionColor: actionColor)
        let scale = max(1, diameter / Self.diameter)
        let stroke = (surfaceStyle == .glass ? 3.5 : 5) * min(scale, 1.9)
        // Free space inside the stroke; the text box stays well within it so it never touches the ring.
        let hole = max(diameter - stroke * 2 - 2, 0)
        let trimmedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return ZStack {
            Circle().stroke(WidgetInk.fg(surfaceStyle == .glass ? 0.07 : 0.10), lineWidth: stroke)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(verbatim: ComponentKitFormat.percent(fraction))
                    .widgetFont(size: 11 * min(scale, 2), weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                    .monospacedDigit()
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(WidgetInk.fg(0.9))
                // An empty label would still take a line and push the percentage above the centre.
                if !trimmedLabel.isEmpty {
                    Text(verbatim: trimmedLabel)
                        .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize * min(scale, 1.4), weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(WidgetInk.fg(0.48))
                }
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .multilineTextAlignment(.center)
            .frame(maxWidth: hole * 0.78, maxHeight: hole * 0.78)
        }
        // The stroke is centred on the circle: keep its outer half (plus antialiasing) inside the frame.
        .padding(stroke / 2 + 1)
        .frame(width: diameter, height: diameter)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Labelled progress row, matching the dashboard's ranked metric rows.
struct ComponentKitBar: View {
    let label: String
    let fraction: Double
    let accent: WidgetAccentRole
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        HStack(spacing: 7) {
            Text(verbatim: label)
                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                .foregroundStyle(WidgetInk.fg(surfaceStyle == .glass ? 0.5 : 0.7))
                .frame(width: 48, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(WidgetInk.fg(surfaceStyle == .glass ? 0.06 : 0.07))
                    Capsule()
                        .fill(accent.color(actionColor: actionColor).opacity(0.82))
                        .frame(width: proxy.size.width * min(max(fraction, 0.04), 1))
                }
            }
            .frame(height: surfaceStyle == .glass ? 4 : 5)
            Text(verbatim: ComponentKitFormat.percent(fraction))
                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                .monospacedDigit()
                .foregroundStyle(WidgetInk.fg(0.86))
                .frame(minWidth: 34, alignment: .trailing)
        }
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(Text(verbatim: ComponentKitFormat.percent(fraction)))
    }
}

/// Title/value list. Shows as many leading rows as fit the available height.
/// An element's optional `detail` string is drawn as a second, quieter line under the title
/// (measurement details such as a load average or free space).
struct ComponentKitRows: View {
    struct Row: Identifiable {
        let id: Int
        let title: String
        let value: String
        var detail: String?
    }

    let rows: [Row]
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    static func rows(_ items: [JSONValue], titleField: String, valueField: String, locale: [String: String]) -> [Row] {
        items.enumerated().map { index, item in
            let detail = item["detail"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
            return Row(
                id: index,
                title: WidgetBindingResolver.string("{{state.\(titleField)}}", state: item, locale: locale),
                value: WidgetBindingResolver.string("{{state.\(valueField)}}", state: item, locale: locale),
                detail: detail?.isEmpty == false ? detail : nil
            )
        }
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            ForEach(Array(stride(from: rows.count, through: 1, by: -1)), id: \.self) { count in
                list(Array(rows.prefix(count)))
            }
        }
    }

    private func list(_ visible: [Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(visible) { row in
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: row.title)
                            .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                            .foregroundStyle(WidgetInk.fg(0.5))
                        Spacer(minLength: 4)
                        Text(verbatim: row.value)
                            .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                            .monospacedDigit()
                            .foregroundStyle(WidgetInk.fg(0.88))
                    }
                    if let detail = row.detail {
                        Text(verbatim: detail)
                            .widgetFont(size: 9, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                            .foregroundStyle(WidgetInk.fg(0.34))
                    }
                }
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(height: row.detail == nil ? 22 : 34)
                .accessibilityElement(children: .combine)
                if row.id != visible.last?.id {
                    Rectangle().fill(WidgetInk.fg(surfaceStyle == .glass ? 0.05 : 0.065)).frame(height: surfaceStyle == .glass ? 0.5 : 1)
                }
            }
        }
    }
}

/// Line or bar chart bound to an array in state.
///
/// - `line`: each element is an object of numbers. `t` (when numeric) is the x value,
///   otherwise the element index is used; every other numeric key is one series. A series
///   is labelled with `t.<key>` from the package locale when present, else the key itself.
/// - `bar`: each element is `{ "label": String, "value": Number }`, drawn as horizontal bars.
/// When `isLive` is true the chart shows the shared "Anlık" label (AGENTS.md chart rule).
/// A line chart without real history (fewer than two distinct x values) never draws an
/// empty or fake series: it falls back to a live snapshot — bars of the latest element's
/// values with the "Anlık" label, or only the label and a waiting message when there is none.
struct ComponentKitChart: View {
    struct LinePoint: Identifiable {
        var id: String { "\(series)-\(index)" }
        let index: Int
        let series: String
        let x: Double
        let y: Double
    }

    struct BarPoint: Identifiable {
        let id: Int
        let label: String
        let value: Double
        var unit: String = ""
    }

    nonisolated static var liveLabel: String { L10n.tr("Anlık") }

    let kind: WidgetChartKind
    let series: JSONValue?
    let isLive: Bool
    let locale: [String: String]
    let accent: WidgetAccentRole
    /// Named, ordered series (`seriesInfo`). Empty: every numeric key is a series, labelled by locale/key.
    var info: [WidgetChartSeries] = []
    var legend = false
    var accessibilityText = ""
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetContentExpanded) private var expanded
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    /// The y range: percent charts keep 0...100; negatives are never clipped.
    nonisolated static func yDomain(_ points: [LinePoint], fitsToData: Bool = false) -> ClosedRange<Double> {
        let low = points.map(\.y).min() ?? 0
        let high = points.map(\.y).max() ?? 0
        if fitsToData {
            // Temperatures and other values that are not percentages: a padded range around the data.
            let padding = max((high - low) * 0.15, 1)
            return (low - padding)...(high + padding)
        }
        let lower = low < 0 ? low * 1.1 : 0
        var upper = high <= 100 && low >= 0 ? 100 : max(high, 0) * 1.1
        if upper <= lower { upper = lower + 1 }
        return lower...upper
    }

    nonisolated static func linePoints(_ value: JSONValue?, keys: [String] = []) -> [LinePoint] {
        guard case .array(let items) = value else { return [] }
        var points: [LinePoint] = []
        for (index, item) in items.enumerated() {
            guard case .object(let fields) = item else { continue }
            let x = fields["t"]?.doubleValue ?? Double(index)
            for (key, field) in fields.sorted(by: { $0.key < $1.key }) where key != "t" && (keys.isEmpty || keys.contains(key)) {
                guard let y = field.doubleValue, y.isFinite else { continue }
                points.append(LinePoint(index: index, series: key, x: x, y: y))
            }
        }
        return points
    }

    /// True when the points span at least two distinct x values (a real time series).
    nonisolated static func hasHistory(_ points: [LinePoint]) -> Bool {
        Set(points.map(\.x)).count >= 2
    }

    /// The latest element's series values, used as a live snapshot when there is no history.
    nonisolated static func snapshotBars(
        _ points: [LinePoint], locale: [String: String], info: [WidgetChartSeries] = []
    ) -> [BarPoint] {
        guard let latest = points.map(\.x).max() else { return [] }
        return points.filter { $0.x == latest }.enumerated().map { offset, point in
            let meta = info.first { $0.key == point.series }
            let label = meta.flatMap { $0.label.isEmpty ? nil : $0.label } ?? locale[point.series] ?? point.series
            return BarPoint(id: offset, label: label, value: point.y, unit: meta?.unit ?? "")
        }
    }

    nonisolated static func barPoints(_ value: JSONValue?) -> [BarPoint] {
        guard case .array(let items) = value else { return [] }
        return items.enumerated().compactMap { index, item in
            guard let value = item["value"]?.doubleValue, value.isFinite else { return nil }
            return BarPoint(id: index, label: item["label"]?.stringValue ?? "", value: value)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsLiveLabel || showsLegend {
                captionRow
            }
            switch kind {
            case .line:
                if isSnapshot {
                    barChart(Self.snapshotBars(Self.linePoints(series, keys: info.map(\.key)), locale: locale, info: info))
                } else {
                    lineChart
                }
            case .bar:
                barChart(Self.barPoints(series))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: accessibilityText.isEmpty ? defaultAccessibility : accessibilityText))
    }

    /// Series names with their latest values, so VoiceOver reads more than "chart".
    private var defaultAccessibility: String {
        switch kind {
        case .bar:
            return Self.barPoints(series).map { "\($0.label) \(Self.number($0.value))" }.joined(separator: ", ")
        case .line:
            let points = Self.linePoints(series, keys: info.map(\.key))
            guard let latest = points.map(\.x).max() else { return "" }
            return points.filter { $0.x == latest }.map {
                "\(displayName($0.series)) \(Self.number($0.y))\(unit($0.series))"
            }.joined(separator: ", ")
        }
    }

    nonisolated private static func number(_ value: Double) -> String {
        WidgetBindingResolver.string("{{state}}", state: .number(value), locale: [:])
    }

    private func displayName(_ key: String) -> String {
        info.first { $0.key == key }.flatMap { $0.label.isEmpty ? nil : $0.label } ?? locale[key] ?? key
    }

    private func unit(_ key: String) -> String {
        let unit = info.first { $0.key == key }?.unit ?? ""
        return unit.isEmpty ? "" : " \(unit)"
    }

    /// A line chart without real history is shown as a live snapshot.
    private var isSnapshot: Bool { kind == .line && !Self.hasHistory(Self.linePoints(series, keys: info.map(\.key))) }
    private var showsLiveLabel: Bool { isLive || isSnapshot }
    private var showsLegend: Bool { kind == .line && !isSnapshot && (legend || seriesNames.count > 1) }

    private var captionRow: some View {
        HStack(spacing: 8) {
            if showsLegend {
                ForEach(Array(seriesNames.enumerated()), id: \.offset) { index, name in
                    HStack(spacing: 4) {
                        Circle().fill(colors[index]).frame(width: 5, height: 5)
                        Text(verbatim: displayName(name) + unit(name))
                            .foregroundStyle(WidgetInk.fg(0.5))
                    }
                }
            }
            Spacer(minLength: 4)
            if showsLiveLabel {
                Text(verbatim: Self.liveLabel)
                    .tracking(0.6)
                    .foregroundStyle(WidgetInk.fg(0.5))
            }
        }
        .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
        .lineLimit(1)
        .truncationMode(.tail)
    }

    private var lineChart: some View {
        // Epoch-second x values (about 1.7e9) lose their spacing in the renderer's single-precision
        // maths, which collapses a minutes-long history into a vertical sliver. Plot offsets from the
        // first sample instead; only the shape of the series matters.
        let raw = Self.linePoints(series, keys: info.map(\.key))
        let origin = raw.map(\.x).min() ?? 0
        let points = raw.map { LinePoint(index: $0.index, series: $0.series, x: $0.x - origin, y: $0.y) }
        return Chart(points) { point in
            // Liquid Glass: a soft area under each line (unstacked, so series do not add up).
            if surfaceStyle == .glass {
                AreaMark(
                    x: .value(L10n.tr("Zaman"), point.x),
                    y: .value(L10n.tr("Değer"), point.y),
                    series: .value(L10n.tr("Seri"), point.series),
                    stacking: .unstacked
                )
                .foregroundStyle(by: .value(L10n.tr("Seri"), point.series))
                .interpolationMethod(.monotone)
                .opacity(0.14)
            }
            LineMark(
                x: .value(L10n.tr("Zaman"), point.x),
                y: .value(L10n.tr("Değer"), point.y),
                series: .value(L10n.tr("Seri"), point.series)
            )
            .foregroundStyle(by: .value(L10n.tr("Seri"), point.series))
            .interpolationMethod(.monotone)
            .lineStyle(StrokeStyle(lineWidth: surfaceStyle == .glass ? 1.5 : 2, lineCap: .round, lineJoin: .round))
        }
        .chartForegroundStyleScale(domain: seriesNames, range: colors)
        .chartYScale(domain: Self.yDomain(points, fitsToData: fitsToData))
        .chartLegend(.hidden)
        .chartXAxis(.hidden)
        .chartYAxis {
            // Roomy tiles (and detail) get a 0/50/100 percent scale for unitless (percent) charts, so the lines can be read.
            if showsPercentAxis(points) {
                AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                    AxisGridLine(stroke: surfaceStyle == .glass ? StrokeStyle(lineWidth: 0.5) : StrokeStyle(lineWidth: 0.6, dash: [2, 4]))
                        .foregroundStyle(WidgetInk.fg(surfaceStyle == .glass ? 0.07 : 0.10))
                    AxisValueLabel {
                        if let percent = value.as(Double.self) {
                            Text(verbatim: "\(Int(percent))%")
                                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                                .foregroundStyle(WidgetInk.fg(0.5))
                        }
                    }
                }
            }
        }
        .chartPlotStyle { plotSurface($0) }
        .frame(minHeight: 36)
        // Keeps the plot's antialiased edge inside the part's frame (and so the safe inset); the
        // 0% and 100% labels are centred on the plot's edges and spill half a line past them.
        .padding(.horizontal, 1)
        .padding(.vertical, showsPercentAxis(points) ? 8 : 1)
    }

    /// Series declared in degrees (`°C`, `°F`) are plotted against their own range, not 0...100.
    private var fitsToData: Bool { !info.isEmpty && info.allSatisfy { $0.unit.hasPrefix("°") } }

    private func showsPercentAxis(_ points: [LinePoint]) -> Bool {
        !fitsToData && ((expanded && info.isEmpty) || info.contains(where: { $0.unit == "%" })) && Self.yDomain(points).upperBound == 100
    }

    @ViewBuilder
    private func barChart(_ bars: [BarPoint]) -> some View {
        if bars.isEmpty {
            Text(verbatim: L10n.tr("Veri hazırlanıyor"))
                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(WidgetInk.fg(0.46))
                .frame(maxWidth: .infinity, minHeight: 36)
        } else {
            populatedBarChart(bars)
        }
    }

    private func populatedBarChart(_ bars: [BarPoint]) -> some View {
        let upper = bars.map(\.value).max() ?? 0
        return Chart(bars) { bar in
            BarMark(
                x: .value(L10n.tr("Değer"), bar.value),
                y: .value(L10n.tr("Metrik"), bar.label)
            )
            .foregroundStyle(surfaceStyle == .glass ? accentColor.opacity(0.82) : accentColor.opacity(1))
            .cornerRadius(surfaceStyle == .glass ? 2.5 : 4)
            .annotation(position: .trailing, alignment: .leading, spacing: 5) {
                Text(verbatim: Self.number(bar.value) + (bar.unit.isEmpty ? "" : " \(bar.unit)"))
                    .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundStyle(WidgetInk.fg(0.58))
            }
        }
        .chartXScale(domain: 0...((upper <= 100 ? 100 : upper) * 1.08))
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisValueLabel {
                    if let label = value.as(String.self) {
                        Text(verbatim: label)
                            .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                            .foregroundStyle(WidgetInk.fg(0.44))
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartPlotStyle { plotSurface($0) }
        .frame(minHeight: 36)
    }

    private func plotSurface(_ plot: ChartPlotContent) -> some View {
        plot
            .background(WidgetInk.fg(surfaceStyle == .glass ? 0 : 0.018))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private var accentColor: Color { accent.color(actionColor: actionColor) }

    private var seriesNames: [String] {
        guard kind == .line else { return [] }
        if !info.isEmpty {
            let present = Set(Self.linePoints(series, keys: info.map(\.key)).map(\.series))
            return info.map(\.key).filter(present.contains)
        }
        var seen: [String] = []
        for point in Self.linePoints(series, keys: info.map(\.key)) where !seen.contains(point.series) {
            seen.append(point.series)
        }
        return seen
    }

    private var colors: [Color] {
        let palette: [WidgetAccentRole] = [accent, .cyan, .purple, .orange, .mint, .indigo]
        return seriesNames.indices.map { palette[$0 % palette.count].color(actionColor: actionColor) }
    }
}

struct ComponentKitBadge: View {
    let text: String
    let role: WidgetAccentRole
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        let tint = role.color(actionColor: actionColor)
        Text(verbatim: text)
            .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.7)) : AnyShapeStyle(tint.opacity(0.92)))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background { if surfaceStyle != .glass { Capsule().fill(tint.opacity(0.16)) } }
    }
}

struct ComponentKitButton: View {
    let title: String
    let symbol: String?
    let accent: WidgetAccentRole
    var fill = false
    let action: () -> Void
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        let tint = accent.color(actionColor: actionColor)
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol, !symbol.isEmpty {
                    Image(systemName: symbol)
                        .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .bold, glass: .medium))
                        .foregroundStyle(surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.7)) : AnyShapeStyle(tint))
                }
                if !title.isEmpty {
                    Text(verbatim: title)
                        .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .semibold, glass: .medium), design: surfaceStyle.design)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .truncationMode(.tail)
                        .foregroundStyle(WidgetInk.fg(0.88))
                }
            }
            .padding(.horizontal, title.isEmpty ? 8 : 10)
            .padding(.vertical, fill ? 6 : 5)
            .frame(maxWidth: fill ? .infinity : nil)
            .background { if surfaceStyle != .glass { Capsule().fill(WidgetInk.fg(0.10)) } }
            .overlay { if surfaceStyle == .glass { Capsule().strokeBorder(WidgetInk.fg(0.12), lineWidth: 1) } }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .widgetInteractiveHover(cornerRadius: 999)
        .padding(1)
        .accessibilityLabel(Text(verbatim: title.isEmpty ? (symbol ?? "") : title))
    }
}

struct ComponentKitToggle: View {
    let title: String
    let isOn: Bool
    let accent: WidgetAccentRole
    let onChange: (Bool) -> Void
    @Environment(\.widgetActionColor) private var actionColor

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { onChange($0) })) {
            Text(verbatim: title)
                .widgetFont(size: 11, weight: .semibold, design: .rounded)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(WidgetInk.fg(0.78))
        }
        .toggleStyle(ComponentKitSwitchStyle(tint: accent.color(actionColor: actionColor)))
    }
}

/// The mini switch drawn in SwiftUI. The system style hosts one AppKit `NSSwitch` per toggle, which is
/// laid out again on every frame of the panel animation; tiles with several toggles visibly stuttered.
struct ComponentKitSwitchStyle: ToggleStyle {
    static let trackSize = CGSize(width: 26, height: 15)
    private static let knobInset: CGFloat = 1.5

    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        Switch(configuration: configuration, tint: tint)
    }

    private struct Switch: View {
        let configuration: Configuration
        let tint: Color
        @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let isOn = configuration.isOn
            HStack(spacing: 8) {
                configuration.label
                Button { configuration.isOn.toggle() } label: {
                    Capsule()
                        .fill(track(isOn: isOn))
                        .overlay { Capsule().strokeBorder(WidgetInk.fg(0.14), lineWidth: 1) }
                        .overlay(alignment: isOn ? .trailing : .leading) {
                            Circle()
                                .fill(knob(isOn: isOn))
                                .padding(ComponentKitSwitchStyle.knobInset)
                                .aspectRatio(1, contentMode: .fit)
                        }
                        .frame(width: ComponentKitSwitchStyle.trackSize.width, height: ComponentKitSwitchStyle.trackSize.height)
                        .contentShape(Capsule())
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isOn)
                }
                .buttonStyle(.plain)
            }
            .opacity(isEnabled ? 1 : 0.5)
            .accessibilityRepresentation {
                Toggle(isOn: configuration.$isOn) { configuration.label }
            }
        }

        private func track(isOn: Bool) -> AnyShapeStyle {
            guard isOn else { return AnyShapeStyle(WidgetInk.fg(0.10)) }
            return surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.38)) : AnyShapeStyle(tint)
        }

        private func knob(isOn: Bool) -> AnyShapeStyle {
            // On an accent track the knob is white in both panel themes.
            if isOn, surfaceStyle != .glass { return AnyShapeStyle(Color.white) }
            return AnyShapeStyle(WidgetInk.fg(isOn ? 0.95 : 0.55))
        }
    }
}

enum ComponentKitFormat {
    /// `%38` in Turkish, `38%` elsewhere — the app's shared percent string.
    static func percent(_ fraction: Double) -> String {
        let value = String(Int((min(max(fraction, 0), 1) * 100).rounded()))
        return L10n.tr("%\(value)")
    }
}


// MARK: - Panel and stat (kit version 2, wave C)

/// A subtle inset surface grouping children, in the macOS "section" style. It only paints a
/// faint rounded background and hairline; layout inside it is a plain leading-aligned stack.
struct ComponentKitPanel<Content: View>: View {
    let title: String?
    let spacing: CGFloat
    @ViewBuilder let content: Content
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            if let title, !title.isEmpty {
                Text(verbatim: title)
                    .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                    .tracking(0.4)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(WidgetInk.fg(0.46))
            }
            content
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // Liquid Glass: a passive group is carried by spacing and type alone, no fill or box.
        .background {
            if surfaceStyle != .glass {
                RoundedRectangle(cornerRadius: 11, style: .continuous).fill(WidgetInk.fg(0.055))
            }
        }
        .overlay {
            if surfaceStyle != .glass {
                RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(WidgetInk.fg(0.06), lineWidth: 1)
            }
        }
    }
}

/// A compact label over a big value (and unit); the value takes the tone's colour.
struct ComponentKitStat: View {
    let label: String
    let value: String
    let unit: String?
    let role: WidgetAccentRole
    let style: WidgetTextStyle
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    private var valueSize: CGFloat { style == .hero ? ComponentKitText.pointSize(for: .hero) : 22 }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: label)
                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                .foregroundStyle(WidgetInk.fg(0.46))
                .lineLimit(1)
                .truncationMode(.tail)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value)
                    .widgetFont(size: valueSize, weight: surfaceStyle == .glass ? (style == .hero ? .light : .medium) : .bold, design: surfaceStyle.design)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.4)
                    .foregroundStyle(valueColor)
                    .layoutPriority(1)
                if let unit, !unit.isEmpty {
                    Text(verbatim: unit)
                        .widgetFont(size: max(11, valueSize * 0.42), weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                        .lineLimit(1)
                        .foregroundStyle(WidgetInk.fg(0.5))
                }
            }
            .padding(.bottom, 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var valueColor: AnyShapeStyle {
        (role == .white || surfaceStyle == .glass)
            ? AnyShapeStyle(WidgetInk.fg(0.96)) : AnyShapeStyle(role.color(actionColor: actionColor))
    }
}
