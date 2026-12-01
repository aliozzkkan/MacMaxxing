import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

/// Yüzen ve kilit ekranı oynatıcılarının ortak düğme eylemleri.
struct NowPlayingSurfaceActions {
    var togglePlayback: () -> Void = {}
    var previous: () -> Void = {}
    var next: () -> Void = {}
    var seekTo: (TimeInterval) -> Void = { _ in }
    /// Apple Music beğenisini tersine çevirir. Varsayılan: doğrudan Music'e AppleScript gönderir.
    var toggleFavorite: () -> Void = {
        Task.detached(priority: .userInitiated) {
            SystemMediaControlService.send(.toggleFavorite, preferredAppName: "Music")
        }
    }
}

/// Oynatıcı görünümünün durumu. Kapak görseli yalnızca veri değişince çözülür.
@MainActor
final class NowPlayingSurfaceModel: ObservableObject {
    @Published private(set) var snapshot: NowPlayingSnapshot?
    @Published private(set) var artwork: NSImage?
    @Published var size: FloatingPlayerSize
    /// Geniş boyuttaki söz görünümü; önbellek ve istekler adayla paylaşılır.
    let lyrics: LyricsLoader
    /// `snapshot` en son ne zaman alındı (çalma konumunu ilerletmek için).
    private(set) var snapshotReceivedAt = Date()

    private var artworkData: Data?
    private var lyricsObserver: AnyCancellable?

    init(size: FloatingPlayerSize = .player, snapshot: NowPlayingSnapshot? = nil, lyrics: LyricsLoader? = nil) {
        self.size = size
        self.lyrics = lyrics ?? LyricsLoader()
        update(snapshot)
        lyricsObserver = self.lyrics.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// Okuma anındaki konum artı geçen süre (yalnızca çalarken).
    func elapsed(at date: Date) -> TimeInterval? {
        guard let snapshot, let base = snapshot.elapsedTime else { return nil }
        var value = base
        if snapshot.state == .playing { value += max(0, date.timeIntervalSince(snapshotReceivedAt)) }
        if let duration = snapshot.duration, duration > 0 { value = min(value, duration) }
        return max(0, value)
    }

    func setLyricsEnabled(_ enabled: Bool) {
        lyrics.setEnabled(enabled, snapshot: snapshot)
    }

    /// Beğeni düğmesine basınca sonucu beklemeden kalbi çevirir; sonraki okuma gerçeği getirir.
    func applyOptimisticFavoriteToggle() {
        guard let current = snapshot, let favorite = current.isFavorite else { return }
        snapshot = NowPlayingSnapshot(
            state: current.state, title: current.title, artist: current.artist, appName: current.appName,
            albumTitle: current.albumTitle, artworkData: current.artworkData, elapsedTime: current.elapsedTime,
            duration: current.duration, sourceURL: current.sourceURL, queueItems: current.queueItems,
            isFavorite: !favorite
        )
    }

    func update(_ newSnapshot: NowPlayingSnapshot?) {
        if snapshot != newSnapshot {
            snapshot = newSnapshot
            snapshotReceivedAt = Date()
            lyrics.trackChanged(newSnapshot)
        }
        let data = newSnapshot?.artworkData
        if data != artworkData {
            artworkData = data
            artwork = data.flatMap(NSImage.init(data:))
        }
    }
}

/// Pencerenin arkasını bulanıklaştıran gerçek cam. Üst katmanlarda opaklık/bulanıklık/grup olmamalı.
struct NowPlayingGlassBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.maskImage = Self.maskImage(cornerRadius: cornerRadius)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.state = .active
        nsView.maskImage = Self.maskImage(cornerRadius: cornerRadius)
    }

    static func maskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}
