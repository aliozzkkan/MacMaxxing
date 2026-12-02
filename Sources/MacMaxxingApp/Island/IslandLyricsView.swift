import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Medya sekmesinde sıradakiler yerine gösterilen sözler: zamanlı satırlar vurgulanır ve ortalanır.
struct IslandLyricsView: View {
    @ObservedObject var model: IslandModel
    @Environment(\.widgetMediaArtworkTintEnabled) private var tintEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var height: CGFloat { IslandLayoutMetrics.mediaArtwork }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: L10n.tr("Sözler"))
                .islandFont(IslandTheme.Typography.headline)
                .foregroundStyle(IslandTheme.Text.primary)
                .frame(height: 16)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(height: height)
    }

    @ViewBuilder
    private var content: some View {
        switch model.lyricsState {
        case .idle, .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(verbatim: L10n.tr("Sözler yükleniyor"))
                    .islandFont(IslandTheme.Typography.body)
                    .foregroundStyle(IslandTheme.Text.secondary)
            }
        case .content(.notFound):
            Text(verbatim: L10n.tr("Söz bulunamadı"))
                .islandFont(IslandTheme.Typography.body)
                .foregroundStyle(IslandTheme.Text.secondary)
        case .content(.plain(let lines)):
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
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
            syncedList(lines)
        }
    }

    private func syncedList(_ lines: [LyricLine]) -> some View {
        TimelineView(.periodic(from: .now, by: 0.4)) { timeline in
            let elapsed = model.elapsed(at: timeline.date, of: model.nowPlaying ?? model.lastPlayed) ?? 0
            SyncedLyricsList(lines: lines, currentIndex: LyricsParser.currentIndex(in: lines, at: elapsed), reduceMotion: reduceMotion)
        }
    }
}

/// Geçerli satırın çevresindeki küçük bir pencere; geçerli satır ortada ve vurgulu kalır.
struct SyncedLyricsList: View {
    let lines: [LyricLine]
    let currentIndex: Int?
    var reduceMotion = false
    static let before = 2
    static let after = 2

    /// Gösterilecek satır aralığı; ilk satırdan önce baştan başlar.
    static func window(count: Int, current: Int?, before: Int = SyncedLyricsList.before, after: Int = SyncedLyricsList.after) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let center = current ?? -1
        let lower = max(0, center - before)
        return lower..<min(count, max(lower, center) + after + 1)
    }

    /// Geçerli satırın önünde/arkasında gösterilecek satır sayısı (dar yüzeyler için küçültülebilir).
    var linesBefore = SyncedLyricsList.before
    var linesAfter = SyncedLyricsList.after
    var compact = false

    var body: some View {
        let range = Self.window(count: lines.count, current: currentIndex, before: linesBefore, after: linesAfter)
        VStack(alignment: .leading, spacing: compact ? 4 : 7) {
            ForEach(lines[range]) { line in
                let current = line.id == currentIndex
                Text(verbatim: line.text.isEmpty ? "♪" : line.text)
                    .font(.system(size: compact ? (current ? 13 : 11.5) : (current ? 14 : 12.5), weight: current ? .semibold : .regular))
                    .foregroundStyle(current ? AnyShapeStyle(IslandTheme.Text.primary) : AnyShapeStyle(IslandTheme.Text.secondary.opacity(0.7)))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(.opacity)
            }
        }
        .frame(maxHeight: .infinity, alignment: currentIndex == nil ? .top : .center)
        .clipped()
        .mask(
            LinearGradient(
                stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.14),
                        .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                startPoint: .top, endPoint: .bottom
            )
        )
        .animation(IslandMotion.trackChange, value: currentIndex)
    }
}
