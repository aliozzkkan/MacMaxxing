import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Which glass the palette draws, following the user's Liquid Glass settings.
/// `material == nil` means the existing solid surface (Liquid Glass off, Solid, Reduce Transparency, Low Power).
struct PaletteGlassStyle: Equatable {
    let material: LiquidGlassMaterial?
    let isLight: Bool
    let tint: AppColorValue?

    init(appearance: DashboardAppearance, reduceTransparency: Bool, lowPowerMode: Bool, systemIsDark: Bool) {
        let glass = appearance.liquidGlass
        material = glass.effectiveMaterial(reduceTransparency: reduceTransparency, lowPowerMode: lowPowerMode)
        isLight = glass.lightPanelActive(reduceTransparency: reduceTransparency, lowPowerMode: lowPowerMode,
                                         systemIsDark: systemIsDark)
        tint = material == nil ? nil : glass.glassTint.resolvedColor(accent: appearance.buttonColor)
    }

    /// Extra frosting over the glass for "Palet yoğunluğu" (0 = as the island, 1 = nearly opaque).
    /// Clear glass needs the most: its whole point is to show the desktop, which fights the text.
    static func scrimOpacity(material: LiquidGlassMaterial, density: Double) -> Double {
        let density = min(max(density, 0), 1)
        switch material {
        case .clear: return density * 0.7
        case .deep: return density * 0.3
        case .solid: return 0
        }
    }
}

/// Calculator and unit conversion share the first row of the palette.
enum PaletteInlineAnswer {
    @MainActor
    static func row(for query: String, locale: Locale = .current) -> PaletteCommand? {
        if let value = CommandCalculator.calculate(query) {
            return PaletteCommand(id: "calculator", title: "\(query) = \(value)",
                                  subtitle: L10n.tr("Sonucu kopyala"), symbol: "equal",
                                  section: L10n.tr("Hesap"), action: { copy(value) })
        }
        if let conversion = UnitConverter.convert(query, locale: locale) {
            return PaletteCommand(id: "unit-convert", title: conversion.display,
                                  subtitle: L10n.tr("Sonucu kopyala"), symbol: "arrow.left.arrow.right",
                                  section: L10n.tr("Dönüştür"), action: { copy(conversion.copyText) })
        }
        return nil
    }

    @MainActor
    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// Floating glass launcher: search field, sectioned results, key hints and a footer.
struct CommandPaletteView: View {
    static let cornerRadius = AppWindowChrome.cornerRadius
    static let rowHeight: CGFloat = 46

    let commands: [PaletteCommand]
    @ObservedObject var windowCommands: PaletteWindowCommands
    let appearance: DashboardAppearance
    let dismiss: () -> Void
    let perform: (PaletteCommand) -> Void
    @State private var query = ""
    @State private var selection: String?
    @State private var providerResults: [[PaletteCommand]] = []
    @State private var providerTask: Task<Void, Never>?
    @State private var appeared: Bool
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var systemAppearance = PanelSystemAppearanceModel()
    private let providersOverride: [any PaletteQueryProvider]?
    private let usageOverride: PaletteUsageStore?
    @ObservedObject private var settings = CommandPaletteHotkeyModel.shared

    init(commands: [PaletteCommand], windowCommands: PaletteWindowCommands = PaletteWindowCommands(),
         appearance: DashboardAppearance = .default, animatesOpening: Bool = true,
         initialQuery: String = "", providers: [any PaletteQueryProvider]? = nil,
         usage: PaletteUsageStore? = nil,
         dismiss: @escaping () -> Void = { NSApp.keyWindow?.orderOut(nil) },
         perform: @escaping (PaletteCommand) -> Void) {
        self.commands = commands
        self.windowCommands = windowCommands
        self.appearance = appearance
        self.dismiss = dismiss
        self.perform = perform
        self.providersOverride = providers
        self.usageOverride = usage
        _appeared = State(initialValue: !animatesOpening)
        _query = State(initialValue: initialQuery)
    }

    private var style: PaletteGlassStyle {
        PaletteGlassStyle(appearance: appearance, reduceTransparency: reduceTransparency,
                          lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                          systemIsDark: systemAppearance.isDark)
    }

    private var matches: [PaletteCommand] {
        let insertion = commands.firstIndex { $0.id.hasPrefix("audio-output-") } ?? commands.endIndex
        let allCommands = Array(commands[..<insertion]) + windowCommands.commands + Array(commands[insertion...])
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else {
            return PaletteRecents.rows(from: allCommands, usage: usage) + allCommands
        }
        let ranked = PaletteCommandRanking.rank(allCommands, query: query, usage: usage)
        let strong = ranked.filter { $0.score >= Double(PaletteCommandRanking.strongMatch) }.map(\.command)
        let weak = ranked.filter { $0.score < Double(PaletteCommandRanking.strongMatch) }.map(\.command)
        return PaletteResultMerger.merge(calculator: PaletteInlineAnswer.row(for: query),
                                         leadingMatches: strong,
                                         providerResults: providerResults, staticMatches: weak,
                                         limitPerProvider: .max)
    }

    private var usage: PaletteUsageStore { usageOverride ?? .shared }

    /// Remembers the command for "Son kullanılanlar", then runs it.
    private func run(_ command: PaletteCommand) {
        usage.record(command.id)
        perform(command)
    }

    private var sections: [PaletteSectioning.Section] { PaletteSectioning.group(matches) }

    /// Debounces typing, cancels the previous lookup and collects answers from every feature provider.
    private func scheduleProviderQuery(_ text: String) {
        providerTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { providerResults = []; return }
        let providers = providersOverride ?? FeatureCenter.shared.paletteProviders
        guard !providers.isEmpty else { providerResults = []; return }
        providerTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await PaletteProviderCollector.collect(query: trimmed, providers: providers) { providerResults = $0 }
        }
    }

    var body: some View {
        let style = style
        let sections = sections
        let flat = PaletteSectioning.flatten(sections)
        VStack(spacing: 0) {
            searchRow
            divider
            if flat.isEmpty {
                Text(L10n.tr("Sonuç bulunamadı"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                resultList(sections)
            }
            divider
            footer(count: flat.count)
        }
        .frame(width: CommandPaletteView.width, height: CommandPaletteView.height)
        .foregroundStyle(IslandTheme.Text.primary)
        .environment(\.widgetPanelIsLight, style.isLight)
        .preferredColorScheme(style.isLight ? .light : .dark)
        .background(AppWindowDragArea())
        .background { glassBackground(style) }
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .scaleEffect(appeared || reduceMotion ? 1 : 0.96, anchor: .top)
        .opacity(appeared || reduceMotion ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: appeared)
        .background(secondaryShortcut)
        .onAppear {
            appeared = true; focused = true; selection = flat.first?.id
            // A palette opened with a ready query must ask the providers too, not only the typed ones.
            if !query.isEmpty { scheduleProviderQuery(query) }
        }
        .onChange(of: query) { _, value in
            scheduleProviderQuery(value)
            selection = matches.first?.id
        }
        .onChange(of: providerResults.flatMap { $0.map(\.id) }) { _, _ in
            if !matches.contains(where: { $0.id == selection }) { selection = matches.first?.id }
        }
        .onDisappear { providerTask?.cancel() }
        .onChange(of: windowCommands.commands.map(\.id)) { _, _ in
            if !matches.contains(where: { $0.id == selection }) { selection = matches.first?.id }
        }
        .onReceive(NotificationCenter.default.publisher(for: .macMaxxingPaletteMove)) { event in
            if let offset = event.object as? Int { moveSelection(offset) }
        }
        .onMoveCommand { direction in
            if direction == .down { moveSelection(1) }
            if direction == .up { moveSelection(-1) }
        }
        .onExitCommand { dismiss() }
    }

    static let width: CGFloat = 600
    static let height: CGFloat = 460

    // MARK: Pieces

    @ViewBuilder
    private func glassBackground(_ style: PaletteGlassStyle) -> some View {
        if let material = style.material {
            ZStack {
                LiquidGlassPanelBackground(
                    material: material,
                    shape: AnyShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)),
                    opacity: 1, connectorHeight: 0, panelHeight: Self.height,
                    edge: .floating, glassTint: style.tint)
                // The palette is read line by line, so it frosts the glass more than the island does.
                (style.isLight ? Color.white : Color.black)
                    .opacity(PaletteGlassStyle.scrimOpacity(material: material, density: settings.glassDensity))
                    .allowsHitTesting(false)
            }
        } else {
            AppDetailGlassBackground(accent: .clear)
        }
    }

    private var searchRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(IslandTheme.Text.secondary)
            TextField("", text: $query,
                      prompt: Text(L10n.tr("Komut, dosya, emoji veya hesap ara…")).foregroundStyle(IslandTheme.Text.tertiary))
                .textFieldStyle(.plain)
                .font(.system(size: 20, weight: .regular))
                .focused($focused)
                .onSubmit { if let command = selectedCommand { run(command) } }
            PaletteKeyCap(text: "⌃⌥Space")
        }
        .padding(.horizontal, 22)
        .frame(height: 62)
    }

    private var divider: some View {
        Rectangle().fill(IslandTheme.Surface.divider).frame(height: 1)
    }

    private func resultList(_ sections: [PaletteSectioning.Section]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(sections, id: \.title) { section in
                        Text(section.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(IslandTheme.Text.tertiary)
                            .lineLimit(1)
                            .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2)
                        ForEach(section.commands) { command in
                            PaletteRow(command: command, isSelected: selection == command.id) { run(command) }
                                .id(command.id)
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
            .onChange(of: selection) { _, value in
                if let value { proxy.scrollTo(value) }
            }
        }
    }

    private func footer(count: Int) -> some View {
        HStack(spacing: 10) {
            Text(L10n.tr("\(count) sonuç"))
                .monospacedDigit()
            Spacer(minLength: 8)
            Text(L10n.tr("↑ ↓ seç • ↩ aç • Esc kapat"))
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(IslandTheme.Text.tertiary)
        .lineLimit(1)
        .padding(.horizontal, 22)
        .frame(height: 34)
    }

    /// ⌘↩ runs the selected row's secondary action.
    private var secondaryShortcut: some View {
        Button("") { if let secondary = selectedCommand?.secondaryCommand { run(secondary) } }
            .keyboardShortcut(.return, modifiers: .command)
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }

    // MARK: Selection

    private var selectedCommand: PaletteCommand? {
        let all = matches
        return all.first(where: { $0.id == selection }) ?? all.first
    }

    private func moveSelection(_ offset: Int) {
        let flat = PaletteSectioning.flatten(sections)
        guard !flat.isEmpty else { return }
        let old = flat.firstIndex { $0.id == selection } ?? 0
        selection = flat[min(max(old + offset, 0), flat.count - 1)].id
    }
}

struct PaletteKeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(IslandTheme.Text.secondary)
            .lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(IslandTheme.Surface.fill))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(IslandTheme.Surface.hairline))
            .fixedSize()
    }
}

/// One result row: icon, title and subtitle, and (for the selected row) the key hints.
struct PaletteRow: View {
    let command: PaletteCommand
    let isSelected: Bool
    let activate: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: activate) {
            HStack(spacing: 12) {
                iconView
                VStack(alignment: .leading, spacing: 2) {
                    Text(command.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.Text.primary)
                        .lineLimit(1).truncationMode(.middle)
                    if !command.subtitle.isEmpty {
                        Text(command.subtitle)
                            .font(.system(size: 11.5))
                            .foregroundStyle(IslandTheme.Text.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected { hints }
            }
            .padding(.horizontal, 10)
            .frame(height: CommandPaletteView.rowHeight)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(IslandTheme.Surface.fillStrong)
            } else if hovered {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(IslandTheme.Surface.fill)
            }
        }
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(IslandTheme.Surface.hairline)
            }
        }
        .onHover { hovered = $0 }
        .contextMenu {
            ForEach(command.contextActions) { item in
                Button { item.action() } label: { Label(item.title, systemImage: item.symbol) }
            }
        }
    }

    @ViewBuilder
    private var iconView: some View {
        if let icon = command.icon {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: 30, height: 30)
        } else if let glyph = command.glyph {
            Text(glyph).font(.system(size: 24)).frame(width: 30, height: 30)
        } else {
            Image(systemName: command.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(IslandTheme.Text.primary)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(IslandTheme.Surface.fill))
        }
    }

    private var hints: some View {
        HStack(spacing: 8) {
            hint("↩", L10n.tr("aç"))
            if command.secondaryAction != nil {
                hint("⌘↩", command.secondaryHint ?? L10n.tr("ikincil eylem"))
            }
        }
        .fixedSize()
        .layoutPriority(1)
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            PaletteKeyCap(text: key)
            Text(label).font(.system(size: 11)).foregroundStyle(IslandTheme.Text.secondary).lineLimit(1)
        }
    }
}
