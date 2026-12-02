import AppKit
import MacMaxxingCore
import SwiftUI

enum PersistentMediaPlayerLayout {
    static let compactSize = NSSize(width: 420, height: 32)
    static let expandedSize = NSSize(width: 560, height: 148)
    static let notchGapWidth: CGFloat = 180
    static let artworkFrameWidth: CGFloat = 5
    static let compactControlWidth: CGFloat = 18
    static let compactExpandHitWidth: CGFloat = 30
    static let compactControlHeight: CGFloat = 32
    static let expandedCollapseHitSize = CGSize(width: 36, height: 36)

    static func size(
        isExpanded: Bool,
        sizePercentage: Int,
        widthAdjustment: Int = AppSettings.defaultTopCapsuleWidthAdjustment
    ) -> NSSize {
        let baseSize = isExpanded ? expandedSize : compactSize
        let scale = CGFloat(sizePercentage) / 100
        return NSSize(
            width: baseSize.width * scale + CGFloat(widthAdjustment),
            height: baseSize.height * scale
        )
    }

    static func windowFrame(
        on screenFrame: NSRect,
        placement: PanelPlacement,
        isExpanded: Bool,
        offsetX: Int = AppSettings.defaultTopCapsuleOffsetX,
        offsetY: Int = AppSettings.defaultTopCapsuleOffsetY,
        sizePercentage: Int = AppSettings.defaultTopCapsuleSizePercentage,
        widthAdjustment: Int = AppSettings.defaultTopCapsuleWidthAdjustment
    ) -> NSRect {
        let size = size(
            isExpanded: isExpanded,
            sizePercentage: sizePercentage,
            widthAdjustment: widthAdjustment
        )
        // Notch ekranında yüzey doğrudan ekranın gerçek üst kenarına oturur.
        // Fiziksel notch orta kısmı örter; iki yandaki medya kanatları menü
        // çubuğunda görünür ve panel büyürken üst kenar yerinden oynamaz.
        let topInset = placement.kind == .notch ? 0 : CGFloat(placement.verticalOffset)
        return NSRect(
            x: screenFrame.midX - size.width / 2 + CGFloat(offsetX),
            y: screenFrame.maxY - size.height - topInset - CGFloat(offsetY),
            width: size.width,
            height: size.height
        )
    }
}

enum PersistentMediaSeek {
    static func target(
        elapsedTime: TimeInterval?,
        duration: TimeInterval?,
        offset: TimeInterval
    ) -> TimeInterval? {
        guard let elapsedTime,
              let duration,
              elapsedTime.isFinite,
              duration.isFinite,
              offset.isFinite,
              duration > 0
        else {
            return nil
        }

        return min(max(elapsedTime + offset, 0), duration)
    }
}

@MainActor
final class PersistentMediaPlayerController {
    private let window: NSPanel
    private var placement: PanelPlacement
    private let onTogglePlayback: () -> Void
    private let onSeekBy: (TimeInterval) -> Void
    private let onSeekTo: (TimeInterval) -> Void
    private let onPrevious: () -> Void
    private let onNext: () -> Void
    private let onToggleShuffle: () -> Void
    private let onToggleRepeat: () -> Void
    private let onOpenDashboard: (NSView) -> Void
    private var hostingController: NSHostingController<PersistentMediaPlayerView>!
    private let suppressor: TopSurfaceSuppressor
    private var snapshot: NowPlayingSnapshot?
    private var isExpanded = false
    private weak var screen: NSScreen?
    private var offsetX = AppSettings.defaultTopCapsuleOffsetX
    private var offsetY = AppSettings.defaultTopCapsuleOffsetY
    private var sizePercentage = AppSettings.defaultTopCapsuleSizePercentage
    private var widthAdjustment = AppSettings.defaultTopCapsuleWidthAdjustment
    private var mediaPlayerOpacity = AppSettings.defaultMediaPlayerOpacity

    init(
        placement: PanelPlacement,
        onTogglePlayback: @escaping () -> Void,
        onSeekBy: @escaping (TimeInterval) -> Void,
        onSeekTo: @escaping (TimeInterval) -> Void,
        onPrevious: @escaping () -> Void,
        onNext: @escaping () -> Void,
        onToggleShuffle: @escaping () -> Void,
        onToggleRepeat: @escaping () -> Void,
        onOpenDashboard: @escaping (NSView) -> Void
    ) {
        self.placement = placement
        self.onTogglePlayback = onTogglePlayback
        self.onSeekBy = onSeekBy
        self.onSeekTo = onSeekTo
        self.onPrevious = onPrevious
        self.onNext = onNext
        self.onToggleShuffle = onToggleShuffle
        self.onToggleRepeat = onToggleRepeat
        self.onOpenDashboard = onOpenDashboard

        window = NSPanel(
            contentRect: NSRect(origin: .zero, size: PersistentMediaPlayerLayout.compactSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.backgroundColor = .clear
        window.isOpaque = false
        // Kompakt oynatıcı menü çubuğunun doğal bir parçası gibi görünmeli.
        // AppKit'in pencere gölgesi şeffaf panelin çevresinde çerçeve benzeri
        // bir hat oluşturduğu için bu panel hiçbir durumda gölge çizmez.
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        window.acceptsMouseMovedEvents = true
        suppressor = TopSurfaceSuppressor(window: window)

        hostingController = NSHostingController(rootView: makeView())
        window.contentViewController = hostingController
    }

    var anchorView: NSView {
        hostingController.view
    }

    /// Hedef ekran değişince kapsülün yerleşimi (çentikli/çentiksiz) o ekrana göre yenilenir.
    func updatePlacement(for screen: NSScreen?) {
        guard let screen else { return }
        placement = PanelPlacementResolver.placement(for: ScreenProfileProvider.profile(for: screen))
    }

    func show(on screen: NSScreen?) {
        guard let targetScreen = screen ?? NSScreen.main else { return }
        self.screen = targetScreen
        updateWindowFrame(animated: false)
        suppressor.show()
    }

    func hide() {
        isExpanded = false
        updateContent()
        suppressor.hide()
    }

    var isSuppressed: Bool { suppressor.isSuppressed }

    /// Test seam for the backing panel.
    var panelWindow: NSPanel { window }

    func setSuppressed(_ suppressed: Bool, animated: Bool = true) {
        suppressor.setSuppressed(suppressed, animated: animated)
    }

    func update(snapshot: NowPlayingSnapshot?) {
        self.snapshot = snapshot
        updateContent()
    }

    func updateCustomization(
        offsetX: Int,
        offsetY: Int,
        sizePercentage: Int,
        widthAdjustment: Int,
        mediaPlayerOpacity: Double,
        on screen: NSScreen?
    ) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        if let screen { self.screen = screen }
        self.sizePercentage = IslandScreenPreferences.shared.effectiveCapsuleSize(global: sizePercentage, on: self.screen)
        self.widthAdjustment = widthAdjustment
        self.mediaPlayerOpacity = mediaPlayerOpacity
        updateContent()
        updateWindowFrame(animated: window.isVisible)
    }

    private func toggleExpanded() {
        isExpanded.toggle()
        updateContent()
        updateWindowFrame(animated: true)
    }

    private func updateContent() {
        hostingController.rootView = makeView()
    }

    private func makeView() -> PersistentMediaPlayerView {
        PersistentMediaPlayerView(
            snapshot: snapshot,
            isExpanded: isExpanded,
            reservesNotchSpace: placement.kind == .notch,
            sizePercentage: sizePercentage,
            widthAdjustment: widthAdjustment,
            mediaPlayerOpacity: mediaPlayerOpacity,
            onToggleExpanded: { [weak self] in self?.toggleExpanded() },
            onTogglePlayback: onTogglePlayback,
            onSeekBy: onSeekBy,
            onSeekTo: onSeekTo,
            onPrevious: onPrevious,
            onNext: onNext,
            onToggleShuffle: onToggleShuffle,
            onToggleRepeat: onToggleRepeat,
            onOpenDashboard: { [weak self] in
                guard let self else { return }
                self.onOpenDashboard(self.anchorView)
            }
        )
    }

    private func updateWindowFrame(animated: Bool) {
        guard let targetScreen = screen ?? NSScreen.main else { return }
        let frame = PersistentMediaPlayerLayout.windowFrame(
            on: targetScreen.frame,
            placement: placement,
            isExpanded: isExpanded,
            offsetX: offsetX,
            offsetY: offsetY,
            sizePercentage: sizePercentage,
            widthAdjustment: widthAdjustment
        )

        if animated, window.isVisible {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }
}

struct PersistentMediaPlayerView: View {
    let snapshot: NowPlayingSnapshot?
    let isExpanded: Bool
    var reservesNotchSpace = false
    var sizePercentage = AppSettings.defaultTopCapsuleSizePercentage
    var widthAdjustment = AppSettings.defaultTopCapsuleWidthAdjustment
    var mediaPlayerOpacity = AppSettings.defaultMediaPlayerOpacity
    let onToggleExpanded: () -> Void
    let onTogglePlayback: () -> Void
    let onSeekBy: (TimeInterval) -> Void
    let onSeekTo: (TimeInterval) -> Void
    let onPrevious: () -> Void
    let onNext: () -> Void
    let onToggleShuffle: () -> Void
    let onToggleRepeat: () -> Void
    let onOpenDashboard: () -> Void

    private var hasMedia: Bool {
        guard let snapshot else { return false }
        return snapshot.state != .unavailable && snapshot.title?.isEmpty == false
    }

    private var title: String {
        hasMedia ? (snapshot?.title ?? L10n.tr("Çalan medya yok")) : L10n.tr("Çalan medya yok")
    }

    private var subtitle: String {
        guard hasMedia else { return L10n.tr("Müzik veya video başlatın") }
        return snapshot?.artist ?? snapshot?.appName ?? L10n.tr("Medya")
    }

    private var playPauseSymbol: String {
        snapshot?.state == .playing ? "pause.fill" : "play.fill"
    }

    private var canSeek: Bool {
        PersistentMediaSeek.target(
            elapsedTime: snapshot?.elapsedTime,
            duration: snapshot?.duration,
            offset: 0
        ) != nil
    }

    private var isMusicApplication: Bool {
        guard let appName = snapshot?.appName else { return false }
        return ["Music", "Apple Music", "Müzik", "Spotify"].contains {
            $0.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }
    }

    private var accentColor: Color {
        IslandAccent.override() ?? (snapshot?.appName?.localizedCaseInsensitiveCompare("Spotify") == .orderedSame
            ? Color(red: 0.12, green: 0.84, blue: 0.32)
            : Color(red: 0.98, green: 0.18, blue: 0.34))
    }

    private var timelineProgress: CGFloat {
        guard let elapsed = snapshot?.elapsedTime,
              let duration = snapshot?.duration,
              duration > 0
        else { return 0 }
        return CGFloat(min(max(elapsed / duration, 0), 1))
    }

    private var surfaceShape: UnevenRoundedRectangle {
        // Ekrana bağlı çentikte üst kenar ekranla birleşir; alt kenar yumuşar.
        let radius: CGFloat = isExpanded ? 28 : 12
        let topRadius: CGFloat = reservesNotchSpace ? 0 : radius
        return UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: radius,
            bottomTrailingRadius: radius,
            topTrailingRadius: topRadius,
            style: .continuous
        )
    }

    var body: some View {
        let baseSize = isExpanded ? PersistentMediaPlayerLayout.expandedSize : PersistentMediaPlayerLayout.compactSize
        let scale = CGFloat(sizePercentage) / 100
        let unscaledWidth = baseSize.width + CGFloat(widthAdjustment) / scale

        Group {
            if isExpanded {
                expandedPlayer
            } else {
                compactPlayer
            }
        }
        .padding(.horizontal, isExpanded ? 14 : 9)
        .padding(.vertical, isExpanded ? 12 : 0)
        .frame(
            width: unscaledWidth,
            height: baseSize.height
        )
        .background {
            surfaceShape.fill(Color.black.opacity(mediaPlayerOpacity))
        }
        .clipShape(surfaceShape)
        .contentShape(surfaceShape)
        .contextMenu {
            Button(L10n.tr("Dashboard'u aç"), action: onOpenDashboard)
            Button(isExpanded ? L10n.tr("Küçült") : L10n.tr("Büyüt"), action: onToggleExpanded)
        }
        .preferredColorScheme(.dark)
        .scaleEffect(scale)
        .frame(width: unscaledWidth * scale, height: baseSize.height * scale)
    }

    private var compactPlayer: some View {
        HStack(spacing: 0) {
            Button(action: onToggleExpanded) {
                HStack(spacing: 7) {
                    artwork(size: 22, cornerRadius: 6)

                    VStack(alignment: .leading, spacing: 0) {
                        Text(title)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.48))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Medya oynatıcısını büyüt"))

            if reservesNotchSpace {
                Color.clear
                    .frame(width: PersistentMediaPlayerLayout.notchGapWidth)
                    .allowsHitTesting(false)
            }

            HStack(spacing: 7) {
                compactMediaButton(L10n.tr("gobackward.10"), label: L10n.tr("10 saniye geri"), enabled: canSeek) {
                    onSeekBy(-10)
                }
                compactMediaButton(L10n.tr("goforward.10"), label: L10n.tr("10 saniye ileri"), enabled: canSeek) {
                    onSeekBy(10)
                }
                compactMediaButton(
                    playPauseSymbol,
                    label: snapshot?.state == .playing ? L10n.tr("Duraklat") : L10n.tr("Oynat"),
                    enabled: hasMedia,
                    action: onTogglePlayback
                )
                compactMediaButton(
                    L10n.tr("chevron.down"),
                    label: L10n.tr("Medya oynatıcısını büyüt"),
                    hitWidth: PersistentMediaPlayerLayout.compactExpandHitWidth,
                    action: onToggleExpanded
                )
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var expandedPlayer: some View {
        Group {
            if isMusicApplication {
                musicExpandedPlayer
            } else {
                browserExpandedPlayer
            }
        }
    }

    private var browserExpandedPlayer: some View {
        VStack(spacing: 9) {
            if reservesNotchSpace {
                Color.clear
                    .frame(height: 22)
                    .allowsHitTesting(false)
            }

            HStack(spacing: 10) {
                artwork(size: 48, cornerRadius: 11)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.96))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.52))
                        .lineLimit(1)
                    if let appName = snapshot?.appName, hasMedia {
                        Text(appName.uppercased())
                            .font(.system(size: 7.5, weight: .bold))
                            .tracking(0.7)
                            .foregroundStyle(.white.opacity(0.30))
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                expandedCollapseButton(foregroundOpacity: 0.58)
            }

            HStack(spacing: 18) {
                mediaButton(L10n.tr("gobackward.10"), label: L10n.tr("10 saniye geri"), enabled: canSeek) {
                    onSeekBy(-10)
                }
                mediaButton(L10n.tr("backward.fill"), label: L10n.tr("Önceki"), action: onPrevious)
                mediaButton(playPauseSymbol, label: snapshot?.state == .playing ? L10n.tr("Duraklat") : L10n.tr("Oynat"), primary: true, action: onTogglePlayback)
                mediaButton(L10n.tr("forward.fill"), label: L10n.tr("Sonraki"), action: onNext)
                mediaButton(L10n.tr("goforward.10"), label: L10n.tr("10 saniye ileri"), enabled: canSeek) {
                    onSeekBy(10)
                }
            }
        }
    }

    private var musicExpandedPlayer: some View {
        VStack(spacing: 6) {
            if reservesNotchSpace {
                Color.clear
                    .frame(height: 20)
                    .allowsHitTesting(false)
            }

            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 9) {
                        artwork(size: 42, cornerRadius: 10)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(title)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.50))
                                .lineLimit(1)
                            if let appName = snapshot?.appName {
                                Text(appName.uppercased())
                                    .font(.system(size: 7, weight: .bold))
                                    .tracking(0.8)
                                    .foregroundStyle(accentColor.opacity(0.72))
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    HStack(spacing: 17) {
                        mediaButton(L10n.tr("backward.fill"), label: L10n.tr("Önceki"), action: onPrevious)
                        mediaButton(playPauseSymbol, label: snapshot?.state == .playing ? L10n.tr("Duraklat") : L10n.tr("Oynat"), primary: true, action: onTogglePlayback)
                        mediaButton(L10n.tr("forward.fill"), label: L10n.tr("Sonraki"), action: onNext)
                    }
                    .frame(maxWidth: .infinity)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                compactQueueColumn
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var compactQueueColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if snapshot?.queueItems.isEmpty == false {
                    Text(verbatim: L10n.tr("Sıradaki"))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                Spacer(minLength: 4)
                Button(action: onToggleExpanded) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 8, weight: .bold))
                        .frame(
                            width: PersistentMediaPlayerLayout.expandedCollapseHitSize.width,
                            height: PersistentMediaPlayerLayout.expandedCollapseHitSize.height
                        )
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.62))
                .accessibilityLabel(L10n.tr("Medya oynatıcısını küçült"))
            }

            if let items = snapshot?.queueItems, !items.isEmpty {
                ForEach(Array(items.prefix(3).enumerated()), id: \.element.id) { index, item in
                    HStack(spacing: 5) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.title)
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(index == 0 ? accentColor : Color.white.opacity(0.82))
                                .lineLimit(1)
                            if let artist = item.artist, !artist.isEmpty {
                                Text(artist)
                                    .font(.system(size: 7.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.34))
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        if let duration = item.duration {
                            Text(timeText(duration))
                                .font(.system(size: 7.5, weight: .medium, design: .rounded))
                                .foregroundStyle(index == 0 ? accentColor : Color.white.opacity(0.48))
                        }
                    }
                }
            } else {
                queueNavigationControls
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private var timeline: some View {
        VStack(spacing: 4) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.13))
                    Capsule()
                        .fill(accentColor)
                        .frame(width: max(0, geometry.size.width * timelineProgress))
                    Circle()
                        .fill(accentColor)
                        .frame(width: 10, height: 10)
                        .offset(x: min(max(geometry.size.width * timelineProgress - 5, 0), max(0, geometry.size.width - 10)))
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            guard canSeek, let duration = snapshot?.duration else { return }
                            let fraction = min(max(value.location.x / max(geometry.size.width, 1), 0), 1)
                            onSeekTo(duration * fraction)
                        }
                )
            }
            .frame(height: 10)

            HStack {
                Text(timeText(snapshot?.elapsedTime))
                Spacer(minLength: 8)
                Text(timeText(snapshot?.duration))
            }
            .font(.system(size: 9.5, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.72))
        }
    }

    private var queueColumn: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(verbatim: L10n.tr("Sıradaki"))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
                Spacer(minLength: 8)
                expandedCollapseButton(foregroundOpacity: 0.72)
            }

            if let snapshot, !snapshot.queueItems.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(snapshot.queueItems.prefix(3).enumerated()), id: \.element.id) { index, item in
                        queueRow(item, highlighted: index == 0)
                    }
                }
            } else {
                queueNavigationControls
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private var queueNavigationControls: some View {
        HStack(spacing: 30) {
            queueNavigationButton(L10n.tr("backward.fill"), label: L10n.tr("Önceki parça"), action: onPrevious)
            queueNavigationButton(L10n.tr("forward.fill"), label: L10n.tr("Sonraki parça"), action: onNext)
        }
    }

    private func queueNavigationButton(
        _ symbol: String,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(hasMedia ? Color.white.opacity(0.92) : Color.white.opacity(0.24))
                .frame(width: 42, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasMedia)
        .accessibilityLabel(label)
    }

    private func queueRow(_ item: NowPlayingQueueItem, highlighted: Bool) -> some View {
        HStack(spacing: 9) {
            queueArtwork(item, size: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(highlighted ? accentColor : Color.white.opacity(0.90))
                    .lineLimit(1)
                if let artist = item.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.42))
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let duration = item.duration {
                Text(timeText(duration))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundStyle(highlighted ? accentColor : Color.white.opacity(0.72))
            }
        }
    }

    @ViewBuilder
    private func queueArtwork(_ item: NowPlayingQueueItem, size: CGFloat) -> some View {
        if let data = item.artworkData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.075))
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .frame(width: size, height: size)
        }
    }

    private func musicControlButton(
        _ symbol: String,
        label: String,
        primary: Bool = false,
        emphasized: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 18 : 12, weight: .bold))
                .foregroundStyle(emphasized ? accentColor : Color.white.opacity(0.94))
                .frame(width: primary ? 34 : 27, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!hasMedia)
        .accessibilityLabel(label)
    }

    private func timeText(_ interval: TimeInterval?) -> String {
        guard let interval, interval.isFinite, interval >= 0 else { return "--:--" }
        let totalSeconds = Int(interval.rounded(.down))
        return String(format: "%d:%02d", totalSeconds / 60, totalSeconds % 60)
    }

    @ViewBuilder
    private func artwork(size: CGFloat, cornerRadius: CGFloat) -> some View {
        if let data = snapshot?.artworkData, let image = NSImage(data: data) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.black, lineWidth: PersistentMediaPlayerLayout.artworkFrameWidth)
                }
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.075))
                .overlay {
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.38, weight: .semibold))
                        .foregroundStyle(.white.opacity(hasMedia ? 0.68 : 0.28))
                }
                .frame(width: size, height: size)
        }
    }

    private func mediaButton(
        _ symbol: String,
        label: String,
        primary: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 13 : 11, weight: .bold))
                .foregroundStyle(hasMedia && enabled ? Color.white.opacity(0.92) : Color.white.opacity(0.24))
                .frame(width: primary ? 34 : 28, height: primary ? 28 : 24)
        }
        .buttonStyle(.plain)
        .disabled(!hasMedia || !enabled)
        .accessibilityLabel(label)
    }

    private func compactMediaButton(
        _ symbol: String,
        label: String,
        enabled: Bool = true,
        hitWidth: CGFloat = PersistentMediaPlayerLayout.compactControlWidth,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack {
                // SwiftUI'nin macOS'ta yalnızca SF Symbol'ün opak piksellerini
                // hedef kabul etmesini önlemek için tüm çerçeve gerçek, ancak
                // görünmez bir yüzey taşır.
                Rectangle()
                    .fill(Color.white.opacity(0.001))

                Image(systemName: symbol)
                    .font(.system(size: symbol == "chevron.down" ? 8 : 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(enabled ? 0.86 : 0.25))
            }
            .frame(width: hitWidth, height: PersistentMediaPlayerLayout.compactControlHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func expandedCollapseButton(foregroundOpacity: Double) -> some View {
        Button(action: onToggleExpanded) {
            ZStack {
                Rectangle()
                    .fill(Color.white.opacity(0.001))

                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(foregroundOpacity))
            }
            .frame(
                width: PersistentMediaPlayerLayout.expandedCollapseHitSize.width,
                height: PersistentMediaPlayerLayout.expandedCollapseHitSize.height
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel(L10n.tr("Medya oynatıcısını küçült"))
    }
}
