import MacMaxxingCore
import SwiftUI

/// Draws a widget package's view recipe with the host's shared design tokens.
///
/// The view only fills the content area: the card shell (surface, border, corner,
/// header, safe inset) and loading/empty/error states belong to the host tile.
///
/// Bindings:
/// - Every text field is a template resolved by `WidgetBindingResolver.string`
///   (`{{state.a.b}}`, `{{t.key}}`). A locale string may itself contain `{{state.…}}`
///   placeholders, so a translation can put a value where its grammar needs it.
/// - `ring`/`bar` percents, `rows.items` and `chart.series` accept either a single
///   `{{state.path}}` binding, a bare `state.path`, or (percents only) a literal number.
/// - `toggle` reads its current value from `state.settings.<key>`; the host mirrors the
///   widget's settings into state under `"settings"`.
///
/// Actions (`onAction(name, payload)`):
/// - `button`: `(action, .null)`; a blank action name sends nothing.
/// - `toggle`: `("setting:<key>", .bool(newValue))`.
/// - Wave A/B inputs: `picker` `.string`, `stepper`/`slider` `.number`, `checklist`/`appPicker` `.array`,
///   `textField` `.string` after a 300 ms debounce; all read `state.settings.<key>` and emit `setting:<key>`.
/// - `list`/`grid`: row tap and menu entries emit `(action, {"id": <row id>})`; a menu entry or
///   button with `confirm` fires only after the host's alert is confirmed.
/// The host decides what a name means and ignores names it does not know.
public struct WidgetRecipeView: View {
    private let node: WidgetViewNode
    private let context: ComponentKitContext
    private let fontScale: Double
    private let alignment: Alignment

    /// `alignment` places a recipe smaller than its area (default top-leading). Compact tiles centre it.
    public init(
        node: WidgetViewNode,
        state: JSONValue,
        locale: [String: String],
        accent: WidgetAccentRole,
        fontScale: Double,
        alignment: Alignment = .topLeading,
        onAction: @escaping (String, JSONValue) -> Void
    ) {
        self.node = node
        self.fontScale = fontScale
        self.alignment = alignment
        self.context = ComponentKitContext(
            state: state,
            locale: ComponentKitBinding.resolvedLocale(locale, state: state),
            accent: accent,
            onAction: onAction
        )
    }

    public var body: some View {
        ComponentKitArtworkAccentScope {
            ComponentKitNodeView(node: node, context: context)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        .environment(\.widgetFontScale, CGFloat(fontScale))
    }
}

public extension WidgetTone {
    /// Maps a package's semantic tone to a host accent role. `accent` follows the widget's own accent.
    func accentRole(widgetAccent: WidgetAccentRole) -> WidgetAccentRole {
        switch self {
        case .neutral: .white
        case .positive: .green
        case .warning: .orange
        case .critical: .red
        case .accent: widgetAccent
        }
    }
}

struct ComponentKitContext {
    let state: JSONValue
    let locale: [String: String]
    let accent: WidgetAccentRole
    let onAction: (String, JSONValue) -> Void

    func text(_ template: String) -> String {
        WidgetBindingResolver.string(template, state: state, locale: locale)
    }

    func resolved(_ confirm: WidgetConfirm) -> WidgetConfirm {
        WidgetConfirm(
            title: text(confirm.title), message: text(confirm.message),
            destructiveTitle: text(confirm.destructiveTitle)
        )
    }

    func number(_ path: String) -> Double? {
        ComponentKitBinding.number(path, state: state, locale: locale)
    }

    func setting(_ key: String) -> JSONValue? {
        WidgetBindingResolver.value("settings.\(key)", state: state)
    }
}

extension WidgetViewNode {
    /// Kind plus the node's own key, for stable sibling identity.
    var stableIdentity: String {
        switch self {
        case .vstack: "vstack"
        case .hstack: "hstack"
        case .spacer: "spacer"
        case .text(let text, _, _): "text:\(text)"
        case .value(let label, _, _): "value:\(label)"
        case .symbol(let name): "symbol:\(name)"
        case .ring(let label, _): "ring:\(label)"
        case .bar(let label, _): "bar:\(label)"
        case .rows(let items, _, _): "rows:\(items)"
        case .chart(_, let series, _, _, _, _): "chart:\(series)"
        case .badge: "badge"
        case .button(let title, _, let action, _, _): "button:\(title):\(action)"
        case .toggle(_, let key): "toggle:\(key)"
        case .when(let condition, _): "when:\(condition)"
        case .list(let items, _, _, _, _, _, _, _, _, _): "list:\(items)"
        case .textField(let key, _, _, _, _): "textField:\(key)"
        case .picker(let key, _, _): "picker:\(key)"
        case .stepper(let key, _, _, _): "stepper:\(key)"
        case .slider(let key, _, _, _): "slider:\(key)"
        case .checklist(let key, _, _, _): "checklist:\(key)"
        case .appPicker(let key): "appPicker:\(key)"
        case .countdown(let until, _): "countdown:\(until)"
        case .elapsed(let base, _, _, _): "elapsed:\(base)"
        case .progress(let value, _, _): "progress:\(value)"
        case .donut(let items, _, _, _): "donut:\(items)"
        case .image(let handle, _, _): "image:\(handle)"
        case .grid(let items, _, _, _, _, _): "grid:\(items)"
        case .dragSource(let handle, _): "dragSource:\(handle)"
        case .dropTarget(_, let action, _): "dropTarget:\(action)"
        case .mediaTransport: "mediaTransport"
        case .scrubber(let elapsed, _, _, _, _): "scrubber:\(elapsed)"
        case .textEditor(let handle, _, _): "textEditor:\(handle)"
        case .panel(let title, _, _): "panel:\(title ?? "")"
        case .stat(let label, _, _, _, _): "stat:\(label)"
        }
    }
}

/// Wave A/B nodes (kit version 2).
struct ComponentKitExtendedNodeView: View {
    let node: WidgetViewNode
    let context: ComponentKitContext

    var body: some View {
        switch node {
        case .list(let items, let id, let title, let detail, let symbol, let image, let action, let menu, let selection, let emptyText):
            ComponentKitList(
                rows: ComponentKitList.rows(
                    ComponentKitBinding.array(items, state: context.state),
                    spec: .init(id: id, title: title, detail: detail, symbol: symbol, image: image),
                    state: context.state, locale: context.locale
                ),
                action: action,
                menu: menu.map(resolved),
                selection: selection.flatMap { ComponentKitInput.scalar(WidgetBindingResolver.value($0, state: context.state)) },
                emptyText: context.text(emptyText),
                accent: context.accent,
                emit: context.onAction
            )
        case .textField(let key, let placeholder, let action, let submit, let value):
            ComponentKitTextField(
                key: key, placeholder: context.text(placeholder), action: action, submit: submit,
                stored: (value.isEmpty
                    ? context.setting(key)
                    : WidgetBindingResolver.value(value, state: context.state))?.stringValue ?? "",
                accent: context.accent, onEmit: context.onAction
            )
        case .picker(let key, let options, let style):
            let choices = ComponentKitInput.options(options, state: context.state, locale: context.locale)
            ComponentKitPicker(
                options: choices,
                selected: ComponentKitInput.scalar(context.setting(key)) ?? "",
                style: style, accent: context.accent
            ) { context.onAction("setting:\(key)", ComponentKitInput.value(for: $0, in: choices)) }
        case .stepper(let key, let range, let step, let unit):
            ComponentKitStepper(
                value: ComponentKitInput.clamped(Int((context.setting(key)?.doubleValue ?? Double(range.lowerBound)).rounded()), range: range, step: step),
                range: range, step: step, unit: unit.map(context.text)
            ) { context.onAction("setting:\(key)", .number(Double(ComponentKitInput.clamped($0, range: range, step: step)))) }
        case .slider(let key, let range, let step, let action):
            ComponentKitSlider(
                value: context.setting(key)?.doubleValue ?? range.lowerBound,
                range: range, step: step, accent: context.accent
            ) { value in
                context.onAction("setting:\(key)", .number(value))
                if let name = action?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    context.onAction(name, .number(value))
                }
            }
        case .checklist(let key, let options, let minimum, let maximum):
            ComponentKitChecklist(
                options: ComponentKitInput.options(options, state: context.state, locale: context.locale),
                selection: ComponentKitInput.selection(context.setting(key)),
                minimum: minimum, maximum: maximum, accent: context.accent
            ) { context.onAction("setting:\(key)", .array($0.map(JSONValue.string))) }
        case .appPicker(let key):
            ComponentKitAppPicker(
                selection: ComponentKitInput.selection(context.setting(key)), accent: context.accent
            ) { context.onAction("setting:\(key)", .array($0.map(JSONValue.string))) }
        case .countdown(let until, let style):
            ComponentKitCountdown(until: context.number(until), style: style)
        case .elapsed(let base, let rate, let at, let duration):
            ComponentKitElapsed(
                base: context.number(base) ?? 0, rate: context.number(rate) ?? 0, at: context.number(at) ?? 0,
                duration: duration.flatMap { context.number($0) }
            )
        case .progress(let value, let total, let label):
            ComponentKitProgress(
                fraction: ComponentKitProgress.fraction(value: context.number(value), total: total.flatMap { context.number($0) }),
                label: label.map(context.text), accent: context.accent
            )
        case .donut(let items, let label, let value, let unit):
            ComponentKitDonut(
                slices: ComponentKitDonut.slices(
                    ComponentKitBinding.array(items, state: context.state),
                    labelField: label, valueField: value, locale: context.locale
                ),
                unit: context.text(unit), accent: context.accent
            )
        case .image(let handle, let fallbackSymbol, let shape):
            ComponentKitImage(handle: context.text(handle), fallbackSymbol: fallbackSymbol, shape: shape)
        case .grid(let items, let columns, let thumbnail, let title, let action, let menu):
            ComponentKitGrid(
                cells: ComponentKitGrid.cells(
                    ComponentKitBinding.array(items, state: context.state),
                    thumbnailField: thumbnail, titleField: title, locale: context.locale
                ),
                columns: columns, action: action, menu: menu.map(resolved), emit: context.onAction
            )
        case .dragSource(let handle, let child):
            ComponentKitDragSource(handle: context.text(handle)) {
                ComponentKitNodeView(node: child, context: context)
            }
        case .dropTarget(let accepts, let action, let child):
            ComponentKitDropTarget(
                accepts: accepts,
                action: action.trimmingCharacters(in: .whitespacesAndNewlines),
                emit: { name, payload in if !name.isEmpty { context.onAction(name, payload) } }
            ) {
                ComponentKitNodeView(node: child, context: context)
            }
        case .mediaTransport(let state, let actions):
            ComponentKitMediaTransport(
                isPlaying: WidgetBindingResolver.truthy(state, state: context.state),
                actions: actions, accent: context.accent, emit: context.onAction
            )
        case .scrubber(let elapsed, let duration, let rate, let at, let action):
            ComponentKitScrubber(
                elapsed: context.number(elapsed) ?? 0, duration: context.number(duration) ?? 0,
                rate: context.number(rate) ?? 0, at: context.number(at) ?? 0,
                action: action, accent: context.accent, emit: context.onAction
            )
        case .textEditor(let handle, let action, let autosave):
            ComponentKitTextEditor(
                handle: context.text(handle), action: action, autosave: autosave, accent: context.accent, emit: context.onAction
            )
                .id(context.text(handle))
        default:
            EmptyView()
        }
    }

    private func resolved(_ item: WidgetMenuItem) -> WidgetMenuItem {
        WidgetMenuItem(
            title: context.text(item.title), symbol: item.symbol, action: item.action,
            confirm: item.confirm.map(context.resolved)
        )
    }
}

/// Binding helpers shared by the parts.
enum ComponentKitBinding {
    /// Resolves `{{state.…}}` placeholders inside locale strings once per render. Locale strings
    /// cannot reference other locale strings (`{{t.…}}` resolves to nothing there).
    static func resolvedLocale(_ locale: [String: String], state: JSONValue) -> [String: String] {
        locale.mapValues { value in
            value.contains("{{") ? WidgetBindingResolver.string(value, state: state, locale: [:]) : value
        }
    }

    /// A number from a `{{state.path}}` binding, a bare path, or a literal (`,` or `.` decimals).
    static func number(_ template: String, state: JSONValue, locale: [String: String]) -> Double? {
        if let resolved = WidgetBindingResolver.value(template, state: state) {
            switch resolved {
            case .number(let number): return number.isFinite ? number : nil
            case .string(let text): return parse(text)
            default: return nil
            }
        }
        return parse(WidgetBindingResolver.string(template, state: state, locale: locale))
    }

    /// A 0...100 percent as a clamped 0...1 fraction; unresolvable values read as 0.
    static func fraction(_ template: String, state: JSONValue, locale: [String: String]) -> Double {
        guard let number = number(template, state: state, locale: locale) else { return 0 }
        return min(max(number / 100, 0), 1)
    }

    static func array(_ path: String, state: JSONValue) -> [JSONValue] {
        guard case .array(let items) = WidgetBindingResolver.value(path, state: state) else { return [] }
        return items
    }

    private static func parse(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let number = Double(trimmed), number.isFinite else { return nil }
        return number
    }
}

struct ComponentKitNodeView: View {
    let node: WidgetViewNode
    let context: ComponentKitContext

    var body: some View {
        switch node {
        case .vstack(let spacing, let children):
            VStack(alignment: .leading, spacing: Self.spacing(spacing)) {
                ForEach(Self.identified(children)) { child in
                    ComponentKitNodeView(node: child.node, context: context)
                }
            }
        case .hstack(let spacing, let children):
            HStack(alignment: .center, spacing: Self.spacing(spacing)) {
                ForEach(Self.identified(children)) { child in
                    ComponentKitNodeView(node: child.node, context: context)
                }
            }
        case .spacer:
            // Lowest priority: content takes the space it needs before a spacer gets the rest.
            Spacer(minLength: 0).layoutPriority(-1)
        case .text(let template, let style, let markdown):
            if markdown {
                ComponentKitMarkdownText(source: context.text(template), style: style)
            } else {
                ComponentKitText(text: context.text(template), style: style)
            }
        case .value(let label, let value, let unit):
            ComponentKitValue(
                label: context.text(label),
                value: context.text(value),
                unit: unit.map(context.text)
            )
        case .symbol(let name):
            ComponentKitSymbol(name: context.text(name), accent: context.accent)
        case .ring(let label, let percent):
            ComponentKitRing(
                label: context.text(label),
                fraction: ComponentKitBinding.fraction(percent, state: context.state, locale: context.locale),
                accent: context.accent
            )
        case .bar(let label, let percent):
            ComponentKitBar(
                label: context.text(label),
                fraction: ComponentKitBinding.fraction(percent, state: context.state, locale: context.locale),
                accent: context.accent
            )
        case .rows(let items, let title, let value):
            ComponentKitRows(rows: ComponentKitRows.rows(
                ComponentKitBinding.array(items, state: context.state),
                titleField: title, valueField: value, locale: context.locale
            ))
        case .chart(let kind, let series, let isLive, let seriesInfo, let legend, let accessibilityLabel):
            ComponentKitChart(
                kind: kind,
                series: WidgetBindingResolver.value(series, state: context.state),
                isLive: isLive,
                locale: context.locale,
                accent: context.accent,
                info: seriesInfo.map {
                    WidgetChartSeries(key: $0.key, label: context.text($0.label), unit: context.text($0.unit))
                },
                legend: legend,
                accessibilityText: context.text(accessibilityLabel)
            )
        case .badge(let text, let tone):
            ComponentKitBadge(text: context.text(text), role: tone.accentRole(widgetAccent: context.accent))
        case .button(let title, let symbol, let action, let confirm, let fill):
            ComponentKitButton(title: context.text(title), symbol: symbol.map(context.text), accent: context.accent, fill: fill) {
                let name = action.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                ComponentKitConfirmGate.run(confirm: confirm.map(context.resolved), presenter: confirmPresenter) {
                    context.onAction(name, .null)
                }
            }
        case .toggle(let title, let key):
            ComponentKitToggle(
                title: context.text(title),
                isOn: WidgetBindingResolver.truthy("settings.\(key)", state: context.state),
                accent: context.accent
            ) { newValue in
                context.onAction("setting:\(key)", .bool(newValue))
            }
        case .when(let condition, let then):
            if WidgetBindingResolver.truthy(condition, state: context.state) {
                ComponentKitNodeView(node: then, context: context)
            }
        case .panel(let title, let spacing, let children):
            ComponentKitPanel(title: title.map(context.text), spacing: Self.spacing(spacing)) {
                ForEach(Self.identified(children)) { child in
                    ComponentKitNodeView(node: child.node, context: context)
                }
            }
        case .stat(let label, let value, let unit, let tone, let style):
            ComponentKitStat(
                label: context.text(label), value: context.text(value), unit: unit.map(context.text),
                role: tone.accentRole(widgetAccent: context.accent), style: style
            )
        default:
            ComponentKitExtendedNodeView(node: node, context: context)
        }
    }

    @Environment(\.widgetConfirmPresenter) private var confirmPresenter

    struct IdentifiedNode: Identifiable {
        let id: String
        let node: WidgetViewNode
    }

    /// Stable sibling ids: the node kind (plus its `key`/`id` field when it has one) and the
    /// occurrence among identical ones, so a changing sibling list does not recreate every view.
    static func identified(_ children: [WidgetViewNode]) -> [IdentifiedNode] {
        var seen: [String: Int] = [:]
        return children.map { node in
            let base = node.stableIdentity
            let occurrence = seen[base, default: 0]
            seen[base] = occurrence + 1
            return IdentifiedNode(id: "\(base)#\(occurrence)", node: node)
        }
    }

    /// Packages may tighten or loosen spacing, within the host's rhythm.
    private static func spacing(_ value: Double?) -> CGFloat {
        guard let value, value.isFinite else { return WidgetSurfaceMetrics.contentSpacing }
        return CGFloat(min(max(value, 0), 24))
    }
}
