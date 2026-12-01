import Foundation
import MacMaxxingCore

/// Sözler için ortak önbellek ve ağ isteği birleştirici. Ada ile geniş yüzen oynatıcı aynı
/// parçayı isterse ağa tek istek gider; sonuç (başarılıysa) ikisine de hemen gelir.
@MainActor
final class LyricsCache {
    /// Uygulamadaki gerçek yüzeylerin paylaştığı örnek.
    static let shared = LyricsCache()

    private var contents: [String: LyricsContent] = [:]
    private var inFlight: [String: Task<LyricsContent?, Never>] = [:]

    func cached(for query: LyricsQuery) -> LyricsContent? {
        contents[query.cacheKey]
    }

    /// Önbellekteki içeriği verir; yoksa (ve aynı parça için istek sürmüyorsa) `fetch` çağırır.
    /// nil: ağ hatası; önbelleğe alınmaz.
    func load(
        _ query: LyricsQuery,
        fetch: @escaping @Sendable (LyricsQuery) async -> LyricsContent?
    ) async -> LyricsContent? {
        let key = query.cacheKey
        if let cached = contents[key] { return cached }
        if let running = inFlight[key] { return await running.value }
        let task = Task<LyricsContent?, Never> { await fetch(query) }
        inFlight[key] = task
        let content = await task.value
        inFlight[key] = nil
        if let content { contents[key] = content }
        return content
    }
}

/// Tek bir yüzeyin söz durumu: yalnızca kullanıcı sözleri açınca ağa gider; parça değişince yeniler.
/// Önbellek ve devam eden istekler `LyricsCache` üzerinden diğer yüzeylerle paylaşılır.
@MainActor
final class LyricsLoader: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var state = LyricsState.idle

    private let cache: LyricsCache
    private let fetch: @Sendable (LyricsQuery) async -> LyricsContent?
    private var task: Task<Void, Never>?
    private var key: String?

    init(
        cache: LyricsCache = .shared,
        fetch: @escaping @Sendable (LyricsQuery) async -> LyricsContent? = { await LyricsService.fetch($0) }
    ) {
        self.cache = cache
        self.fetch = fetch
    }

    func setEnabled(_ enabled: Bool, snapshot: NowPlayingSnapshot?) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            load(for: snapshot)
        } else {
            task?.cancel()
            task = nil
            key = nil
            state = .idle
        }
    }

    /// Çalan parça değiştiyse (ve sözler açıksa) yeniden yükler.
    func trackChanged(_ snapshot: NowPlayingSnapshot?) {
        if isEnabled { load(for: snapshot) }
    }

    private func load(for snapshot: NowPlayingSnapshot?) {
        guard let query = LyricsQuery(
            title: snapshot?.title, artist: snapshot?.artist,
            album: snapshot?.albumTitle, duration: snapshot?.duration
        ) else {
            task?.cancel()
            key = nil
            state = snapshot == nil ? .idle : .content(.notFound)
            return
        }
        let newKey = query.cacheKey
        guard newKey != key else { return }
        task?.cancel()
        key = newKey
        if let cached = cache.cached(for: query) {
            state = .content(cached)
            return
        }
        state = .loading
        let cache = cache
        let fetch = fetch
        task = Task { @MainActor [weak self] in
            let content = await cache.load(query, fetch: fetch)
            guard let self, !Task.isCancelled, self.key == newKey else { return }
            // Ağ hatası önbelleğe alınmaz; parça değişince veya sözler yeniden açılınca tekrar denenir.
            self.state = .content(content ?? .notFound)
        }
    }
}
