import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Colours for the 16 ANSI slots, tuned separately for dark and light glass.
enum TerminalPalette {
    private static let dark: [(Double, Double, Double)] = [
        (0.35, 0.37, 0.42), (1.00, 0.42, 0.42), (0.40, 0.85, 0.52), (0.98, 0.80, 0.40),
        (0.45, 0.65, 1.00), (0.85, 0.55, 0.98), (0.40, 0.85, 0.90), (0.88, 0.89, 0.92),
        (0.55, 0.57, 0.62), (1.00, 0.58, 0.58), (0.58, 0.95, 0.68), (1.00, 0.90, 0.58),
        (0.62, 0.78, 1.00), (0.93, 0.70, 1.00), (0.58, 0.95, 0.98), (1.00, 1.00, 1.00)
    ]
    private static let light: [(Double, Double, Double)] = [
        (0.20, 0.22, 0.26), (0.78, 0.14, 0.16), (0.10, 0.52, 0.22), (0.62, 0.42, 0.00),
        (0.12, 0.34, 0.80), (0.58, 0.22, 0.74), (0.04, 0.50, 0.56), (0.40, 0.42, 0.46),
        (0.32, 0.34, 0.38), (0.88, 0.22, 0.24), (0.14, 0.62, 0.30), (0.72, 0.50, 0.00),
        (0.20, 0.44, 0.90), (0.68, 0.30, 0.84), (0.08, 0.60, 0.66), (0.08, 0.09, 0.12)
    ]

    static func color(_ color: TerminalColor, isLight: Bool) -> Color {
        switch color {
        case .ansi(let index):
            let table = isLight ? light : dark
            let entry = table[min(max(index, 0), 15)]
            return Color(red: entry.0, green: entry.1, blue: entry.2)
        case let .rgb(r, g, b):
            return Color(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255)
        }
    }

    /// One transcript line as styled text.
    static func attributed(_ line: [TerminalTranscript.Cell], isLight: Bool, size: CGFloat) -> AttributedString {
        var result = AttributedString()
        let defaultColor = WidgetInk.color(0.92, isLight: isLight)
        for run in TerminalTranscript.runs(of: line) {
            var piece = AttributedString(run.text)
            let style = run.style
            piece.font = .system(size: size, weight: style.bold ? .bold : .regular, design: .monospaced)
            piece.foregroundColor = style.foreground.map { color($0, isLight: isLight) } ?? defaultColor
            if style.dim { piece.foregroundColor = (style.foreground.map { color($0, isLight: isLight) } ?? defaultColor).opacity(0.55) }
            if let background = style.background { piece.backgroundColor = color(background, isLight: isLight).opacity(0.55) }
            if style.underline { piece.underlineStyle = .single }
            result.append(piece)
        }
        return result
    }
}

/// The drop-down panel: chips, output, status line and the single input line.
struct QuickTerminalView: View {
    static let size = QuickTerminalPlacement.panelSize
    static let bottomRadius: CGFloat = 24

    @ObservedObject var session: QuickTerminalSession
    let appearance: DashboardAppearance
    var onHide: () -> Void = {}
    var onAddToShelf: (String) -> Void = { _ in }
    var onPickDirectory: () -> Void = {}

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var systemAppearance = PanelSystemAppearanceModel()
    @FocusState private var inputFocused: Bool

    private var style: PaletteGlassStyle {
        PaletteGlassStyle(appearance: appearance, reduceTransparency: reduceTransparency,
                          lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                          systemIsDark: systemAppearance.isDark)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(cornerRadii: .init(topLeading: 0, bottomLeading: Self.bottomRadius,
                                                  bottomTrailing: Self.bottomRadius, topTrailing: 0), style: .continuous)
    }

    var body: some View {
        let style = style
        VStack(spacing: 0) {
            toolbar(isLight: style.isLight)
            if !session.quickCommands.isEmpty { chips }
            divider
            OutputList(transcript: session.transcript, isLight: style.isLight)
            divider
            statusLine
            inputRow
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(IslandTheme.Text.primary)
        .environment(\.widgetPanelIsLight, style.isLight)
        .preferredColorScheme(style.isLight ? .light : .dark)
        .background { glassBackground(style) }
        .clipShape(shape)
        .background(clearShortcut)
        .onAppear { inputFocused = true }
        .onExitCommand(perform: onHide)
    }

    // MARK: Pieces

    @ViewBuilder
    private func glassBackground(_ style: PaletteGlassStyle) -> some View {
        if let material = style.material {
            LiquidGlassPanelBackground(material: material, shape: AnyShape(shape), opacity: 1, connectorHeight: 0,
                                       panelHeight: Self.size.height, edge: .island, glassTint: style.tint)
        } else {
            AppDetailGlassBackground(accent: .clear)
        }
    }

    private var divider: some View {
        Rectangle().fill(IslandTheme.Surface.divider).frame(height: 1)
    }

    private func toolbar(isLight: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "terminal")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(IslandTheme.Text.secondary)
                .accessibilityHidden(true)
            Menu {
                ForEach(session.recentDirectories, id: \.self) { path in
                    Button(TerminalDirectories.display(path)) { session.setDirectory(path) }
                }
                if !session.recentDirectories.isEmpty { Divider() }
                Button(L10n.tr("Klasör seç…"), action: onPickDirectory)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "folder").font(.system(size: 11, weight: .medium))
                    Text(verbatim: TerminalDirectories.display(session.workingDirectory))
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(IslandCapsuleOutline(color: IslandTheme.Surface.hairline))
                .contentShape(Capsule())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(maxWidth: 300, alignment: .leading)
            .accessibilityLabel(L10n.tr("Çalışma klasörü"))
            Spacer(minLength: 8)
            IslandIconButton(symbol: "doc.on.doc", size: 12, label: L10n.tr("Çıktıyı kopyala")) { session.copyOutput() }
                .help(L10n.tr("Çıktıyı kopyala"))
            IslandIconButton(symbol: "tray.and.arrow.down", size: 12, label: L10n.tr("Rafa metin olarak ekle")) {
                let text = session.outputText
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onAddToShelf(text) }
            }
            .help(L10n.tr("Rafa metin olarak ekle"))
            IslandIconButton(symbol: "trash", size: 12, label: L10n.tr("Temizle")) { session.clear() }
                .help(L10n.tr("Temizle (⌘K)"))
            IslandIconButton(symbol: "chevron.up", size: 12, label: L10n.tr("Gizle"), action: onHide)
                .help(L10n.tr("Gizle (Esc)"))
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(session.quickCommands) { chip in
                    Button { session.run(chip.command, directory: chip.directory) } label: {
                        Text(verbatim: chip.name)
                            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(Capsule().fill(IslandTheme.Surface.fill))
                            .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.hairline))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(IslandButtonStyle())
                    .disabled(session.isRunning)
                    .help(chip.command)
                    .accessibilityLabel(chip.name)
                }
            }
            .padding(.horizontal, 12)
        }
        .frame(height: 30)
        .padding(.bottom, 4)
    }

    private var statusLine: some View {
        HStack(spacing: 8) {
            if session.isRunning, let started = session.runStartedAt {
                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                TimelineView(.periodic(from: started, by: 1)) { context in
                    Text(verbatim: L10n.tr("Çalışıyor") + " · " + XcodeBuildFormat.clock(context.date.timeIntervalSince(started)))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(IslandTheme.Text.secondary)
                }
                Spacer(minLength: 8)
                Button { session.stop() } label: {
                    Label(L10n.tr("Durdur"), systemImage: "stop.fill")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .overlay(IslandCapsuleOutline(color: Color.red.opacity(0.8)))
                        .foregroundStyle(Color.red)
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandButtonStyle())
            } else if let run = session.lastRun {
                Image(systemName: run.status.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(run.status.succeeded ? Color.green : Color.red)
                Text(verbatim: run.status.text)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            } else {
                Text(verbatim: L10n.tr("Komutu yazıp Return'e basın"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(IslandTheme.Text.tertiary)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 26)
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            Text(verbatim: "❯")
                .font(.system(size: 13, weight: .bold, design: .monospaced))
                .foregroundStyle(IslandTheme.Text.secondary)
            TextField(session.isRunning ? L10n.tr("Komut çalışıyor…") : L10n.tr("Komut"), text: $session.input)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .focused($inputFocused)
                .disabled(session.isRunning)
                .onSubmit { session.submit() }
                .onKeyPress(.upArrow) { session.historyUp(); return .handled }
                .onKeyPress(.downArrow) { session.historyDown(); return .handled }
                .accessibilityLabel(L10n.tr("Komut"))
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .background(IslandTheme.Surface.fill)
    }

    private var clearShortcut: some View {
        Button("") { session.clear() }
            .keyboardShortcut("k", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }
}

/// Scrolling monospaced output. Long lines wrap; the view stays pinned to the newest line.
struct OutputList: View {
    let transcript: TerminalTranscript
    let isLight: Bool

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 0) {
                if transcript.droppedLines > 0 {
                    Text(verbatim: String(format: L10n.tr("… önceki %d satır gösterilmiyor"), transcript.droppedLines))
                        .font(.system(size: 10.5, design: .rounded))
                        .foregroundStyle(IslandTheme.Text.tertiary)
                        .padding(.bottom, 4)
                }
                ForEach(Array(transcript.lines.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? AttributedString(" ") : TerminalPalette.attributed(line, isLight: isLight, size: 11.5))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .textSelection(.enabled)
        }
        .defaultScrollAnchor(.bottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if transcript.isEmpty {
                Text(verbatim: L10n.tr("Çıktı burada görünür"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(IslandTheme.Text.tertiary)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Small capsule shown while the panel is hidden but a command still runs.
struct QuickTerminalBadgeView: View {
    @ObservedObject var session: QuickTerminalSession
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                if session.isRunning, let started = session.runStartedAt {
                    ProgressView().controlSize(.small).scaleEffect(0.6).frame(width: 12, height: 12)
                    TimelineView(.periodic(from: started, by: 1)) { context in
                        Text(verbatim: XcodeBuildFormat.clock(context.date.timeIntervalSince(started)))
                    }
                } else if let run = session.lastRun {
                    Image(systemName: run.status.succeeded ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(run.status.succeeded ? Color.green : Color.red)
                    Text(verbatim: run.status.succeeded ? L10n.tr("Bitti") : L10n.tr("Hata"))
                }
                Image(systemName: "terminal").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color.white)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(QuickTerminalBadgeBackground())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("Hızlı terminal"))
        .accessibilityHint(L10n.tr("Paneli açar"))
    }
}

private struct QuickTerminalBadgeBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            Capsule().fill(Color(white: 0.14))
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            AppGlassMaterialView().clipShape(Capsule())
        }
    }
}
