import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

extension Notification.Name {
    /// Posted by the picker controller for arrow, return and option-return keys; the object is an `EmojiPickerKey`.
    static let macMaxxingEmojiPickerKey = Notification.Name("MacMaxxing.EmojiPickerKey")
}

enum EmojiPickerKey: Sendable { case left, right, up, down, pick, pickKeepOpen }

/// Floating glass emoji grid: search field, category tabs, sectioned grid and a footer with the hovered emoji.
struct EmojiPickerView: View {
    static let width: CGFloat = 520
    static let height: CGFloat = 420
    static let columns = 12
    static let cellSize: CGFloat = 36
    static let cellSpacing: CGFloat = 4
    static let cornerRadius = AppWindowChrome.cornerRadius

    let appearance: DashboardAppearance
    let dismiss: () -> Void
    /// Called with the glyph and whether the picker should stay open.
    let pick: (String, Bool) -> Void
    @State private var recents: [String]
    @State private var query = ""
    @State private var selectedID: String?
    @State private var hovered: String?
    @State private var activeTab = ""
    @State private var appeared: Bool
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var systemAppearance = PanelSystemAppearanceModel()

    init(appearance: DashboardAppearance, recents: [String], animatesOpening: Bool = true,
         dismiss: @escaping () -> Void, pick: @escaping (String, Bool) -> Void) {
        self.appearance = appearance
        self.dismiss = dismiss
        self.pick = pick
        _recents = State(initialValue: recents)
        _appeared = State(initialValue: !animatesOpening)
    }

    private var style: PaletteGlassStyle {
        PaletteGlassStyle(appearance: appearance, reduceTransparency: reduceTransparency,
                          lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                          systemIsDark: systemAppearance.isDark)
    }

    private func cellID(_ section: EmojiPickerSection, _ glyph: String) -> String { section.id + "|" + glyph }

    private func position(of id: String?, in sections: [EmojiPickerSection]) -> EmojiPickerNavigation.Position? {
        guard let id else { return nil }
        for (sectionIndex, section) in sections.enumerated() {
            if let index = section.glyphs.firstIndex(where: { cellID(section, $0) == id }) {
                return .init(section: sectionIndex, index: index)
            }
        }
        return nil
    }

    private func glyph(of id: String?) -> String? {
        id.flatMap { $0.split(separator: "|", maxSplits: 1).last.map(String.init) }
    }

    var body: some View {
        let style = style
        let sections = EmojiPickerSection.sections(recents: recents, query: query)
        VStack(spacing: 0) {
            searchRow
            divider
            if sections.isEmpty {
                Text(L10n.tr("Emoji bulunamadı"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                grid(sections)
            }
            divider
            footer(sections)
        }
        .frame(width: Self.width, height: Self.height)
        .foregroundStyle(IslandTheme.Text.primary)
        .environment(\.widgetPanelIsLight, style.isLight)
        .preferredColorScheme(style.isLight ? .light : .dark)
        .background(AppWindowDragArea())
        .background { glassBackground(style) }
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .scaleEffect(appeared || reduceMotion ? 1 : 0.96, anchor: .top)
        .opacity(appeared || reduceMotion ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: appeared)
        .onAppear {
            appeared = true; focused = true
            selectedID = firstID(of: sections)
        }
        .onChange(of: query) { _, value in
            let fresh = EmojiPickerSection.sections(recents: recents, query: value)
            selectedID = firstID(of: fresh)
        }
        .onReceive(NotificationCenter.default.publisher(for: .macMaxxingEmojiPickerKey)) { event in
            guard let key = event.object as? EmojiPickerKey else { return }
            handle(key, sections: sections)
        }
        .onExitCommand { dismiss() }
    }

    private func firstID(of sections: [EmojiPickerSection]) -> String? {
        sections.first.flatMap { section in section.glyphs.first.map { cellID(section, $0) } }
    }

    private func handle(_ key: EmojiPickerKey, sections: [EmojiPickerSection]) {
        switch key {
        case .pick, .pickKeepOpen:
            guard let value = glyph(of: selectedID) else { return }
            choose(value, keepOpen: key == .pickKeepOpen)
        case .left, .right, .up, .down:
            let direction: EmojiPickerNavigation.Direction = key == .left ? .left : key == .right ? .right : key == .up ? .up : .down
            let current = position(of: selectedID, in: sections)
            guard let target = EmojiPickerNavigation.move(from: current, direction, in: sections, columns: Self.columns) else { return }
            let section = sections[target.section]
            selectedID = cellID(section, section.glyphs[target.index])
        }
    }

    private func choose(_ glyph: String, keepOpen: Bool) {
        if keepOpen { recents = EmojiSearch.updatedRecents(recents, adding: glyph) }
        pick(glyph, keepOpen)
    }

    // MARK: Pieces

    @ViewBuilder
    private func glassBackground(_ style: PaletteGlassStyle) -> some View {
        if let material = style.material {
            LiquidGlassPanelBackground(
                material: material,
                shape: AnyShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)),
                opacity: 1, connectorHeight: 0, panelHeight: Self.height,
                edge: .floating, glassTint: style.tint)
        } else {
            AppDetailGlassBackground(accent: .clear)
        }
    }

    private var divider: some View {
        Rectangle().fill(IslandTheme.Surface.divider).frame(height: 1)
    }

    private var searchRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(IslandTheme.Text.secondary)
            TextField("", text: $query,
                      prompt: Text(L10n.tr("Emoji ara…")).foregroundStyle(IslandTheme.Text.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 18, weight: .regular))
                .focused($focused)
                .onSubmit { if let value = glyph(of: selectedID) { choose(value, keepOpen: false) } }
        }
        .padding(.horizontal, 20)
        .frame(height: 50)
    }

    private func grid(_ sections: [EmojiPickerSection]) -> some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                if query.trimmingCharacters(in: .whitespaces).isEmpty { tabStrip(sections, proxy: proxy) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10, pinnedViews: []) {
                        ForEach(sections) { section in
                            Text(section.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(IslandTheme.Text.tertiary)
                                .padding(.leading, 4)
                                .id(section.id)
                            LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.cellSize), spacing: Self.cellSpacing),
                                                     count: Self.columns), alignment: .leading, spacing: Self.cellSpacing) {
                                ForEach(section.glyphs, id: \.self) { glyph in
                                    cell(glyph, id: cellID(section, glyph))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 8)
                }
            }
            .onChange(of: selectedID) { _, id in
                guard let id else { return }
                if reduceMotion { proxy.scrollTo(id) } else { withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(id) } }
            }
        }
    }

    private func tabStrip(_ sections: [EmojiPickerSection], proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 2) {
            ForEach(sections) { section in
                Button {
                    activeTab = section.id
                    if reduceMotion { proxy.scrollTo(section.id, anchor: .top) }
                    else { withAnimation(.easeOut(duration: 0.18)) { proxy.scrollTo(section.id, anchor: .top) } }
                } label: {
                    Image(systemName: section.symbol)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(activeTab == section.id ? IslandTheme.Text.primary : IslandTheme.Text.secondary)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(activeTab == section.id ? AnyShapeStyle(IslandTheme.Surface.fill) : AnyShapeStyle(Color.clear)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(section.title)
                .accessibilityLabel(section.title)
            }
        }
        .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 2)
    }

    private func cell(_ glyph: String, id: String) -> some View {
        let isSelected = selectedID == id
        let isHovered = hovered == id
        return Button {
            selectedID = id
            choose(glyph, keepOpen: NSEvent.modifierFlags.contains(.option))
        } label: {
            Text(glyph)
                .font(.system(size: 24))
                .frame(width: Self.cellSize, height: Self.cellSize)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(IslandTheme.Surface.fillStrong)
                          : isHovered ? AnyShapeStyle(IslandTheme.Surface.fill) : AnyShapeStyle(Color.clear)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? AnyShapeStyle(IslandTheme.Surface.hairline) : AnyShapeStyle(Color.clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(id)
        .onHover { inside in
            if inside { hovered = id } else if hovered == id { hovered = nil }
        }
        .accessibilityLabel(EmojiSearch.candidate(for: glyph)?.label ?? glyph)
    }

    private func footer(_ sections: [EmojiPickerSection]) -> some View {
        let shown = glyph(of: hovered) ?? glyph(of: selectedID)
        let candidate = shown.flatMap { EmojiSearch.candidate(for: $0) }
        let title: String = {
            guard let candidate else { return "" }
            let text = candidate.label.isEmpty ? candidate.unicodeName : candidate.label
            return text.prefix(1).uppercased() + text.dropFirst()
        }()
        return HStack(spacing: 12) {
            Text(shown ?? " ").font(.system(size: 30)).frame(width: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let candidate, !candidate.unicodeName.isEmpty, candidate.unicodeName != candidate.label {
                    Text(candidate.unicodeName).font(.system(size: 11)).foregroundStyle(IslandTheme.Text.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            keyHint("↩", L10n.tr("Seç"))
            keyHint("⌥↩", L10n.tr("Açık tut"))
            keyHint("esc", L10n.tr("Kapat"))
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
    }

    private func keyHint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            PaletteKeyCap(text: key)
            Text(label).font(.system(size: 11)).foregroundStyle(IslandTheme.Text.secondary).lineLimit(1)
        }
    }
}
