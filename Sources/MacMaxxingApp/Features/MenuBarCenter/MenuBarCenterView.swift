import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// The Liquid Glass control center: a four-column grid of live tiles.
struct MenuBarCenterView: View {
    static let width: CGFloat = 340
    static let cornerRadius: CGFloat = 22
    static let padding: CGFloat = 12
    static let spacing: CGFloat = 8
    static let rowHeight: CGFloat = 64

    static func height(rowCount: Int) -> CGFloat {
        let rows = CGFloat(max(rowCount, 1))
        return padding * 2 + rows * rowHeight + (rows - 1) * spacing
    }

    static func tileWidth(span: Int) -> CGFloat {
        let columns = CGFloat(MenuBarGridPacker.columns)
        let cell = (width - padding * 2 - spacing * (columns - 1)) / columns
        return cell * CGFloat(span) + spacing * CGFloat(span - 1)
    }

    let tiles: [MenuBarTile]
    let snapshot: MenuBarCenterSnapshot
    let actions: MenuBarCenterActions
    let appearance: DashboardAppearance
    var dismiss: () -> Void = {}

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var systemAppearance = PanelSystemAppearanceModel()
    @FocusState private var focused: MenuBarTile?

    private var style: PaletteGlassStyle {
        PaletteGlassStyle(appearance: appearance, reduceTransparency: reduceTransparency,
                          lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                          systemIsDark: systemAppearance.isDark)
    }

    private var rows: [[MenuBarPlacedTile]] { MenuBarGridPacker.pack(tiles) }

    var body: some View {
        let style = style
        let rows = rows
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: Self.spacing) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: Self.spacing) {
                        ForEach(row, id: \.tile) { placed in
                            tile(placed, date: context.date)
                                .frame(width: Self.tileWidth(span: placed.span), height: Self.rowHeight)
                        }
                    }
                }
            }
            .padding(Self.padding)
        }
        .frame(width: Self.width, height: Self.height(rowCount: rows.count))
        .foregroundStyle(IslandTheme.Text.primary)
        .environment(\.widgetPanelIsLight, style.isLight)
        .preferredColorScheme(style.isLight ? .light : .dark)
        .background { glassBackground(style, height: Self.height(rowCount: rows.count)) }
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .onMoveCommand { move($0, in: rows.flatMap { $0 }.map(\.tile)) }
        .onExitCommand { dismiss() }
    }

    @ViewBuilder
    private func glassBackground(_ style: PaletteGlassStyle, height: CGFloat) -> some View {
        if let material = style.material {
            LiquidGlassPanelBackground(
                material: material,
                shape: AnyShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)),
                opacity: 1, connectorHeight: 0, panelHeight: height,
                edge: .floating, glassTint: style.tint)
        } else {
            AppDetailGlassBackground(accent: .clear)
        }
    }

    private func move(_ direction: MoveCommandDirection, in order: [MenuBarTile]) {
        let focusable = order.filter { Self.isSingleAction($0) }
        guard !focusable.isEmpty else { return }
        let current = focused.flatMap { focusable.firstIndex(of: $0) } ?? -1
        switch direction {
        case .right, .down: focused = focusable[min(current + 1, focusable.count - 1)]
        case .left, .up: focused = focusable[max(current - 1, 0)]
        @unknown default: break
        }
    }

    private static func isSingleAction(_ tile: MenuBarTile) -> Bool {
        switch tile {
        case .stayAwake, .focusTimer, .mute, .shelf, .nextEvent: return true
        case .nowPlaying, .power, .systemLoad, .shortcuts: return false
        }
    }

    // MARK: Tiles

    @ViewBuilder
    private func tile(_ placed: MenuBarPlacedTile, date: Date) -> some View {
        let wide = placed.span >= 2
        switch placed.tile {
        case .nowPlaying: NowPlayingTile(media: snapshot.media, actions: actions, wide: placed.span >= 3)
        case .stayAwake: stayAwakeTile(wide: wide, date: date)
        case .focusTimer: focusTile(wide: wide, date: date)
        case .mute: muteTile(wide: wide)
        case .nextEvent: eventTile(wide: wide)
        case .power: PowerTile(power: snapshot.power, wide: wide)
        case .systemLoad: LoadTile(cpu: snapshot.cpuLoad, memory: snapshot.memoryUsage, wide: wide)
        case .shelf: shelfTile(wide: wide)
        case .shortcuts: ShortcutsTile(actions: actions)
        }
    }

    private func stayAwakeTile(wide: Bool, date: Date) -> some View {
        let detail: String
        if !snapshot.awakeActive {
            detail = L10n.tr("Kapalı")
        } else if let end = snapshot.awakeEndsAt {
            detail = MenuBarCenterFormat.remaining(max(0, end.timeIntervalSince(date)))
        } else {
            detail = L10n.tr("Süresiz")
        }
        return MenuBarTileButton(tile: .stayAwake, symbol: snapshot.awakeActive ? "sun.max.fill" : "sun.max",
                                 title: MenuBarTile.stayAwake.title, detail: detail, wide: wide,
                                 active: snapshot.awakeActive, focus: $focused, action: actions.toggleAwake)
    }

    private func focusTile(wide: Bool, date: Date) -> some View {
        let focus = snapshot.focus
        let total = max(1, focus?.totalSeconds ?? 25 * 60)
        let remaining: Int
        if let focus, focus.isRunning, let end = focus.endsAt {
            remaining = max(0, Int(end.timeIntervalSince(date).rounded(.up)))
        } else {
            remaining = focus?.remainingSeconds ?? total
        }
        let running = focus?.isRunning == true
        let idle = focus == nil || (!running && focus?.isPaused != true)
        let detail = idle ? L10n.tr("25 dk başlat") : MenuBarCenterFormat.clock(remaining)
        let title = focus?.phaseTitle ?? MenuBarTile.focusTimer.title
        return MenuBarTileButton(tile: .focusTimer, symbol: running ? "pause.fill" : "play.fill",
                                 title: title, detail: detail, wide: wide, active: running,
                                 ring: idle ? nil : 1 - Double(remaining) / Double(total),
                                 focus: $focused, action: actions.focusPrimary)
    }

    private func muteTile(wide: Bool) -> some View {
        MenuBarTileButton(tile: .mute, symbol: snapshot.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                          title: MenuBarTile.mute.title, detail: snapshot.isMuted ? L10n.tr("Açık") : L10n.tr("Kapalı"),
                          wide: wide, active: snapshot.isMuted, focus: $focused, action: actions.toggleMute)
    }

    private func shelfTile(wide: Bool) -> some View {
        MenuBarTileButton(tile: .shelf, symbol: snapshot.shelfCount > 0 ? "tray.full.fill" : "tray",
                          title: MenuBarTile.shelf.title, detail: "\(snapshot.shelfCount)", wide: wide,
                          active: snapshot.shelfCount > 0, focus: $focused, action: actions.openShelf)
    }

    @ViewBuilder
    private func eventTile(wide: Bool) -> some View {
        if let event = snapshot.event {
            if let url = event.meetingURL {
                MenuBarTileButton(tile: .nextEvent, symbol: "video.fill", title: event.title,
                                  detail: wide ? "\(L10n.tr("Katıl")) • \(event.timeText)" : L10n.tr("Katıl"),
                                  wide: wide, active: true, focus: $focused) { actions.joinEvent(url) }
            } else {
                MenuBarTileButton(tile: .nextEvent, symbol: "calendar", title: event.title, detail: event.timeText,
                                  wide: wide, active: false, focus: $focused, action: actions.openShelf, isInert: true)
            }
        } else {
            MenuBarTileButton(tile: .nextEvent, symbol: "calendar", title: MenuBarTile.nextEvent.title,
                              detail: L10n.tr("Etkinlik yok"), wide: wide, active: false,
                              focus: $focused, action: {}, isInert: true)
        }
    }
}

// MARK: - Shared pieces

enum MenuBarCenterFormat {
    static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", max(0, seconds) / 60, max(0, seconds) % 60)
    }

    static func remaining(_ interval: TimeInterval) -> String {
        let minutes = Int((interval / 60).rounded(.up))
        if minutes >= 60 { return L10n.tr("\(minutes / 60) sa \(minutes % 60) dk") }
        return L10n.tr("\(max(minutes, 0)) dk")
    }
}

private extension View {
    func menuBarTileSurface(active: Bool, radius: CGFloat = 16) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(active ? IslandTheme.Surface.fillStrong : IslandTheme.Surface.fill))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(active ? IslandTheme.Surface.outline : IslandTheme.Surface.hairline))
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// A one-action tile: icon (or progress ring), title and a short value.
private struct MenuBarTileButton: View {
    let tile: MenuBarTile
    let symbol: String
    let title: String
    let detail: String
    let wide: Bool
    let active: Bool
    var ring: Double?
    var focus: FocusState<MenuBarTile?>.Binding
    let action: () -> Void
    var isInert = false

    var body: some View {
        Button(action: action) {
            Group {
                if wide {
                    HStack(spacing: 10) {
                        icon
                        texts
                        Spacer(minLength: 0)
                    }
                } else {
                    VStack(spacing: 4) {
                        icon
                        Text(detail)
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(IslandTheme.Text.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
            .padding(.horizontal, wide ? 12 : 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: wide ? .leading : .center)
            .menuBarTileSurface(active: active)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(IslandButtonStyle())
        .focused(focus, equals: tile)
        .disabled(isInert)
        .accessibilityLabel(title)
        .accessibilityValue(detail)
    }

    private var icon: some View {
        ZStack {
            if let ring {
                Circle().stroke(IslandTheme.Surface.track, lineWidth: 2.5)
                Circle().trim(from: 0, to: min(max(ring, 0), 1))
                    .stroke(IslandTheme.Text.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Image(systemName: symbol)
                .font(.system(size: ring == nil ? 18 : 12, weight: .semibold))
                .foregroundStyle(active ? IslandTheme.Text.primary : IslandTheme.Text.secondary)
        }
        .frame(width: 30, height: 30)
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .foregroundStyle(IslandTheme.Text.primary)
                .lineLimit(1).truncationMode(.tail)
            Text(detail)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(IslandTheme.Text.secondary)
                .lineLimit(1).truncationMode(.tail)
        }
    }
}

private struct NowPlayingTile: View {
    let media: MenuBarCenterSnapshot.Media?
    let actions: MenuBarCenterActions
    let wide: Bool

    var body: some View {
        HStack(spacing: 10) {
            cover
            VStack(alignment: .leading, spacing: 2) {
                Text(media?.title ?? L10n.tr("Hiçbir şey çalmıyor"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(media == nil ? IslandTheme.Text.secondary : IslandTheme.Text.primary)
                    .lineLimit(1).truncationMode(.tail)
                if let artist = media?.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(IslandTheme.Text.secondary)
                        .lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if media != nil {
                HStack(spacing: 0) {
                    IslandIconButton(symbol: "backward.fill", size: 12, label: L10n.tr("Önceki"), action: actions.previousTrack)
                    IslandIconButton(symbol: media?.isPlaying == true ? "pause.fill" : "play.fill", size: 15,
                                     label: media?.isPlaying == true ? L10n.tr("Duraklat") : L10n.tr("Oynat"),
                                     action: actions.togglePlayPause)
                    IslandIconButton(symbol: "forward.fill", size: 12, label: L10n.tr("Sonraki"), action: actions.nextTrack)
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .menuBarTileSurface(active: media?.isPlaying == true)
    }

    private var cover: some View {
        Group {
            if let artwork = media?.artwork {
                Image(nsImage: artwork).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(IslandTheme.Text.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(IslandTheme.Surface.fill)
            }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct PowerTile: View {
    let power: PowerMetrics?
    let wide: Bool

    private var percentText: String { power?.batteryPercent.map { "%\($0)" } ?? "–" }

    private var detail: String {
        guard let power else { return L10n.tr("Veri yok") }
        if let watts = power.incomingWatts ?? power.systemLoadWatts, power.isConnected || power.isCharging {
            return String(format: "%.0f W", watts)
        }
        if let load = power.systemLoadWatts { return String(format: "%.1f W", load) }
        return power.isCharging ? L10n.tr("Şarj oluyor") : L10n.tr("Pilde")
    }

    private var symbol: String {
        guard let power else { return "battery.0percent" }
        if power.isCharging { return "battery.100percent.bolt" }
        switch power.batteryPercent ?? 0 {
        case 88...: return "battery.100percent"
        case 63...: return "battery.75percent"
        case 38...: return "battery.50percent"
        case 13...: return "battery.25percent"
        default: return "battery.0percent"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(IslandTheme.Text.secondary)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(percentText)
                    .font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .menuBarTileSurface(active: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(MenuBarTile.power.title)
    }
}

private struct LoadTile: View {
    let cpu: Double?
    let memory: Double?
    let wide: Bool

    var body: some View {
        VStack(spacing: 7) {
            bar(label: L10n.tr("İşlemci"), value: cpu)
            bar(label: L10n.tr("Bellek"), value: memory)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .menuBarTileSurface(active: false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(MenuBarTile.systemLoad.title)
    }

    private func bar(label: String, value: Double?) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(IslandTheme.Text.secondary)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 48, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(IslandTheme.Surface.track)
                    Capsule().fill(IslandTheme.Text.primary.opacity(0.85))
                        .frame(width: proxy.size.width * CGFloat(min(max(value ?? 0, 0), 1)))
                }
            }
            .frame(height: 5)
            Text(value.map { "\(Int(($0 * 100).rounded()))" } ?? "–")
                .font(.system(size: 10, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(IslandTheme.Text.tertiary)
                .frame(width: 22, alignment: .trailing)
        }
    }
}

private struct ShortcutsTile: View {
    let actions: MenuBarCenterActions

    var body: some View {
        HStack(spacing: 0) {
            item("magnifyingglass", L10n.tr("Komut Paleti"), actions.openPalette)
            item("note.text", L10n.tr("Hızlı Notlar"), actions.openNotes)
            item("text.viewfinder", L10n.tr("Ekrandan metin oku"), actions.readScreenText)
            item("gearshape", L10n.tr("Ayarlar"), actions.openSettings)
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .menuBarTileSurface(active: false)
    }

    private func item(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(IslandTheme.Text.primary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandButtonStyle())
        .help(label)
        .accessibilityLabel(label)
    }
}
