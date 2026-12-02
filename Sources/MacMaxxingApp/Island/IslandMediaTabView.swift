import AppKit
import MacMaxxingCore
import SwiftUI

/// Medya sekmesi: üstte sayfa anahtarı; "Oynatıcı" sayfasında büyük oynatıcı ve sıradaki parçalar,
/// "Uygulama sesleri" sayfasında uygulama başına ses listesi.
struct IslandMediaTabView: View {
    @ObservedObject var model: IslandModel

    private var queue: [NowPlayingQueueItem] { (model.nowPlaying ?? model.lastPlayed)?.queueItems ?? [] }
    private var showsLyrics: Bool { model.lyricsEnabled && (model.nowPlaying ?? model.lastPlayed) != nil }
    private var hasSideColumn: Bool { showsLyrics || !queue.isEmpty }

    var body: some View {
        VStack(spacing: IslandLayoutMetrics.mediaSwitchGap) {
            IslandMediaPageSwitch(model: model)
                .islandStagger(0, trigger: model.openCount)
            Group {
                switch model.mediaPage {
                case .player: playerPage
                case .mixer: IslandMixerPageView(mixer: model.mixer)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(IslandTheme.Spacing.outer)
    }

    private var playerPage: some View {
        HStack(alignment: .center, spacing: 0) {
            // Oynatıcı satırı yanlarda boşluk bırakmadan doldurur; kuyruk veya söz sütunu varsa
            // kalan genişliği alır.
            IslandMediaPlayerView(model: model, style: .media)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            if hasSideColumn {
                IslandColumnDivider()

                Group {
                    if showsLyrics {
                        IslandLyricsView(model: model)
                    } else {
                        queueList
                    }
                }
                .frame(width: IslandLayoutMetrics.queueWidth)
                .frame(maxHeight: .infinity, alignment: .center)
                .islandStagger(3, trigger: model.openCount)
            }
        }
    }

    /// En fazla 12 parça; sığmayanlar kayar. Apple Music'te satıra tıklamak o parçayı şimdi çalar.
    private var queueList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: L10n.tr("Sıradakiler"))
                .islandFont(IslandTheme.Typography.headline)
                .foregroundStyle(IslandTheme.Text.primary)
                .frame(height: 16)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: IslandLayoutMetrics.queueRowGap) {
                    ForEach(queue) { item in
                        IslandQueueRow(item: item, isPlayable: model.canPlayQueueItems) {
                            model.playQueueItem(item)
                        }
                        .frame(height: IslandLayoutMetrics.queueRowHeight)
                    }
                }
            }
        }
        .frame(height: IslandLayoutMetrics.mediaArtwork, alignment: .top)
    }
}

/// Sıradaki parça satırı: kapak küçük resmi (varsa), ad, sanatçı ve süre.
struct IslandQueueRow: View {
    let item: NowPlayingQueueItem
    let isPlayable: Bool
    let action: () -> Void
    @State private var hovering = false

    static func durationText(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds > 0 else { return nil }
        return IslandMediaPlayerView.format(seconds)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                artwork
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: item.title)
                        .islandFont(IslandTheme.Typography.bodyStrong)
                        .foregroundStyle(IslandTheme.Text.primary)
                        .lineLimit(1)
                    if let artist = item.artist {
                        Text(verbatim: artist)
                            .islandFont(IslandTheme.Typography.caption)
                            .foregroundStyle(IslandTheme.Text.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if let duration = Self.durationText(item.duration) {
                    Text(verbatim: duration)
                        .islandFont(IslandTheme.Typography.time)
                        .foregroundStyle(IslandTheme.Text.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 4)
            .frame(maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.small, style: .continuous)
                    .fill(isPlayable && hovering ? AnyShapeStyle(IslandTheme.Surface.fill) : AnyShapeStyle(Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isPlayable)
        .onHover { hovering = $0 }
        .help(isPlayable ? L10n.tr("Şimdi çal") : "")
        .accessibilityElement(children: .combine)
        .accessibilityHint(isPlayable ? L10n.tr("Şimdi çal") : "")
    }

    @ViewBuilder
    private var artwork: some View {
        Group {
            if let data = item.artworkData, let image = NSImage(data: data) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(IslandTheme.Surface.fill)
                    Image(systemName: isPlayable && hovering ? "play.fill" : "music.note")
                        .islandFont(IslandTheme.Typography.smallStrong)
                        .foregroundStyle(IslandTheme.Text.tertiary)
                }
            }
        }
        .frame(width: 28, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: IslandTheme.Radius.small, style: .continuous))
    }
}
