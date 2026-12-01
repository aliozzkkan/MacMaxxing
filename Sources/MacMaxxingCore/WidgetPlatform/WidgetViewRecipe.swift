import Foundation

public enum ComponentKit {
    public static let currentVersion = 2
}

public enum WidgetTextStyle: String, Codable, Equatable, Sendable {
    case title, value, body, caption
    /// Display size (needs kit version 2): a big rounded number for the tile's main value.
    case hero
}

public enum WidgetChartKind: String, Codable, Equatable, Sendable {
    case bar, line
}

/// Semantic tone. The host maps it to its own accent roles; packages never pick colors.
public enum WidgetTone: String, Codable, Equatable, Sendable {
    case neutral, positive, warning, critical, accent
}

public enum WidgetPickerStyle: String, Codable, Equatable, Sendable {
    case segmented, menu
}

public enum WidgetImageShape: String, Codable, Equatable, Sendable {
    case rounded, circle, square
}

public enum WidgetDropKind: String, Codable, Equatable, Sendable {
    case file, url, text, image
}

/// The host shows a themed alert with these strings; the action fires only on confirm.
public struct WidgetConfirm: Codable, Equatable, Sendable {
    public var title: String
    public var message: String
    public var destructiveTitle: String

    public init(title: String, message: String, destructiveTitle: String) {
        self.title = title
        self.message = message
        self.destructiveTitle = destructiveTitle
    }
}

/// A row/cell context-menu entry. Its action receives `{"id": <row id>}`.
public struct WidgetMenuItem: Codable, Equatable, Sendable {
    public var title: String
    public var symbol: String?
    public var action: String
    public var confirm: WidgetConfirm?

    public init(title: String, symbol: String? = nil, action: String, confirm: WidgetConfirm? = nil) {
        self.title = title
        self.symbol = symbol
        self.action = action
        self.confirm = confirm
    }
}

/// One named line of a multi-series chart. `key` is the field in each element; `label` and `unit` are templates.
public struct WidgetChartSeries: Codable, Equatable, Sendable {
    public var key: String
    public var label: String
    public var unit: String

    public init(key: String, label: String = "", unit: String = "") {
        self.key = key
        self.label = label
        self.unit = unit
    }

    private enum CodingKeys: String, CodingKey { case key, label, unit }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        unit = try c.decodeIfPresent(String.self, forKey: .unit) ?? ""
    }
}

/// Action names a media transport emits. A missing name hides that control.
public struct WidgetMediaActions: Codable, Equatable, Sendable {
    public var playPause: String?
    public var next: String?
    public var previous: String?
    public var skipBack: String?
    public var skipForward: String?

    public init(playPause: String? = nil, next: String? = nil, previous: String? = nil,
                skipBack: String? = nil, skipForward: String? = nil) {
        self.playPause = playPause
        self.next = next
        self.previous = previous
        self.skipBack = skipBack
        self.skipForward = skipForward
    }
}

/// A declarative view recipe. Packages describe content; only the host draws it.
public indirect enum WidgetViewNode: Codable, Equatable, Sendable {
    case vstack(spacing: Double?, children: [WidgetViewNode])
    case hstack(spacing: Double?, children: [WidgetViewNode])
    case spacer
    /// `markdown` (kit version 2) renders inline styles, headings, lists and code as simple styled lines; no links, images or HTML.
    case text(String, style: WidgetTextStyle, markdown: Bool = false)
    case value(label: String, value: String, unit: String?)
    case symbol(String)
    case ring(label: String, percent: String)
    case bar(label: String, percent: String)
    /// `items` binds to an array in state; `title`/`value` are field names inside each element.
    case rows(items: String, title: String, value: String)
    /// `seriesInfo`, `legend` and `accessibilityLabel` are kit version 2 (the String `series` is the state path).
    case chart(kind: WidgetChartKind, series: String, isLive: Bool,
               seriesInfo: [WidgetChartSeries] = [], legend: Bool = false, accessibilityLabel: String = "")
    case badge(text: String, tone: WidgetTone)
    case button(title: String, symbol: String?, action: String, confirm: WidgetConfirm? = nil, fill: Bool = false)
    /// `key` is a `defaultSettings` key.
    case toggle(title: String, key: String)
    case when(condition: String, then: WidgetViewNode)

    // Kit version 2, wave A: input, list, live time, charts.
    /// `id`/`title`/`detail`/`symbol`/`image` are field names inside each element of `items`.
    case list(items: String, id: String, title: String, detail: String?, symbol: String?, image: String?,
              action: String?, menu: [WidgetMenuItem], selection: String?, emptyText: String)
    /// `submit` (non-blank) is an action fired with the field's text when Return is pressed; the field then clears.
    /// `value` (non-blank) is a state path the field mirrors instead of `settings.<key>`, so a script can fill it (a paste).
    case textField(key: String, placeholder: String, action: String, submit: String = "", value: String = "")
    case picker(key: String, options: String, style: WidgetPickerStyle)
    case stepper(key: String, range: ClosedRange<Int>, step: Int, unit: String?)
    case slider(key: String, range: ClosedRange<Double>, step: Double, action: String?)
    case checklist(key: String, options: String, minimum: Int, maximum: Int)
    case appPicker(key: String)
    case countdown(until: String, style: WidgetTextStyle)
    case elapsed(base: String, rate: String, at: String, duration: String?)
    case progress(value: String, total: String?, label: String?)
    case donut(items: String, label: String, value: String, unit: String)

    // Kit version 2, wave B: images, files, media.
    case image(handle: String, fallbackSymbol: String, shape: WidgetImageShape)
    /// `thumbnail`/`title` are field names inside each element; `thumbnail` holds a content handle.
    case grid(items: String, columns: Int, thumbnail: String, title: String?, action: String?, menu: [WidgetMenuItem])
    case dragSource(handle: String, child: WidgetViewNode)
    case dropTarget(accepts: [WidgetDropKind], action: String, child: WidgetViewNode)
    case mediaTransport(state: String, actions: WidgetMediaActions)
    case scrubber(elapsed: String, duration: String, rate: String, at: String, action: String)
    /// `autosave` saves the text into its handle 600 ms after the last edit and emits `action` (no Save button).
    case textEditor(handle: String, action: String, autosave: Bool = false)

    // Kit version 2, wave C: modern grouping and display.
    /// A subtle inset rounded surface grouping `children` (macOS section style). `title` is an optional small caption.
    case panel(title: String?, spacing: Double?, children: [WidgetViewNode])
    /// A compact label + big value (+ unit), the value coloured by `tone`. `style` is `value` (default) or `hero`.
    case stat(label: String, value: String, unit: String?, tone: WidgetTone, style: WidgetTextStyle)

    /// The smallest component kit version able to render this node and all its children.
    public static func requiredComponentKitVersion(_ node: WidgetViewNode) -> Int {
        switch node {
        case .vstack(_, let children), .hstack(_, let children):
            return children.map(requiredComponentKitVersion).max() ?? 1
        case .panel(_, _, let children):
            return max(2, children.map(requiredComponentKitVersion).max() ?? 2)
        case .stat:
            return 2
        case .text(_, let style, let markdown):
            return style == .hero || markdown ? 2 : 1
        case .when(_, let then):
            return requiredComponentKitVersion(then)
        case .dragSource(_, let child), .dropTarget(_, _, let child):
            return max(2, requiredComponentKitVersion(child))
        case .chart(_, _, _, let seriesInfo, let legend, let accessibilityLabel):
            return seriesInfo.isEmpty && !legend && accessibilityLabel.isEmpty ? 1 : 2
        case .button(_, _, _, let confirm, _):
            return confirm == nil ? 1 : 2
        case .spacer, .value, .symbol, .ring, .bar, .rows, .badge, .toggle:
            return 1
        case .list, .textField, .picker, .stepper, .slider, .checklist, .appPicker, .countdown, .elapsed,
             .progress, .donut, .image, .grid, .mediaTransport, .scrubber, .textEditor:
            return 2
        }
    }

    /// True when the node draws nothing by itself: a lone `spacer`, or stacks/panels holding only such nodes.
    /// The host then falls back to its own icon-and-title face for compact tiles.
    public var isBlank: Bool {
        switch self {
        case .spacer: return true
        case .vstack(_, let children), .hstack(_, let children): return children.allSatisfy(\.isBlank)
        default: return false
        }
    }

    /// Child nodes a container holds; empty for leaves. Walks (validator, stable identity) use it.
    public var childNodes: [WidgetViewNode] {
        switch self {
        case .vstack(_, let children), .hstack(_, let children), .panel(_, _, let children): return children
        case .when(_, let then): return [then]
        case .dragSource(_, let child), .dropTarget(_, _, let child): return [child]
        default: return []
        }
    }

    private enum CodingKeys: String, CodingKey {
        case type, spacing, children, text, style, label, value, unit, name, state
        case percent, items, title, kind, series, isLive, tone
        case symbol, action, key, condition, then
        case seriesInfo, legend, accessibilityLabel, confirm, fill
        case id, detail, image, menu, selection, emptyText
        case placeholder, options, min, max, step, minimum, maximum
        case until, base, rate, at, duration, total
        case handle, fallbackSymbol, shape, columns, thumbnail, child, accepts, actions
        case elapsed, playPause, next, previous, skipBack, skipForward
        case markdown, submit, autosave
    }

    private enum Kind: String, Codable {
        case vstack, hstack, spacer, text, value, symbol, ring, bar, rows
        case chart, badge, button, toggle, when
        case list, textField, picker, stepper, slider, checklist, appPicker, countdown, elapsed, progress, donut
        case image, grid, dragSource, dropTarget, mediaTransport, scrubber, textEditor
        case panel, stat
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .vstack:
            self = .vstack(
                spacing: try c.decodeIfPresent(Double.self, forKey: .spacing),
                children: try c.decodeIfPresent([WidgetViewNode].self, forKey: .children) ?? []
            )
        case .hstack:
            self = .hstack(
                spacing: try c.decodeIfPresent(Double.self, forKey: .spacing),
                children: try c.decodeIfPresent([WidgetViewNode].self, forKey: .children) ?? []
            )
        case .spacer:
            self = .spacer
        case .text:
            self = .text(
                try c.decode(String.self, forKey: .text),
                style: try c.decodeIfPresent(WidgetTextStyle.self, forKey: .style) ?? .body,
                markdown: try c.decodeIfPresent(Bool.self, forKey: .markdown) ?? false
            )
        case .value:
            self = .value(
                label: try c.decode(String.self, forKey: .label),
                value: try c.decode(String.self, forKey: .value),
                unit: try c.decodeIfPresent(String.self, forKey: .unit)
            )
        case .symbol:
            self = .symbol(try c.decode(String.self, forKey: .name))
        case .ring:
            self = .ring(
                label: try c.decode(String.self, forKey: .label),
                percent: try c.decode(String.self, forKey: .percent)
            )
        case .bar:
            self = .bar(
                label: try c.decode(String.self, forKey: .label),
                percent: try c.decode(String.self, forKey: .percent)
            )
        case .rows:
            self = .rows(
                items: try c.decode(String.self, forKey: .items),
                title: try c.decode(String.self, forKey: .title),
                value: try c.decode(String.self, forKey: .value)
            )
        case .chart:
            self = .chart(
                kind: try c.decode(WidgetChartKind.self, forKey: .kind),
                series: try c.decode(String.self, forKey: .series),
                isLive: try c.decodeIfPresent(Bool.self, forKey: .isLive) ?? false,
                seriesInfo: try c.decodeIfPresent([WidgetChartSeries].self, forKey: .seriesInfo) ?? [],
                legend: try c.decodeIfPresent(Bool.self, forKey: .legend) ?? false,
                accessibilityLabel: try c.decodeIfPresent(String.self, forKey: .accessibilityLabel) ?? ""
            )
        case .badge:
            self = .badge(
                text: try c.decode(String.self, forKey: .text),
                tone: try c.decodeIfPresent(WidgetTone.self, forKey: .tone) ?? .neutral
            )
        case .button:
            self = .button(
                title: try c.decode(String.self, forKey: .title),
                symbol: try c.decodeIfPresent(String.self, forKey: .symbol),
                action: try c.decode(String.self, forKey: .action),
                confirm: try c.decodeIfPresent(WidgetConfirm.self, forKey: .confirm),
                fill: try c.decodeIfPresent(Bool.self, forKey: .fill) ?? false
            )
        case .toggle:
            self = .toggle(
                title: try c.decode(String.self, forKey: .title),
                key: try c.decode(String.self, forKey: .key)
            )
        case .when:
            self = .when(
                condition: try c.decode(String.self, forKey: .condition),
                then: try c.decode(WidgetViewNode.self, forKey: .then)
            )
        case .list:
            self = .list(
                items: try c.decode(String.self, forKey: .items),
                id: try c.decodeIfPresent(String.self, forKey: .id) ?? "id",
                title: try c.decodeIfPresent(String.self, forKey: .title) ?? "title",
                detail: try c.decodeIfPresent(String.self, forKey: .detail),
                symbol: try c.decodeIfPresent(String.self, forKey: .symbol),
                image: try c.decodeIfPresent(String.self, forKey: .image),
                action: try c.decodeIfPresent(String.self, forKey: .action),
                menu: try c.decodeIfPresent([WidgetMenuItem].self, forKey: .menu) ?? [],
                selection: try c.decodeIfPresent(String.self, forKey: .selection),
                emptyText: try c.decodeIfPresent(String.self, forKey: .emptyText) ?? ""
            )
        case .textField:
            self = .textField(
                key: try c.decode(String.self, forKey: .key),
                placeholder: try c.decodeIfPresent(String.self, forKey: .placeholder) ?? "",
                action: try c.decodeIfPresent(String.self, forKey: .action) ?? "",
                submit: try c.decodeIfPresent(String.self, forKey: .submit) ?? "",
                value: try c.decodeIfPresent(String.self, forKey: .value) ?? ""
            )
        case .picker:
            self = .picker(
                key: try c.decode(String.self, forKey: .key),
                options: try c.decode(String.self, forKey: .options),
                style: try c.decodeIfPresent(WidgetPickerStyle.self, forKey: .style) ?? .menu
            )
        case .stepper:
            let low = try c.decode(Int.self, forKey: .min)
            let high = try c.decode(Int.self, forKey: .max)
            self = .stepper(
                key: try c.decode(String.self, forKey: .key),
                range: Swift.min(low, high)...Swift.max(low, high),
                step: Swift.max(1, try c.decodeIfPresent(Int.self, forKey: .step) ?? 1),
                unit: try c.decodeIfPresent(String.self, forKey: .unit)
            )
        case .slider:
            let low = try c.decode(Double.self, forKey: .min)
            let high = try c.decode(Double.self, forKey: .max)
            guard low.isFinite, high.isFinite else {
                throw DecodingError.dataCorruptedError(forKey: .min, in: c, debugDescription: "Slider range must be finite")
            }
            let step = try c.decodeIfPresent(Double.self, forKey: .step) ?? 1
            self = .slider(
                key: try c.decode(String.self, forKey: .key),
                range: Swift.min(low, high)...Swift.max(low, high),
                step: step.isFinite && step > 0 ? step : 1,
                action: try c.decodeIfPresent(String.self, forKey: .action)
            )
        case .checklist:
            self = .checklist(
                key: try c.decode(String.self, forKey: .key),
                options: try c.decode(String.self, forKey: .options),
                minimum: try c.decodeIfPresent(Int.self, forKey: .minimum) ?? 0,
                maximum: try c.decodeIfPresent(Int.self, forKey: .maximum) ?? Int.max
            )
        case .appPicker:
            self = .appPicker(key: try c.decode(String.self, forKey: .key))
        case .countdown:
            self = .countdown(
                until: try c.decode(String.self, forKey: .until),
                style: try c.decodeIfPresent(WidgetTextStyle.self, forKey: .style) ?? .value
            )
        case .elapsed:
            self = .elapsed(
                base: try c.decode(String.self, forKey: .base),
                rate: try c.decode(String.self, forKey: .rate),
                at: try c.decode(String.self, forKey: .at),
                duration: try c.decodeIfPresent(String.self, forKey: .duration)
            )
        case .progress:
            self = .progress(
                value: try c.decode(String.self, forKey: .value),
                total: try c.decodeIfPresent(String.self, forKey: .total),
                label: try c.decodeIfPresent(String.self, forKey: .label)
            )
        case .donut:
            self = .donut(
                items: try c.decode(String.self, forKey: .items),
                label: try c.decodeIfPresent(String.self, forKey: .label) ?? "label",
                value: try c.decodeIfPresent(String.self, forKey: .value) ?? "value",
                unit: try c.decodeIfPresent(String.self, forKey: .unit) ?? ""
            )
        case .image:
            self = .image(
                handle: try c.decode(String.self, forKey: .handle),
                fallbackSymbol: try c.decodeIfPresent(String.self, forKey: .fallbackSymbol) ?? "photo",
                shape: try c.decodeIfPresent(WidgetImageShape.self, forKey: .shape) ?? .rounded
            )
        case .grid:
            self = .grid(
                items: try c.decode(String.self, forKey: .items),
                columns: Swift.min(Swift.max(try c.decodeIfPresent(Int.self, forKey: .columns) ?? 3, 1), 8),
                thumbnail: try c.decodeIfPresent(String.self, forKey: .thumbnail) ?? "thumbnail",
                title: try c.decodeIfPresent(String.self, forKey: .title),
                action: try c.decodeIfPresent(String.self, forKey: .action),
                menu: try c.decodeIfPresent([WidgetMenuItem].self, forKey: .menu) ?? []
            )
        case .dragSource:
            self = .dragSource(
                handle: try c.decode(String.self, forKey: .handle),
                child: try c.decode(WidgetViewNode.self, forKey: .child)
            )
        case .dropTarget:
            self = .dropTarget(
                accepts: try c.decodeIfPresent([WidgetDropKind].self, forKey: .accepts) ?? [.file],
                action: try c.decode(String.self, forKey: .action),
                child: try c.decode(WidgetViewNode.self, forKey: .child)
            )
        case .mediaTransport:
            self = .mediaTransport(
                state: try c.decode(String.self, forKey: .state),
                actions: try c.decodeIfPresent(WidgetMediaActions.self, forKey: .actions) ?? WidgetMediaActions()
            )
        case .scrubber:
            self = .scrubber(
                elapsed: try c.decode(String.self, forKey: .elapsed),
                duration: try c.decode(String.self, forKey: .duration),
                rate: try c.decode(String.self, forKey: .rate),
                at: try c.decode(String.self, forKey: .at),
                action: try c.decode(String.self, forKey: .action)
            )
        case .textEditor:
            self = .textEditor(
                handle: try c.decode(String.self, forKey: .handle),
                action: try c.decode(String.self, forKey: .action),
                autosave: try c.decodeIfPresent(Bool.self, forKey: .autosave) ?? false
            )
        case .panel:
            self = .panel(
                title: try c.decodeIfPresent(String.self, forKey: .title),
                spacing: try c.decodeIfPresent(Double.self, forKey: .spacing),
                children: try c.decodeIfPresent([WidgetViewNode].self, forKey: .children) ?? []
            )
        case .stat:
            self = .stat(
                label: try c.decode(String.self, forKey: .label),
                value: try c.decode(String.self, forKey: .value),
                unit: try c.decodeIfPresent(String.self, forKey: .unit),
                tone: try c.decodeIfPresent(WidgetTone.self, forKey: .tone) ?? .neutral,
                style: try c.decodeIfPresent(WidgetTextStyle.self, forKey: .style) ?? .value
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .vstack(let spacing, let children):
            try c.encode(Kind.vstack, forKey: .type)
            try c.encodeIfPresent(spacing, forKey: .spacing)
            try c.encode(children, forKey: .children)
        case .hstack(let spacing, let children):
            try c.encode(Kind.hstack, forKey: .type)
            try c.encodeIfPresent(spacing, forKey: .spacing)
            try c.encode(children, forKey: .children)
        case .spacer:
            try c.encode(Kind.spacer, forKey: .type)
        case .text(let text, let style, let markdown):
            try c.encode(Kind.text, forKey: .type)
            try c.encode(text, forKey: .text)
            try c.encode(style, forKey: .style)
            if markdown { try c.encode(true, forKey: .markdown) }
        case .value(let label, let value, let unit):
            try c.encode(Kind.value, forKey: .type)
            try c.encode(label, forKey: .label)
            try c.encode(value, forKey: .value)
            try c.encodeIfPresent(unit, forKey: .unit)
        case .symbol(let name):
            try c.encode(Kind.symbol, forKey: .type)
            try c.encode(name, forKey: .name)
        case .ring(let label, let percent):
            try c.encode(Kind.ring, forKey: .type)
            try c.encode(label, forKey: .label)
            try c.encode(percent, forKey: .percent)
        case .bar(let label, let percent):
            try c.encode(Kind.bar, forKey: .type)
            try c.encode(label, forKey: .label)
            try c.encode(percent, forKey: .percent)
        case .rows(let items, let title, let value):
            try c.encode(Kind.rows, forKey: .type)
            try c.encode(items, forKey: .items)
            try c.encode(title, forKey: .title)
            try c.encode(value, forKey: .value)
        case .chart(let kind, let series, let isLive, let seriesInfo, let legend, let accessibilityLabel):
            try c.encode(Kind.chart, forKey: .type)
            try c.encode(kind, forKey: .kind)
            try c.encode(series, forKey: .series)
            try c.encode(isLive, forKey: .isLive)
            if !seriesInfo.isEmpty { try c.encode(seriesInfo, forKey: .seriesInfo) }
            if legend { try c.encode(legend, forKey: .legend) }
            if !accessibilityLabel.isEmpty { try c.encode(accessibilityLabel, forKey: .accessibilityLabel) }
        case .badge(let text, let tone):
            try c.encode(Kind.badge, forKey: .type)
            try c.encode(text, forKey: .text)
            try c.encode(tone, forKey: .tone)
        case .button(let title, let symbol, let action, let confirm, let fill):
            try c.encode(Kind.button, forKey: .type)
            try c.encode(title, forKey: .title)
            try c.encodeIfPresent(symbol, forKey: .symbol)
            try c.encode(action, forKey: .action)
            try c.encodeIfPresent(confirm, forKey: .confirm)
            if fill { try c.encode(true, forKey: .fill) }
        case .toggle(let title, let key):
            try c.encode(Kind.toggle, forKey: .type)
            try c.encode(title, forKey: .title)
            try c.encode(key, forKey: .key)
        case .when(let condition, let then):
            try c.encode(Kind.when, forKey: .type)
            try c.encode(condition, forKey: .condition)
            try c.encode(then, forKey: .then)
        case .list(let items, let id, let title, let detail, let symbol, let image, let action, let menu, let selection, let emptyText):
            try c.encode(Kind.list, forKey: .type)
            try c.encode(items, forKey: .items)
            try c.encode(id, forKey: .id)
            try c.encode(title, forKey: .title)
            try c.encodeIfPresent(detail, forKey: .detail)
            try c.encodeIfPresent(symbol, forKey: .symbol)
            try c.encodeIfPresent(image, forKey: .image)
            try c.encodeIfPresent(action, forKey: .action)
            try c.encode(menu, forKey: .menu)
            try c.encodeIfPresent(selection, forKey: .selection)
            try c.encode(emptyText, forKey: .emptyText)
        case .textField(let key, let placeholder, let action, let submit, let value):
            try c.encode(Kind.textField, forKey: .type)
            try c.encode(key, forKey: .key)
            try c.encode(placeholder, forKey: .placeholder)
            try c.encode(action, forKey: .action)
            if !submit.isEmpty { try c.encode(submit, forKey: .submit) }
            if !value.isEmpty { try c.encode(value, forKey: .value) }
        case .picker(let key, let options, let style):
            try c.encode(Kind.picker, forKey: .type)
            try c.encode(key, forKey: .key)
            try c.encode(options, forKey: .options)
            try c.encode(style, forKey: .style)
        case .stepper(let key, let range, let step, let unit):
            try c.encode(Kind.stepper, forKey: .type)
            try c.encode(key, forKey: .key)
            try c.encode(range.lowerBound, forKey: .min)
            try c.encode(range.upperBound, forKey: .max)
            try c.encode(step, forKey: .step)
            try c.encodeIfPresent(unit, forKey: .unit)
        case .slider(let key, let range, let step, let action):
            try c.encode(Kind.slider, forKey: .type)
            try c.encode(key, forKey: .key)
            try c.encode(range.lowerBound, forKey: .min)
            try c.encode(range.upperBound, forKey: .max)
            try c.encode(step, forKey: .step)
            try c.encodeIfPresent(action, forKey: .action)
        case .checklist(let key, let options, let minimum, let maximum):
            try c.encode(Kind.checklist, forKey: .type)
            try c.encode(key, forKey: .key)
            try c.encode(options, forKey: .options)
            try c.encode(minimum, forKey: .minimum)
            try c.encode(maximum, forKey: .maximum)
        case .appPicker(let key):
            try c.encode(Kind.appPicker, forKey: .type)
            try c.encode(key, forKey: .key)
        case .countdown(let until, let style):
            try c.encode(Kind.countdown, forKey: .type)
            try c.encode(until, forKey: .until)
            try c.encode(style, forKey: .style)
        case .elapsed(let base, let rate, let at, let duration):
            try c.encode(Kind.elapsed, forKey: .type)
            try c.encode(base, forKey: .base)
            try c.encode(rate, forKey: .rate)
            try c.encode(at, forKey: .at)
            try c.encodeIfPresent(duration, forKey: .duration)
        case .progress(let value, let total, let label):
            try c.encode(Kind.progress, forKey: .type)
            try c.encode(value, forKey: .value)
            try c.encodeIfPresent(total, forKey: .total)
            try c.encodeIfPresent(label, forKey: .label)
        case .donut(let items, let label, let value, let unit):
            try c.encode(Kind.donut, forKey: .type)
            try c.encode(items, forKey: .items)
            try c.encode(label, forKey: .label)
            try c.encode(value, forKey: .value)
            try c.encode(unit, forKey: .unit)
        case .image(let handle, let fallbackSymbol, let shape):
            try c.encode(Kind.image, forKey: .type)
            try c.encode(handle, forKey: .handle)
            try c.encode(fallbackSymbol, forKey: .fallbackSymbol)
            try c.encode(shape, forKey: .shape)
        case .grid(let items, let columns, let thumbnail, let title, let action, let menu):
            try c.encode(Kind.grid, forKey: .type)
            try c.encode(items, forKey: .items)
            try c.encode(columns, forKey: .columns)
            try c.encode(thumbnail, forKey: .thumbnail)
            try c.encodeIfPresent(title, forKey: .title)
            try c.encodeIfPresent(action, forKey: .action)
            try c.encode(menu, forKey: .menu)
        case .dragSource(let handle, let child):
            try c.encode(Kind.dragSource, forKey: .type)
            try c.encode(handle, forKey: .handle)
            try c.encode(child, forKey: .child)
        case .dropTarget(let accepts, let action, let child):
            try c.encode(Kind.dropTarget, forKey: .type)
            try c.encode(accepts, forKey: .accepts)
            try c.encode(action, forKey: .action)
            try c.encode(child, forKey: .child)
        case .mediaTransport(let state, let actions):
            try c.encode(Kind.mediaTransport, forKey: .type)
            try c.encode(state, forKey: .state)
            try c.encode(actions, forKey: .actions)
        case .scrubber(let elapsed, let duration, let rate, let at, let action):
            try c.encode(Kind.scrubber, forKey: .type)
            try c.encode(elapsed, forKey: .elapsed)
            try c.encode(duration, forKey: .duration)
            try c.encode(rate, forKey: .rate)
            try c.encode(at, forKey: .at)
            try c.encode(action, forKey: .action)
        case .textEditor(let handle, let action, let autosave):
            try c.encode(Kind.textEditor, forKey: .type)
            try c.encode(handle, forKey: .handle)
            try c.encode(action, forKey: .action)
            if autosave { try c.encode(true, forKey: .autosave) }
        case .panel(let title, let spacing, let children):
            try c.encode(Kind.panel, forKey: .type)
            try c.encodeIfPresent(title, forKey: .title)
            try c.encodeIfPresent(spacing, forKey: .spacing)
            try c.encode(children, forKey: .children)
        case .stat(let label, let value, let unit, let tone, let style):
            try c.encode(Kind.stat, forKey: .type)
            try c.encode(label, forKey: .label)
            try c.encode(value, forKey: .value)
            try c.encodeIfPresent(unit, forKey: .unit)
            try c.encode(tone, forKey: .tone)
            try c.encode(style, forKey: .style)
        }
    }
}
