import AppKit
import MacMaxxingCore
import SwiftUI

/// Yüzen oynatıcı ve kilit ekranı oynatıcısının ortak cam görünümü.
/// `onCycleSize` verilmezse boyut düğmesi çizilmez (kilit ekranı).
struct NowPlayingGlassPlayerView: View {
    @ObservedObject var model: NowPlayingSurfaceModel
    let size: FloatingPlayerSize
    var actions = NowPlayingSurfaceActions()
    /// `false`: yalnızca gösterim (kilit ekranında girdi iletilmiyorsa).
    var isInteractive = true
    var onSelectSize: ((FloatingPlayerSize) -> Void)?

    static let cornerRadius: CGFloat = 26

    private var snapshot: NowPlayingSnapshot? { model.snapshot }
    private var isPlaying: Bool { snapshot?.state == .playing }

    var body: some View {
        ZStack(alignment: .topLeading) {
            NowPlayingGlassBackground(cornerRadius: Self.cornerRadius)
            Color.black.opacity(0.22)
            content
        }
        .frame(width: size.contentSize.width, height: size.contentSize.height)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(IslandTheme.Surface.outline, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .background(AppWindowDragArea())
        .contextMenu {
            if let onSelectSize {
                ForEach(FloatingPlayerSize.allCases, id: \.self) { option in
                    Button(option.title) { onSelectSize(option) }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var content: some View {
        switch size {
        case .mini: miniContent
        case .player: playerContent
        case .wide: wideContent
        }
    }

    // MARK: Mini

    private var miniContent: some View {
        HStack(spacing: 8) {
            artworkView(side: 48, radius: 11)
            Spacer(minLength: 0)
            playPauseButton(side: 32)
            sizeButton
        }
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
    }

    // MARK: Oynatıcı

    private var playerContent: some View {
        VStack(spacing: 6) {
            headerRow
            scrubber
            transportRow
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    // MARK: Geniş

    private var wideContent: some View {
        VStack(spacing: 6) {
            headerRow
            scrubber
            transportRow
            Rectangle().fill(IslandTheme.Surface.divider).frame(height: 1).padding(.top, 2)
            if model.lyrics.isEnabled {
                lyricsSection
            } else {
                queueSection
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var headerRow: some View {
        HStack(spacing: 12) {
            artworkView(side: 56, radius: IslandTheme.Radius.artwork)
            VStack(alignment: .leading, spacing: 2) {
                Text(snapshot?.title ?? "")
                    .islandFont(IslandTheme.Typography.title())
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .islandFont(IslandTheme.Typography.secondary())
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            sizeButton
        }
    }

    private var subtitle: String {
        [snapshot?.artist, snapshot?.appName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
    }

    private var scrubber: some View {
        NowPlayingScrubber(
            elapsed: snapshot?.elapsedTime,
            duration: snapshot?.duration,
            isInteractive: isInteractive,
            onSeek: actions.seekTo
        )
        .frame(height: 16)
    }

    private var transportRow: some View {
        HStack(spacing: 22) {
            transportButton("backward.fill", label: L10n.tr("Önceki"), action: actions.previous)
            playPauseButton(side: 34)
            transportButton("forward.fill", label: L10n.tr("Sonraki"), action: actions.next)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 34)
        .overlay(alignment: .leading) { lyricsToggleButton }
        .overlay(alignment: .trailing) { favoriteButton }
    }

    /// Yalnızca Apple Music çalarken ve beğeni okunabiliyorsa görünür.
    static func showsFavorite(snapshot: NowPlayingSnapshot?, isInteractive: Bool) -> Bool {
        isInteractive && SystemMediaControlService.supportsFavorites(appName: snapshot?.appName)
            && snapshot?.isFavorite != nil
    }

    @ViewBuilder
    private var favoriteButton: some View {
        if Self.showsFavorite(snapshot: snapshot, isInteractive: isInteractive) {
            let liked = snapshot?.isFavorite == true
            Button {
                model.applyOptimisticFavoriteToggle()
                actions.toggleFavorite()
            } label: {
                Image(systemName: liked ? "heart.fill" : "heart")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(liked ? AnyShapeStyle(Color(red: 1, green: 0.32, blue: 0.42)) : AnyShapeStyle(IslandTheme.Text.secondary))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Beğen"))
            .accessibilityValue(liked ? L10n.tr("Açık") : L10n.tr("Kapalı"))
            .help(L10n.tr("Beğen"))
        }
    }

    /// Geniş boyutta sıra yerine sözleri gösterir.
    @ViewBuilder
    private var lyricsToggleButton: some View {
        if size == .wide {
            let on = model.lyrics.isEnabled
            Button { model.setLyricsEnabled(!on) } label: {
                Image(systemName: on ? "quote.bubble.fill" : "quote.bubble")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(on ? AnyShapeStyle(IslandTheme.Text.primary) : AnyShapeStyle(IslandTheme.Text.secondary))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!isInteractive)
            .accessibilityLabel(L10n.tr("Sözler"))
            .accessibilityAddTraits(on ? .isSelected : [])
            .help(L10n.tr("Sözler"))
        }
    }

    // MARK: Sözler (geniş)

    private var lyricsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.tr("Sözler"))
                .islandFont(IslandTheme.Typography.caption)
                .foregroundStyle(IslandTheme.Text.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            lyricsBody
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder
    private var lyricsBody: some View {
        switch model.lyrics.state {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.tr("Sözler yükleniyor"))
                    .islandFont(IslandTheme.Typography.body)
                    .foregroundStyle(IslandTheme.Text.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .center)
        case .content(.notFound):
            Text(L10n.tr("Söz bulunamadı"))
                .islandFont(IslandTheme.Typography.body)
                .foregroundStyle(IslandTheme.Text.secondary)
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .center)
        case .content(.plain(let lines)):
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(verbatim: line.isEmpty ? " " : line)
                            .islandFont(IslandTheme.Typography.body)
                            .foregroundStyle(IslandTheme.Text.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .content(.synced(let lines)):
            TimelineView(.periodic(from: .now, by: 0.4)) { timeline in
                let elapsed = model.elapsed(at: timeline.date) ?? 0
                SyncedLyricsList(
                    lines: lines,
                    currentIndex: LyricsParser.currentIndex(in: lines, at: elapsed),
                    reduceMotion: false,
                    linesBefore: 1, linesAfter: 1, compact: true
                )
            }
        }
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.tr("Sıradakiler"))
                .islandFont(IslandTheme.Typography.caption)
                .foregroundStyle(IslandTheme.Text.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            let items = Array((snapshot?.queueItems ?? []).prefix(3))
            if items.isEmpty {
                Text(L10n.tr("Sırada parça yok"))
                    .islandFont(IslandTheme.Typography.body)
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .center)
            } else {
                ForEach(items) { item in
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(IslandTheme.Surface.fill)
                            .frame(width: 28, height: 28)
                            .overlay {
                                if let image = item.artworkData.flatMap(NSImage.init(data:)) {
                                    Image(nsImage: image).resizable().scaledToFill()
                                        .frame(width: 28, height: 28)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                            }
                        VStack(alignment: .leading, spacing: 0) {
                            Text(item.title)
                                .islandFont(IslandTheme.Typography.bodyStrong)
                                .foregroundStyle(IslandTheme.Text.primary)
                                .lineLimit(1)
                            if let artist = item.artist, !artist.isEmpty {
                                Text(artist)
                                    .islandFont(IslandTheme.Typography.caption)
                                    .foregroundStyle(IslandTheme.Text.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 32)
                }
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: Parçalar

    private func artworkView(side: CGFloat, radius: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(IslandTheme.Surface.fill)
            if let image = model.artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: side * 0.36, weight: .semibold))
                    .foregroundStyle(IslandTheme.Text.tertiary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(IslandTheme.Surface.hairline, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 5, y: 2)
    }

    private func playPauseButton(side: CGFloat) -> some View {
        Button(action: actions.togglePlayback) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: side * 0.42, weight: .bold))
                .foregroundStyle(IslandTheme.Text.primary)
                .frame(width: side, height: side)
                .background(Circle().fill(IslandTheme.Surface.fillStrong))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .accessibilityLabel(isPlaying ? L10n.tr("Duraklat") : L10n.tr("Oynat"))
    }

    private func transportButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(IslandTheme.Text.primary)
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var sizeButton: some View {
        if let onSelectSize {
            Button { onSelectSize(size.next) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(IslandTheme.Text.tertiary)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("Boyutu değiştir"))
            .accessibilityLabel(L10n.tr("Boyutu değiştir"))
        }
    }
}

/// İlerleme çubuğu; sürüklenince bırakıldığında konuma atlar.
struct NowPlayingScrubber: View {
    let elapsed: TimeInterval?
    let duration: TimeInterval?
    let isInteractive: Bool
    let onSeek: (TimeInterval) -> Void

    @State private var dragFraction: Double?

    private var fraction: Double {
        if let dragFraction { return dragFraction }
        guard let elapsed, let duration, duration > 0, elapsed.isFinite else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    private var canSeek: Bool { isInteractive && (duration ?? 0) > 0 }

    var body: some View {
        HStack(spacing: 8) {
            Text(Self.format(dragFraction.map { $0 * (duration ?? 0) } ?? elapsed))
                .frame(width: 34, alignment: .leading)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(IslandTheme.Surface.track).frame(height: 4)
                    Capsule().fill(IslandTheme.Text.primary)
                        .frame(width: max(4, proxy.size.width * fraction), height: 4)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard canSeek else { return }
                            dragFraction = min(max(value.location.x / max(proxy.size.width, 1), 0), 1)
                        }
                        .onEnded { value in
                            guard canSeek, let duration else { dragFraction = nil; return }
                            let target = min(max(value.location.x / max(proxy.size.width, 1), 0), 1) * duration
                            dragFraction = nil
                            onSeek(target)
                        }
                )
            }
            Text(Self.format(duration))
                .frame(width: 34, alignment: .trailing)
        }
        .islandFont(IslandTheme.Typography.time)
        .foregroundStyle(IslandTheme.Text.tertiary)
    }

    static func format(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "--:--" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
