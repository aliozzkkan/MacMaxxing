import Foundation

/// Sözleri bulmak için gönderilen tek bilgi: sanatçı, parça, albüm ve süre.
struct LyricsQuery: Hashable, Sendable {
    let artist: String
    let title: String
    let album: String?
    let duration: Int?

    init?(title: String?, artist: String?, album: String?, duration: TimeInterval?) {
        guard let title = title?.trimmingCharacters(in: .whitespaces), !title.isEmpty,
              let artist = artist?.trimmingCharacters(in: .whitespaces), !artist.isEmpty else { return nil }
        self.title = title
        self.artist = artist
        let album = album?.trimmingCharacters(in: .whitespaces)
        self.album = album?.isEmpty == false ? album : nil
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? Int($0.rounded()) : nil }
    }

    var cacheKey: String { "\(artist)|\(title)|\(album ?? "")|\(duration ?? 0)".lowercased() }
}

enum LyricsContent: Equatable, Sendable {
    case synced([LyricLine])
    case plain([String])
    case notFound
}

/// LRCLIB (https://lrclib.net) istemcisi. Anahtar gerekmez; yalnızca kullanıcı sözleri açınca çağrılır.
enum LyricsService {
    static let host = "lrclib.net"

    static func url(for query: LyricsQuery) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = "/api/get"
        var items = [
            URLQueryItem(name: "artist_name", value: query.artist),
            URLQueryItem(name: "track_name", value: query.title)
        ]
        if let album = query.album { items.append(URLQueryItem(name: "album_name", value: album)) }
        if let duration = query.duration { items.append(URLQueryItem(name: "duration", value: String(duration))) }
        components.queryItems = items
        return components.url
    }

    /// Yanıt gövdesinden içerik; zamanlı söz yoksa düz söze, o da yoksa `notFound`.
    static func content(fromResponse data: Data) -> LyricsContent {
        struct Payload: Decodable {
            let syncedLyrics: String?
            let plainLyrics: String?
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return .notFound }
        if let synced = payload.syncedLyrics {
            let lines = LyricsParser.parseSynced(synced)
            if lines.contains(where: { !$0.text.isEmpty }) { return .synced(lines) }
        }
        if let plain = payload.plainLyrics {
            let lines = LyricsParser.parsePlain(plain)
            if !lines.isEmpty { return .plain(lines) }
        }
        return .notFound
    }

    static var userAgent: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return "MacMaxxing/\(version) (https://github.com/aliozzkkan/MacMaxxing)"
    }

    /// nil: ağ/sunucu hatası (önbelleğe alınmaz, sonra yeniden denenebilir).
    static func fetch(_ query: LyricsQuery) async -> LyricsContent? {
        guard let url = url(for: query) else { return nil }
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let result = try await BoundedHTTPReader.read(
                request, maximumBytes: 256 * 1_024, timeout: 8,
                requireSuccess: false, redirectPolicy: .httpsHosts([host])
            )
            switch result.response.statusCode {
            case 200: return content(fromResponse: result.data)
            case 404: return .notFound
            default: return nil
            }
        } catch {
            return nil
        }
    }
}

/// Medya sekmesindeki söz görünümünün durumu.
enum LyricsState: Equatable, Sendable {
    case idle
    case loading
    case content(LyricsContent)
}
