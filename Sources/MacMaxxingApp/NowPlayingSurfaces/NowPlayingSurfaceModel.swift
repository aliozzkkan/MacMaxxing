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
    /// Yüzeyin bulunduğu ekran için seçilmiş cam türü (`nil` = standart oynatıcı camı).
    @Published var displayGlassMaterial: LiquidGlassMaterial?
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
struct NowPlayingGlassBackground: View {
    let cornerRadius: CGFloat
    /// Ekran başına cam türü; `nil` standart cam.
    var displayMaterial: LiquidGlassMaterial?

    var body: some View {
        switch NowPlayingGlassVariant.resolve(displayMaterial: displayMaterial) {
        case .standard:
            GlassBackdropView(role: .rounded(cornerRadius: cornerRadius))
        case .clear:
            GlassBackdropView(role: .thin)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        case .solid:
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(GlassBackdrop.solidColor(isLight: false))
        }
    }
}

/// Oynatıcı yüzeylerinde ekran başına cam türünün karşılığı.
enum NowPlayingGlassVariant: Equatable {
    case standard, clear, solid

    static func resolve(displayMaterial: LiquidGlassMaterial?) -> NowPlayingGlassVariant {
        switch displayMaterial {
        case nil, .deep?: return .standard
        case .clear?: return .clear
        case .solid?: return .solid
        }
    }

    /// Ekranın cam türü (Ayarlar > Ekranlar); ekran bilinmiyorsa `nil`.
    @MainActor
    static func displayMaterial(on screen: NSScreen?, preferences: IslandScreenPreferences = .shared) -> LiquidGlassMaterial? {
        screen.flatMap { preferences.settings(for: IslandScreenResolver.displayID(of: $0)).glassMaterial }
    }
}
