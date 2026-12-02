import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Kapak renginde, çalarken hareket eden küçük dalga formu.
struct IslandWaveform: View {
    let isPlaying: Bool
    let color: Color
    var barCount = 5
    var height: CGFloat = 16
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animated = isPlaying && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: !animated)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate
            let live = animated ? AudioLevelMonitor.shared.levels() : nil
            HStack(alignment: .center, spacing: 2.5) {
                ForEach(0..<barCount, id: \.self) { index in
                    let canned = animated
                        ? 0.28 + 0.72 * (sin(phase * 3.4 + Double(index) * 1.15) * 0.5 + 0.5)
                        : [0.4, 0.7, 1, 0.62, 0.45, 0.8][index % 6]
                    let level = animated ? AudioLevelFallback.barHeight(live: live, index: index, canned: canned) : canned
                    Capsule()
                        .fill(color.opacity(isPlaying ? 0.95 : 0.42))
                        .frame(width: 3, height: height * level)
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

/// Ana ve Medya sekmesinde ortak oynatıcı: kapak, başlık, ilerleme çubuğu ve kontroller.
struct IslandMediaPlayerView: View {
    enum Style { case home, media }

    @ObservedObject var model: IslandModel
    let style: Style
    @Environment(\.widgetMediaArtworkTintEnabled) private var tintEnabled
    @Environment(\.widgetPanelIsLight) private var panelIsLight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scrubFraction: Double?
    @State private var showsOutputPicker = false

    private var snapshot: NowPlayingSnapshot? { model.nowPlaying ?? model.lastPlayed }
    private var isPlaying: Bool { model.nowPlaying?.state == .playing }
    private var accent: Color {
        let neutral = WidgetInk.color(1, isLight: panelIsLight)
        return tintEnabled ? (model.accent ?? neutral) : neutral
    }
    private var large: Bool { style == .media }
    private var artworkSize: CGFloat {
        style == .home ? IslandLayoutMetrics.homeArtwork : IslandLayoutMetrics.mediaArtwork
    }
    private var idleArtworkSize: CGFloat {
        style == .home ? IslandLayoutMetrics.homeIdleArtwork : IslandLayoutMetrics.mediaIdleArtwork
    }
    private var playSize: CGFloat { style == .home ? 38 : 44 }
    /// Işığın oynatıcı sütunundan dış boşluğa taşabildiği pay (ada şeklinin içinde kalır).
    private static let glowBleed: CGFloat = 20
    private var trackKey: String { "\(snapshot?.title ?? "")|\(snapshot?.artist ?? "")" }
    private var artworkID: ObjectIdentifier? { model.artwork.map(ObjectIdentifier.init) }

    var body: some View {
        if let snapshot {
            player(snapshot)
        } else {
            idle
        }
    }

    // MARK: Dolu durum

    private func player(_ snapshot: NowPlayingSnapshot) -> some View {
        HStack(alignment: .center, spacing: IslandTheme.Spacing.l) {
            artworkView
                .overlay(alignment: .bottomTrailing) { sourceBadge(snapshot.appName) }
                .islandStagger(0, trigger: model.openCount)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: IslandTheme.Spacing.s) {
                    VStack(alignment: .leading, spacing: IslandTheme.Spacing.xs) {
                        Text(verbatim: snapshot.title ?? snapshot.appName ?? L10n.tr("Çalan medya"))
                            .islandFont(IslandTheme.Typography.title(large: large))
                            .foregroundStyle(IslandTheme.Text.primary)
                            .lineLimit(1)
                        HStack(spacing: 0) {
                            if let artist = snapshot.artist ?? snapshot.albumTitle {
                                Text(verbatim: artist)
                                    .islandFont(IslandTheme.Typography.secondary(large: large))
                                    .foregroundStyle(IslandTheme.Text.secondary)
                                    .lineLimit(1)
                            }
                            if style == .media {
                                Spacer(minLength: 4)
                                utilityButtons
                            }
                        }
                    }
                    .id(trackKey)
                    .transition(.opacity)
                    Spacer(minLength: 4)
                    IslandWaveform(isPlaying: isPlaying, color: accent)
                        .padding(.top, 3)
                }
                .islandStagger(1, trigger: model.openCount)
                Spacer(minLength: 6)
                VStack(alignment: .leading, spacing: 0) {
                    scrubber(snapshot)
                    Spacer(minLength: style == .home ? 8 : 12)
                    transport
                }
                .islandStagger(2, trigger: model.openCount)
            }
            .frame(height: artworkSize)
        }
        .animation(IslandMotion.trackChange, value: trackKey)
        .background(alignment: .leading) { ambientGlow }
    }

    /// Kapaktan türeyen, güçlü bulanık ve düşük opaklıklı ışık. Yalnızca bu görüntü bulanır;
    /// oynatıcı sütununun sınırında kırpılır ve cam katmanına dokunmaz.
    @ViewBuilder
    private var ambientGlow: some View {
        if let artwork = model.artwork, let glow = ArtworkAmbientImage.image(for: artwork) {
            GeometryReader { proxy in
                let side = artworkSize * 1.9
                // Bulanıklık ve doygunluk kapak değişince bir kez önceden hesaplanır (CoreImage, önbellekli).
                Image(nsImage: glow)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
                    .opacity(isPlaying ? 0.34 : 0.2)
                    .mask(
                        RadialGradient(
                            colors: [.white, .white.opacity(0)],
                            center: .center, startRadius: side * 0.1, endRadius: side * 0.38
                        )
                    )
                    .position(x: artworkSize / 2 + Self.glowBleed, y: proxy.size.height / 2)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .id(ObjectIdentifier(artwork))
                    .transition(.opacity)
            }
            .padding(EdgeInsets(top: -Self.glowBleed, leading: -Self.glowBleed, bottom: -Self.glowBleed, trailing: 0))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .animation(IslandMotion.trackChange, value: artworkID)
        }
    }

    private var artworkView: some View {
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.artwork, style: .continuous)
        return ZStack {
            if let artwork = model.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: artworkSize, height: artworkSize)
                    .id(ObjectIdentifier(artwork))
                    .transition(.opacity)
            } else {
                ZStack {
                    LinearGradient(
                        colors: [WidgetInk.color(0.12, isLight: panelIsLight), WidgetInk.color(0.05, isLight: panelIsLight)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                    Image(systemName: "music.note")
                        .font(.system(size: artworkSize * 0.32, weight: .semibold))
                        .foregroundStyle(IslandTheme.Text.tertiary)
                }
            }
        }
        .frame(width: artworkSize, height: artworkSize)
        .clipShape(shape)
        .overlay(shape.strokeBorder(WidgetInk.fg(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.26), radius: 6, x: 0, y: 3)
        .opacity(isPlaying ? 1 : 0.72)
        .animation(IslandMotion.trackChange, value: artworkID)
        .accessibilityHidden(true)
    }

    /// Çalan uygulamanın simgesi, kapağın alt köşesinde.
    @ViewBuilder
    private func sourceBadge(_ appName: String?) -> some View {
        if let icon = MediaSourceIcon.icon(forAppName: appName) {
            let size: CGFloat = style == .home ? 22 : 26
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(.black.opacity(0.35), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                .offset(x: 8, y: 0)
                .accessibilityLabel(appName ?? "")
        } else if let symbol = MediaSourceIcon.fallbackSymbol(forAppName: appName) {
            let size: CGFloat = style == .home ? 22 : 26
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).fill(Color.black.opacity(0.55)))
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                )
                .offset(x: 8, y: 0)
                .accessibilityLabel(appName ?? "")
        }
    }

    /// Medya sekmesinde sözler ve ses çıkışı seçici.
    private var utilityButtons: some View {
        HStack(spacing: 0) {
            favoriteButton
            Button(action: { model.setLyricsEnabled(!model.lyricsEnabled) }) {
                Image(systemName: model.lyricsEnabled ? "quote.bubble.fill" : "quote.bubble")
                    .islandFont(IslandTheme.Typography.headline)
                    .foregroundStyle(model.lyricsEnabled ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.78)))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel(L10n.tr("Sözler"))
            .accessibilityAddTraits(model.lyricsEnabled ? .isSelected : [])
            .help(L10n.tr("Sözler"))
            outputButton
        }
    }

    /// Yalnızca Apple Music çalarken ve beğeni durumu okunabildiğinde görünür.
    @ViewBuilder
    private var favoriteButton: some View {
        if model.canFavorite {
            let liked = snapshot?.isFavorite == true
            Button(action: { model.toggleFavorite() }) {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .islandFont(IslandTheme.Typography.headline)
                    .foregroundStyle(liked ? AnyShapeStyle(Color(red: 1, green: 0.32, blue: 0.42)) : AnyShapeStyle(WidgetInk.fg(0.78)))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel(L10n.tr("Beğen"))
            .accessibilityValue(liked ? L10n.tr("Açık") : L10n.tr("Kapalı"))
            .accessibilityAddTraits(liked ? .isSelected : [])
            .help(L10n.tr("Beğen"))
        }
    }

    private var outputButton: some View {
        IslandIconButton(symbol: "airplayaudio", size: style == .home ? 14 : 13, label: L10n.tr("Ses çıkışı")) {
            showsOutputPicker.toggle()
        }
        .popover(isPresented: $showsOutputPicker, arrowEdge: .bottom) {
            IslandOutputDevicePicker(model: model) { showsOutputPicker = false }
        }
    }

    // MARK: İlerleme

    private func scrubber(_ snapshot: NowPlayingSnapshot) -> some View {
        let duration = snapshot.duration ?? 0
        return GatedTimelineView(interval: 1, paused: (model.nowPlaying ?? snapshot).state != .playing) { now in
            let elapsed = model.elapsed(at: now, of: model.nowPlaying ?? snapshot) ?? 0
            let fraction = duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
            let shown = scrubFraction ?? fraction
            HStack(spacing: IslandTheme.Spacing.s) {
                Text(verbatim: duration > 0 ? Self.format(shown * duration) : "–:––")
                    .frame(minWidth: 30, alignment: .leading)
                IslandProgressBar(fraction: shown, tint: accent, enabled: duration > 0 && model.nowPlaying != nil) { value in
                    scrubFraction = value
                } onCommit: { value in
                    scrubFraction = nil
                    model.seek(to: IslandProgressBar.seconds(fraction: value, duration: duration))
                }
                Text(verbatim: duration > 0 ? "-" + Self.format(max(0, duration - shown * duration)) : "–:––")
                    .frame(minWidth: 34, alignment: .trailing)
            }
            .islandFont(IslandTheme.Typography.time)
            .foregroundStyle(IslandTheme.Text.secondary)
        }
    }

    static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    // MARK: Kontroller

    private var transport: some View {
        HStack(spacing: style == .home ? 20 : (model.playbackModes == nil ? 26 : 14)) {
            Spacer(minLength: 0)
            if style == .media, let modes = model.playbackModes {
                modeButton(symbol: "shuffle", active: modes.shuffle, label: L10n.tr("Karıştır")) { model.toggleShuffle() }
            }
            IslandIconButton(symbol: "backward.fill", size: 16, label: L10n.tr("Önceki")) { model.previous() }
            Button(action: { model.togglePlayPause() }) {
                ZStack {
                    Circle().fill(WidgetInk.fg(0.94))
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: playSize * 0.4, weight: .bold))
                        .foregroundStyle(IslandTheme.Accent.onControlFill(panelIsLight: panelIsLight))
                        .offset(x: isPlaying ? 0 : 1)
                }
                .frame(width: playSize, height: playSize)
            }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel(isPlaying ? L10n.tr("Duraklat") : L10n.tr("Oynat"))
            IslandIconButton(symbol: "forward.fill", size: 16, label: L10n.tr("Sonraki")) { model.next() }
            if style == .media, let modes = model.playbackModes {
                modeButton(symbol: "repeat", active: modes.repeat, label: L10n.tr("Tekrarla")) { model.toggleRepeat() }
            }
            Spacer(minLength: 0)
        }
        .overlay(alignment: .trailing) {
            if style == .home { outputButton }
        }
        .accessibilitySortPriority(1)
    }

    /// Karıştır / tekrarla: açıkken kapak vurgusu ve altında nokta, kapalıyken sönük.
    private func modeButton(symbol: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol)
                    .islandFont(IslandTheme.Typography.headline)
                    .foregroundStyle(active ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.55)))
                Circle().fill(active ? accent : .clear).frame(width: 3, height: 3)
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(label)
        .accessibilityValue(active ? L10n.tr("Açık") : L10n.tr("Kapalı"))
        .help(label)
    }

    // MARK: Boş durum

    private var idle: some View {
        IslandMediaIdleView(model: model, artworkSize: idleArtworkSize, large: large)
    }
}

/// Medya çalmıyorken oynatıcının yeri. Çalışmayan denetimler göstermez: tek işlev müziği açmaktır.
/// Dar karoda önce açıklama ve düğme yazısı bırakılır; en dar karoda simge başlığın üstüne çıkar,
/// böylece başlık hiç kesilmez.
struct IslandMediaIdleView: View {
    @ObservedObject var model: IslandModel
    let artworkSize: CGFloat
    var large = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            layout(.labelled)
            layout(.icon)
            stacked
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private enum Action { case labelled, icon }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 6) {
            artwork(size: min(artworkSize, 36))
                .islandStagger(0, trigger: model.openCount)
            Text(verbatim: L10n.tr("Müzik çalmıyor"))
                .islandFont(IslandTheme.Typography.headline)
                .foregroundStyle(IslandTheme.Text.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .islandStagger(1, trigger: model.openCount)
        }
    }

    private func layout(_ action: Action) -> some View {
        HStack(alignment: .center, spacing: IslandTheme.Spacing.m + 2) {
            artwork(size: artworkSize)
                .islandStagger(0, trigger: model.openCount)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: L10n.tr("Müzik çalmıyor"))
                    .islandFont(IslandTheme.Typography.title(large: large))
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                    .fixedSize()
                if action == .labelled {
                    Text(verbatim: L10n.tr("Çalmaya başlayınca burada görünür."))
                        .islandFont(IslandTheme.Typography.secondary(large: large))
                        .foregroundStyle(IslandTheme.Text.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .islandStagger(1, trigger: model.openCount)
            Spacer(minLength: IslandTheme.Spacing.s)
            openButton(action)
                .islandStagger(2, trigger: model.openCount)
        }
    }

    /// Boş kapak değil, müzik uygulaması simgesi hissi veren renkli karo.
    private func artwork(size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
        return ZStack {
            shape.fill(LinearGradient(
                colors: [Color(red: 0.99, green: 0.36, blue: 0.48), Color(red: 0.62, green: 0.3, blue: 0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
            Image(systemName: "music.note")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
        .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func openButton(_ action: Action) -> some View {
        // Düzenlemede karo denetimleri bu köşededir ve içerik tıklanmaz.
        if model.isEditingHome {
            EmptyView()
        } else {
            openButtonBody(action)
        }
    }

    @ViewBuilder
    private func openButtonBody(_ action: Action) -> some View {
        switch action {
        case .labelled:
            Button(action: { model.openMusicApp() }) {
                Label(L10n.tr("Müzik'i aç"), systemImage: "play.fill")
                    .islandFont(IslandTheme.Typography.button)
                    .foregroundStyle(IslandTheme.Text.primary)
                    .labelStyle(.titleAndIcon)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, IslandTheme.Spacing.l)
                    .frame(height: 34)
                    .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.outline))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandButtonStyle())
        case .icon:
            Button(action: { model.openMusicApp() }) {
                Image(systemName: "play.fill")
                    .islandFont(IslandTheme.Typography.bodyBold)
                    .foregroundStyle(IslandTheme.Text.primary)
                    .frame(width: 34, height: 34)
                    .overlay(Circle().strokeBorder(IslandTheme.Surface.outline, lineWidth: 0.75))
                    .contentShape(Circle())
            }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel(Text(verbatim: L10n.tr("Müzik'i aç")))
            .help(L10n.tr("Müzik'i aç"))
        }
    }
}

/// Sürüklenebilir ilerleme çubuğu: üzerine gelince 4 → 7 pt kalınlaşır, küçük bir topuz çıkar.
struct IslandProgressBar: View {
    let fraction: Double
    let tint: Color
    /// Erişilebilirlik değeri (varsayılan: oran yüzdesi). Oran gerçek değerle aynı değilse verilir.
    var valueText: String?
    var enabled = true
    var onScrub: (Double) -> Void = { _ in }
    var onCommit: (Double) -> Void = { _ in }
    /// Klavye ve VoiceOver ayarlama adımı (0…1 oranı).
    static let adjustStep = 0.05
    @State private var hovering = false
    @State private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let restHeight: CGFloat = 4
    static let activeHeight: CGFloat = 7
    static let knobSize: CGFloat = 12

    /// İmleç x konumundan 0…1 aralığında oran.
    static func fraction(forX x: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(max(x / width, 0), 1))
    }

    /// Orandan saniye; süre bilinmiyorsa 0.
    static func seconds(fraction: Double, duration: TimeInterval) -> TimeInterval {
        guard duration > 0 else { return 0 }
        return min(max(fraction, 0), 1) * duration
    }

    private func adjust(_ delta: Double) -> KeyPress.Result {
        guard enabled else { return .ignored }
        let next = min(max(fraction + delta, 0), 1)
        onScrub(next)
        onCommit(next)
        return .handled
    }

    var body: some View {
        let active = enabled && (hovering || dragging)
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let clamped = min(max(fraction, 0), 1)
            let height = active ? Self.activeHeight : Self.restHeight
            ZStack(alignment: .leading) {
                Capsule().fill(IslandTheme.Surface.track)
                    .frame(height: height)
                Capsule()
                    .fill(tint.opacity(0.95))
                    .frame(width: max(0, width * clamped), height: height)
                Circle()
                    .fill(Color.white)
                    .frame(width: Self.knobSize, height: Self.knobSize)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: width * clamped - Self.knobSize / 2)
                    .scaleEffect(active ? 1 : 0.2)
                    .opacity(active ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard enabled else { return }
                        dragging = true
                        onScrub(Self.fraction(forX: value.location.x, width: width))
                    }
                    .onEnded { value in
                        dragging = false
                        guard enabled else { return }
                        onCommit(Self.fraction(forX: value.location.x, width: width))
                    }
            )
            .onHover { hovering = $0 }
            .animation(IslandMotion.toggle, value: active)
        }
        .frame(height: 16)
        .islandFocusRing(cornerRadius: IslandTheme.Radius.chip)
        .focusable(enabled)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { adjust(-Self.adjustStep) }
        .onKeyPress(.rightArrow) { adjust(Self.adjustStep) }
        .accessibilityElement()
        .accessibilityLabel(L10n.tr("İlerleme"))
        .accessibilityValue(valueText ?? "\(Int((fraction * 100).rounded())) %")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: _ = adjust(Self.adjustStep)
            case .decrement: _ = adjust(-Self.adjustStep)
            @unknown default: break
            }
        }
    }
}

struct IslandIconButton: View {
    let symbol: String
    var size: CGFloat = 15
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(WidgetInk.fg(0.92))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(label)
        .help(label)
    }
}

/// Ses çıkışı seçici: CoreAudio çıkış aygıtları, geçerli olanda onay işareti; tıklayınca varsayılan çıkış değişir.
struct IslandOutputDevicePicker: View {
    @ObservedObject var model: IslandModel
    let dismiss: () -> Void
    @State private var devices: [AudioOutputDevice] = []
    @State private var currentUID: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: L10n.tr("Ses çıkışı"))
                .islandFont(IslandTheme.Typography.caption)
                .foregroundStyle(IslandTheme.Text.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            if devices.isEmpty {
                Text(verbatim: L10n.tr("Çıkış aygıtı bulunamadı"))
                    .islandFont(IslandTheme.Typography.body)
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            ForEach(devices) { device in
                Button {
                    model.selectOutput(device)
                    currentUID = device.uid
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .opacity(device.uid == currentUID ? 1 : 0)
                            .frame(width: 14)
                        Text(verbatim: device.name)
                            .islandFont(IslandTheme.Typography.body)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(device.uid == currentUID ? .isSelected : [])
            }
        }
        .padding(.vertical, 6)
        .frame(minWidth: 190, maxWidth: 260)
        .onAppear {
            devices = model.outputDevices()
            currentUID = model.currentOutputUID()
        }
    }
}
