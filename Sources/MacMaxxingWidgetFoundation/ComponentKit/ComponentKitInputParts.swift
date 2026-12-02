import AppKit
import Charts
import MacMaxxingCore
import SwiftUI

// Component Kit wave A parts: inputs, list, live time, progress and donut.
// Interactive parts draw thin low-contrast borders, never fills. Every input with a `key`
// reads `state.settings.<key>` and emits `setting:<key>`.

// MARK: - Host bridges

public typealias WidgetConfirmPresenter = @MainActor (WidgetConfirm, @escaping @MainActor () -> Void) -> Void

private struct WidgetConfirmPresenterKey: EnvironmentKey {
    static var defaultValue: WidgetConfirmPresenter? { nil }
}

private struct WidgetAppPickerKey: EnvironmentKey {
    static var defaultValue: (@MainActor () -> [String])? { nil }
}

public extension EnvironmentValues {
    /// Shows the host's themed alert and runs the closure only when the user confirms.
    /// Nil (previews/tests without a host): a confirm-gated action never fires.
    var widgetConfirmPresenter: WidgetConfirmPresenter? {
        get { self[WidgetConfirmPresenterKey.self] }
        set { self[WidgetConfirmPresenterKey.self] = newValue }
    }

    /// Runs the host's application chooser and returns the chosen apps' bundle ids.
    var widgetAppPicker: (@MainActor () -> [String])? {
        get { self[WidgetAppPickerKey.self] }
        set { self[WidgetAppPickerKey.self] = newValue }
    }
}

// MARK: - Pure logic (unit tested)

enum ComponentKitConfirmGate {
    /// Fires `emit` now when there is nothing to confirm, else only after the presenter confirms.
    @MainActor
    static func run(
        confirm: WidgetConfirm?,
        presenter: WidgetConfirmPresenter?,
        emit: @escaping @MainActor () -> Void
    ) {
        guard let confirm else { return emit() }
        guard let presenter else { return }
        presenter(confirm, emit)
    }
}

enum ComponentKitInput {
    struct Option: Identifiable, Equatable {
        let value: String
        let label: String
        var id: String { value }
    }

    /// `spec` is a state path to an array (strings, numbers, or `{value,label}` objects) or an
    /// inline comma separated list. Labels may be locale keys.
    static func options(_ spec: String, state: JSONValue, locale: [String: String]) -> [Option] {
        let trimmed = spec.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .array(let items)? = WidgetBindingResolver.value(trimmed, state: state) {
            return items.compactMap { item -> Option? in
                switch item {
                case .string(let value): return Option(value: value, label: locale[value] ?? value)
                case .number(let value):
                    let text = WidgetBindingResolver.string("{{state}}", state: .number(value), locale: [:])
                    return text.isEmpty ? nil : Option(value: text, label: text)
                case .object:
                    guard let value = scalar(item["value"]) else { return nil }
                    let label = scalar(item["label"]) ?? value
                    return Option(value: value, label: locale[label] ?? label)
                default: return nil
                }
            }
        }
        return trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { Option(value: $0, label: locale[$0] ?? $0) }
    }

    /// A picked option as the setting value: a number when every option is numeric (so a numeric
    /// setting such as an interval keeps its type), else a string.
    static func value(for option: String, in options: [Option]) -> JSONValue {
        if !options.isEmpty, options.allSatisfy({ Double($0.value) != nil }), let number = Double(option) {
            return .number(number)
        }
        return .string(option)
    }

    static func scalar(_ value: JSONValue?) -> String? {
        switch value {
        case .string(let text): return text
        case .number(let number):
            let text = WidgetBindingResolver.string("{{state}}", state: .number(number), locale: [:])
            return text.isEmpty ? nil : text
        default: return nil
        }
    }

    /// Clamps to the range and snaps to `step` counted from the lower bound.
    static func clamped(_ value: Int, range: ClosedRange<Int>, step: Int) -> Int {
        let step = max(1, step)
        let bounded = min(max(value, range.lowerBound), range.upperBound)
        let snapped = range.lowerBound + Int((Double(bounded - range.lowerBound) / Double(step)).rounded()) * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }

    static func clamped(_ value: Double, range: ClosedRange<Double>, step: Double) -> Double {
        guard value.isFinite else { return range.lowerBound }
        let bounded = min(max(value, range.lowerBound), range.upperBound)
        guard step.isFinite, step > 0 else { return bounded }
        let snapped = range.lowerBound + ((bounded - range.lowerBound) / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }

    /// Toggling an option never leaves fewer than `minimum` or more than `maximum` selected.
    /// The result follows `options` order; selections outside `options` are kept after them.
    static func toggled(
        _ selection: [String], option: String, options: [String], minimum: Int, maximum: Int
    ) -> [String] {
        var chosen = Set(selection)
        if chosen.contains(option) {
            guard chosen.count > max(0, minimum) else { return selection }
            chosen.remove(option)
        } else {
            guard chosen.count < max(maximum, 0) else { return selection }
            chosen.insert(option)
        }
        return options.filter(chosen.contains) + selection.filter { chosen.contains($0) && !options.contains($0) }
    }

    static func selection(_ value: JSONValue?) -> [String] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap { scalar($0) }
    }
}

/// Emits only the last value submitted within `delay`.
@MainActor
final class ComponentKitDebouncer {
    static let defaultDelay: Duration = .milliseconds(300)
    private var task: Task<Void, Never>?
    private var pendingValue: String?
    private var pendingEmit: (@MainActor (String) -> Void)?

    func submit(_ value: String, delay: Duration = ComponentKitDebouncer.defaultDelay, emit: @escaping @MainActor (String) -> Void) {
        task?.cancel()
        pendingValue = value
        pendingEmit = emit
        task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.pendingValue = nil
            emit(value)
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        pendingValue = nil
    }

    /// True while a submitted value has not been emitted yet.
    var hasPending: Bool { pendingValue != nil }

    /// Emits the pending value now instead of dropping it.
    func flush() {
        guard let value = pendingValue, let emit = pendingEmit else { return }
        cancel()
        emit(value)
    }

    deinit { task?.cancel() }
}

/// Live-time arithmetic. The host advances these views every second without calling the script.
enum ComponentKitLiveTime {
    static let tickInterval: TimeInterval = 1

    static func remaining(until: Double, now: Double) -> Double {
        guard until.isFinite, now.isFinite else { return 0 }
        return max(0, until - now)
    }

    /// `base` seconds at epoch time `at`, advancing at `rate` (0 paused, 1 playing), within `0...duration`.
    static func position(base: Double, rate: Double, at: Double, now: Double, duration: Double?) -> Double {
        guard base.isFinite, rate.isFinite, at.isFinite, now.isFinite else { return 0 }
        let moved = base + rate * max(0, now - at)
        let upper = duration.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? .infinity
        return min(max(moved, 0), upper)
    }

    /// `m:ss`, or `h:mm:ss` from one hour.
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds).rounded(.down))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}

// MARK: - Text field

struct ComponentKitTextField: View {
    let key: String
    let placeholder: String
    let action: String
    let submit: String
    let stored: String
    let accent: WidgetAccentRole
    let onEmit: (String, JSONValue) -> Void
    @State private var text: String
    @State private var debouncer = ComponentKitDebouncer()
    @FocusState private var focused: Bool
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    init(key: String, placeholder: String, action: String, submit: String = "", stored: String, accent: WidgetAccentRole,
         onEmit: @escaping (String, JSONValue) -> Void) {
        self.key = key
        self.placeholder = placeholder
        self.action = action
        self.submit = submit
        self.stored = stored
        self.accent = accent
        self.onEmit = onEmit
        _text = State(initialValue: stored)
    }

    var body: some View {
        TextField(text: $text, prompt: Text(verbatim: placeholder).foregroundStyle(WidgetInk.fg(0.32))) {
            Text(verbatim: placeholder)
        }
        .focused($focused)
        .onSubmit(submitText)
        .textFieldStyle(.plain)
        .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
        .foregroundStyle(WidgetInk.fg(0.88))
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(WidgetInk.fg(surfaceStyle == .glass ? 0.12 : 0.14), lineWidth: 1))
        .padding(1)
        .onChange(of: text) { _, newValue in
            guard newValue != stored else { return }
            let name = action.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = name.isEmpty ? "setting:\(key)" : name
            debouncer.submit(newValue) { onEmit(target, .string($0)) }
        }
        .onChange(of: stored) { _, newValue in
            // The script's echo of an earlier debounced value must not overwrite what the user
            // is still typing.
            guard newValue != text, !(focused && debouncer.hasPending) else { return }
            text = newValue
        }
        .onDisappear { debouncer.flush() }
    }

    /// Return: the text goes to the `submit` action once and the field starts empty again.
    private func submitText() {
        let name = submit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let value = text
        debouncer.cancel()
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        onEmit(name, .string(value))
        text = ""
    }
}

// MARK: - Picker

struct ComponentKitPicker: View {
    let options: [ComponentKitInput.Option]
    let selected: String
    let style: WidgetPickerStyle
    let accent: WidgetAccentRole
    let onSelect: (String) -> Void
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        switch style {
        case .segmented: segmented
        case .menu: menu
        }
    }

    private var segmented: some View {
        let tint = accent.color(actionColor: actionColor)
        return HStack(spacing: 4) {
            ForEach(options) { option in
                let isSelected = option.value == selected
                Button { onSelect(option.value) } label: {
                    Text(verbatim: option.label)
                        .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(WidgetInk.fg(isSelected ? 0.95 : 0.55))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(isSelected ? (surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.5)) : AnyShapeStyle(tint.opacity(0.7))) : AnyShapeStyle(WidgetInk.fg(0.12)), lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(1)
    }

    private var menu: some View {
        Menu {
            ForEach(options) { option in
                Button(option.label) { onSelect(option.value) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: options.first { $0.value == selected }?.label ?? selected)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
            .foregroundStyle(WidgetInk.fg(0.85))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .overlay(Capsule().strokeBorder(WidgetInk.fg(surfaceStyle == .glass ? 0.12 : 0.14), lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(1)
    }
}

// MARK: - Stepper and slider

struct ComponentKitStepper: View {
    let value: Int
    let range: ClosedRange<Int>
    let step: Int
    let unit: String?
    let onChange: (Int) -> Void
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        HStack(spacing: 6) {
            stepButton("minus", delta: -step)
            Text(verbatim: unit.map { "\(value) \($0)" } ?? "\(value)")
                .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(WidgetInk.fg(0.88))
                .frame(minWidth: 40)
            stepButton("plus", delta: step)
        }
        .padding(1)
        .accessibilityElement(children: .ignore)
        .accessibilityValue(Text(verbatim: "\(value)"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onChange(ComponentKitInput.clamped(value + step, range: range, step: step))
            case .decrement: onChange(ComponentKitInput.clamped(value - step, range: range, step: step))
            @unknown default: break
            }
        }
    }

    private func stepButton(_ symbol: String, delta: Int) -> some View {
        let next = ComponentKitInput.clamped(value + delta, range: range, step: step)
        return Button { onChange(next) } label: {
            Image(systemName: symbol)
                .widgetFont(size: 9, weight: .bold)
                .foregroundStyle(WidgetInk.fg(next == value ? 0.25 : 0.8))
                .frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(WidgetInk.fg(surfaceStyle == .glass ? 0.12 : 0.14), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(next == value)
    }
}

/// Snaps to `step` itself: a stepped system slider draws one tick layer per step, which made wide
/// ranges (the 61-step password length) expensive to lay out on every frame.
struct ComponentKitSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let accent: WidgetAccentRole
    let onCommit: (Double) -> Void
    @State private var dragging: Double?
    @Environment(\.widgetActionColor) private var actionColor

    var body: some View {
        let current = dragging ?? snapped(value)
        Slider(value: Binding(get: { current }, set: { dragging = snapped($0) }), in: range) { editing in
            if !editing, let final = dragging {
                onCommit(final)
                dragging = nil
            }
        }
        .controlSize(.mini)
        .tint(accent.color(actionColor: actionColor))
        .accessibilityRepresentation {
            Slider(value: Binding(get: { current }, set: { onCommit(snapped($0)) }), in: range, step: max(step, .ulpOfOne))
        }
    }

    private func snapped(_ value: Double) -> Double {
        ComponentKitInput.clamped(value, range: range, step: step)
    }
}

// MARK: - Checklist

struct ComponentKitChecklist: View {
    let options: [ComponentKitInput.Option]
    let selection: [String]
    let minimum: Int
    let maximum: Int
    let accent: WidgetAccentRole
    let onChange: ([String]) -> Void
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        let tint: AnyShapeStyle = surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg()) : AnyShapeStyle(accent.color(actionColor: actionColor))
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(options) { option in
                    let isOn = selection.contains(option.value)
                    Button {
                        onChange(ComponentKitInput.toggled(
                            selection, option: option.value, options: options.map(\.value),
                            minimum: minimum, maximum: maximum
                        ))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isOn ? "checkmark.square" : "square")
                                .widgetFont(size: 11, weight: .semibold)
                                .foregroundStyle(isOn ? tint : AnyShapeStyle(WidgetInk.fg(0.4)))
                            Text(verbatim: option.label)
                                .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .foregroundStyle(WidgetInk.fg(isOn ? 0.9 : 0.6))
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }
}

// MARK: - App picker

struct ComponentKitAppPicker: View {
    let selection: [String]
    let accent: WidgetAccentRole
    let onChange: ([String]) -> Void
    @Environment(\.widgetAppPicker) private var picker
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    static func appName(_ bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(selection, id: \.self) { bundleID in
                HStack(spacing: 6) {
                    Text(verbatim: Self.appName(bundleID))
                        .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(WidgetInk.fg(0.8))
                    Spacer(minLength: 0)
                    Button { onChange(selection.filter { $0 != bundleID }) } label: {
                        Image(systemName: "xmark").widgetFont(size: 9, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: L10n.tr("Kaldır")))
                }
            }
            ComponentKitButton(
                title: L10n.tr("Uygulama ekle"), symbol: "plus", accent: accent
            ) {
                guard let picker else { return }
                let added = picker().filter { !selection.contains($0) }
                if !added.isEmpty { onChange(selection + added) }
            }
        }
    }
}

// MARK: - List

struct ComponentKitList: View {
    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String?
        let symbol: String?
        let imageHandle: String?
        let feedback: String?
        /// A content handle (file) the row can be dragged out with, from the item's optional `dragHandle` field.
        var dragHandle: String? = nil
    }

    struct Spec {
        var id: String
        var title: String
        var detail: String?
        var symbol: String?
        var image: String?
    }

    let rows: [Row]
    let action: String?
    let menu: [WidgetMenuItem]
    let selection: String?
    let emptyText: String
    let accent: WidgetAccentRole
    let emit: (String, JSONValue) -> Void
    @Environment(\.widgetContentResolver) private var resolver
    @Environment(\.widgetConfirmPresenter) private var presenter
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    static func rows(
        _ items: [JSONValue], spec: Spec, state: JSONValue, locale: [String: String]
    ) -> [Row] {
        var seen = Set<String>()
        return items.enumerated().map { index, item in
            var id = ComponentKitInput.scalar(item[spec.id]) ?? String(index)
            if !seen.insert(id).inserted { id += "#\(index)" }
            func field(_ name: String?) -> String? {
                guard let name, !name.isEmpty else { return nil }
                let text = WidgetBindingResolver.string("{{state.\(name)}}", state: item, locale: locale)
                return text.isEmpty ? nil : text
            }
            let feedbackValue = WidgetBindingResolver.value("feedback.\(id)", state: state)
            var feedback: String?
            switch feedbackValue {
            case .string(let text)? where !text.isEmpty: feedback = text
            case .bool(true)?: feedback = ""
            default: break
            }
            return Row(
                id: id, title: field(spec.title) ?? "", detail: field(spec.detail),
                symbol: field(spec.symbol), imageHandle: field(spec.image), feedback: feedback,
                dragHandle: ComponentKitInput.scalar(item["dragHandle"]).flatMap { $0.isEmpty ? nil : $0 }
            )
        }
    }

    /// What a row tap or menu entry sends: `{"id": <row id>}`.
    static func payload(for rowID: String) -> JSONValue {
        .object(["id": .string(rowID)])
    }

    var body: some View {
        if rows.isEmpty {
            Text(verbatim: emptyText)
                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                .lineLimit(2)
                .foregroundStyle(WidgetInk.fg(0.46))
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .center)
        } else {
            // Only whole rows are shown: the tallest prefix that fits the available height wins, so the
            // last row is never cut at the card's bottom edge.
            ViewThatFits(in: .vertical) {
                ForEach(Array(stride(from: min(rows.count, Self.maxVisibleRows), through: 1, by: -1)), id: \.self) { count in
                    VStack(spacing: 2) {
                        ForEach(rows.prefix(count)) { row in ComponentKitDragSource(handle: row.dragHandle ?? "") { rowView(row) } }
                    }
                    // 1 pt keeps a selected row's outline off the card's safe inset.
                    .padding(.horizontal, 1)
                    .frame(maxWidth: .infinity, alignment: .top)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    /// Upper bound on the candidate prefixes measured by `body` (a card never has room for more).
    private static let maxVisibleRows = 24

    private func rowView(_ row: Row) -> some View {
        let tint: AnyShapeStyle = surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg()) : AnyShapeStyle(accent.color(actionColor: actionColor))
        let isSelected = selection == row.id
        return Button {
            guard let action, !action.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            emit(action, Self.payload(for: row.id))
        } label: {
            HStack(spacing: 7) {
                leading(row, tint: tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: row.title)
                        .widgetFont(size: 11, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                        .foregroundStyle(WidgetInk.fg(0.88))
                    if let detail = row.detail {
                        Text(verbatim: detail)
                            .widgetFont(size: 9, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                            .foregroundStyle(WidgetInk.fg(0.4))
                    }
                }
                // A row without a second line lets its title wrap to two lines before it truncates.
                .lineLimit(row.detail == nil ? 2 : 1)
                .truncationMode(.tail)
                Spacer(minLength: 4)
                if let feedback = row.feedback {
                    if feedback.isEmpty {
                        Image(systemName: "checkmark").widgetFont(size: 10, weight: .bold).foregroundStyle(tint)
                    } else {
                        Text(verbatim: feedback)
                            .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .bold, glass: .medium), design: surfaceStyle.design)
                            .lineLimit(1)
                            .foregroundStyle(tint)
                    }
                }
            }
            .padding(.horizontal, 6)
            .frame(minHeight: row.detail == nil ? 26 : 34, maxHeight: row.detail == nil ? 36 : 34)
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(isSelected ? AnyShapeStyle(tint.opacity(surfaceStyle == .glass ? 0.5 : 0.6)) : AnyShapeStyle(Color.clear), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .widgetInteractiveHover(cornerRadius: 7)
        .contextMenu {
            ForEach(Array(menu.enumerated()), id: \.offset) { _, item in
                Button(role: item.confirm == nil ? nil : .destructive) {
                    ComponentKitConfirmGate.run(confirm: item.confirm, presenter: presenter) {
                        emit(item.action, Self.payload(for: row.id))
                    }
                } label: {
                    if let symbol = item.symbol { Label(item.title, systemImage: symbol) } else { Text(verbatim: item.title) }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func leading(_ row: Row, tint: AnyShapeStyle) -> some View {
        if let handle = row.imageHandle, let image = resolver?.image(for: handle) {
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: 20, height: 20)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else if let symbol = row.symbol {
            Image(systemName: symbol).widgetFont(size: 12, weight: .semibold)
                .foregroundStyle(tint).frame(width: 20)
        }
    }
}

// MARK: - Live time and progress

struct ComponentKitCountdown: View {
    let until: Double?
    let style: WidgetTextStyle

    var body: some View {
        TimelineView(.periodic(from: .now, by: ComponentKitLiveTime.tickInterval)) { timeline in
            ComponentKitText(
                text: ComponentKitLiveTime.clock(
                    ComponentKitLiveTime.remaining(until: until ?? 0, now: timeline.date.timeIntervalSince1970)
                ),
                style: style
            )
        }
    }
}

struct ComponentKitElapsed: View {
    let base: Double
    let rate: Double
    let at: Double
    let duration: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: ComponentKitLiveTime.tickInterval)) { timeline in
            let position = ComponentKitLiveTime.position(
                base: base, rate: rate, at: at, now: timeline.date.timeIntervalSince1970, duration: duration
            )
            ComponentKitText(text: ComponentKitLiveTime.clock(position), style: .value)
        }
    }
}

struct ComponentKitProgress: View {
    let fraction: Double
    let label: String?
    let accent: WidgetAccentRole
    @Environment(\.widgetActionColor) private var actionColor

    /// `value`/`total` as 0...1; with no total, `value` is a 0...100 percent.
    static func fraction(value: Double?, total: Double?) -> Double {
        guard let value, value.isFinite else { return 0 }
        guard let total else { return min(max(value / 100, 0), 1) }
        guard total.isFinite, total > 0 else { return 0 }
        return min(max(value / total, 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            // An explicitly empty label ("") draws the bar alone, for recipes that show the value elsewhere.
            if label != "" {
                HStack(spacing: 6) {
                    if let label {
                        Text(verbatim: label)
                            .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: .semibold, design: .rounded)
                            .foregroundStyle(WidgetInk.fg(0.54))
                    }
                    Spacer(minLength: 4)
                    Text(verbatim: ComponentKitFormat.percent(fraction))
                        .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: .bold, design: .rounded)
                        .monospacedDigit()
                        .foregroundStyle(WidgetInk.fg(0.86))
                }
                .lineLimit(1)
                .truncationMode(.tail)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(WidgetInk.fg(0.07))
                    Capsule().fill(accent.color(actionColor: actionColor).opacity(0.82))
                        .frame(width: proxy.size.width * fraction)
                }
            }
            .frame(height: label == "" ? 8 : 5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label ?? ""))
        .accessibilityValue(Text(verbatim: ComponentKitFormat.percent(fraction)))
    }
}

// MARK: - Donut

struct ComponentKitDonut: View {
    struct Slice: Identifiable, Equatable {
        let id: Int
        let label: String
        let value: Double
    }

    let slices: [Slice]
    let unit: String
    let accent: WidgetAccentRole
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    static func slices(_ items: [JSONValue], labelField: String, valueField: String, locale: [String: String]) -> [Slice] {
        items.enumerated().compactMap { index, item in
            guard let value = item[valueField]?.doubleValue, value.isFinite, value > 0 else { return nil }
            let label = WidgetBindingResolver.string("{{state.\(labelField)}}", state: item, locale: locale)
            return Slice(id: index, label: label, value: value)
        }
    }

    private var palette: [Color] {
        let roles: [WidgetAccentRole] = [accent, .cyan, .purple, .orange, .mint, .indigo]
        return slices.indices.map { roles[$0 % roles.count].color(actionColor: actionColor) }
    }

    private var total: Double { slices.reduce(0) { $0 + $1.value } }

    var body: some View {
        if slices.isEmpty {
            Text(verbatim: L10n.tr("Veri hazırlanıyor"))
                .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                .lineLimit(1)
                .foregroundStyle(WidgetInk.fg(0.46))
                .frame(maxWidth: .infinity, minHeight: 36)
        } else {
            // The ring takes the shorter side; the legend only shows when it fits beside it.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { ring; legend }
                ring
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var ring: some View {
        Chart(slices) { slice in
            SectorMark(angle: .value("v", slice.value), innerRadius: .ratio(surfaceStyle == .glass ? 0.8 : 0.64), angularInset: surfaceStyle == .glass ? 0.8 : 1.2)
                // A direct colour per slice: `chartForegroundStyleScale(domain:range:)` traps in
                // Charts with three or more slices.
                .foregroundStyle(palette[slices.firstIndex(of: slice) ?? 0])
                .cornerRadius(surfaceStyle == .glass ? 1.5 : 2)
        }
        .chartLegend(.hidden)
        // The ring's antialiased rim must stay inside the frame the recipe lays out.
        .chartPlotStyle { $0.padding(2) }
        .overlay {
            // The centre text grows with the ring (11 pt in a small one, up to 24 pt in a large one).
            GeometryReader { proxy in
                Text(verbatim: unit.isEmpty
                     ? WidgetBindingResolver.string("{{state}}", state: .number(total), locale: [:])
                     : WidgetBindingResolver.string("{{state}}", state: .number(total), locale: [:]) + " " + unit)
                    .widgetFont(size: min(max(proxy.size.width * 0.14, 11), 24), weight: surfaceStyle.weight(solid: .bold, glass: .light), design: surfaceStyle.design)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(WidgetInk.fg(0.9))
                    .padding(.horizontal, 14)
                    .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(minWidth: 28, minHeight: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: slices.map { "\($0.label) \($0.value)" }.joined(separator: ", ")))
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(slices.prefix(5).enumerated()), id: \.element.id) { index, slice in
                HStack(spacing: 4) {
                    Circle().fill(palette[index]).frame(width: 5, height: 5)
                    Text(verbatim: slice.label)
                        .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: surfaceStyle.weight(solid: .semibold, glass: .regular), design: surfaceStyle.design)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(WidgetInk.fg(0.6))
                }
            }
        }
        .frame(maxWidth: 90, alignment: .leading)
    }
}
