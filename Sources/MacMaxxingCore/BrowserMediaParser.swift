import Foundation

public enum BrowserMediaParser {
    public struct Tab: Equatable, Sendable {
        public let title: String
        public let url: String

        public init(title: String, url: String) {
            self.title = title
            self.url = url
        }
    }

    public static func bestTabSnapshot(
        appName: String,
        tabs: [Tab],
        preferredState: NowPlayingState? = nil
    ) -> (snapshot: NowPlayingSnapshot, url: String)? {
        for tab in tabs {
            if let parsedSnapshot = snapshot(appName: appName, title: tab.title, url: tab.url) {
                return (parsedSnapshot.withState(preferredState), tab.url)
            }
        }

        for tab in tabs {
            if let parsedSnapshot = likelyMediaTabSnapshot(appName: appName, title: tab.title, url: tab.url) {
                return (parsedSnapshot.withState(preferredState), tab.url)
            }
        }

        return nil
    }

    public static func youtubeArtworkURLs(for pageURL: String) -> [URL] {
        guard let components = URLComponents(string: pageURL) else {
            return []
        }

        let host = components.host?.lowercased() ?? ""
        let videoID: String?
        if host == "youtu.be" || host.hasSuffix(".youtu.be") {
            videoID = components.path.split(separator: "/").first.map(String.init)
        } else if host == "youtube.com" || host.hasSuffix(".youtube.com") {
            videoID = components.queryItems?.first { $0.name == "v" }?.value
        } else {
            videoID = nil
        }

        guard let videoID,
              !videoID.isEmpty,
              videoID.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        else {
            return []
        }

        return ["maxresdefault", "sddefault", "hqdefault"].compactMap {
            URL(string: "https://i.ytimg.com/vi/\(videoID)/\($0).jpg")
        }
    }

    public static func youtubeArtworkURL(for pageURL: String) -> URL? {
        youtubeArtworkURLs(for: pageURL).first
    }

    public static func snapshot(appName: String, title: String, url: String) -> NowPlayingSnapshot? {
        guard isSupportedMediaURL(url) else {
            return nil
        }

        let cleanedTitle = cleanTitle(title)
        guard !cleanedTitle.isEmpty else {
            return nil
        }

        return NowPlayingSnapshot(
            state: .unknown,
            title: cleanedTitle,
            artist: sourceName(for: url),
            appName: appName,
            sourceURL: URL(string: url)
        )
    }

    public static func activeMediaSnapshot(
        appName: String,
        stateText: String,
        title: String,
        url: String,
        artist: String? = nil,
        albumTitle: String? = nil,
        artworkData: Data? = nil,
        elapsedTime: TimeInterval? = nil,
        duration: TimeInterval? = nil
    ) -> NowPlayingSnapshot? {
        let cleanedTitle = cleanTitle(title)
        let source = sourceName(forGenericURL: url)
        let cleanedArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedTitle.isEmpty || cleanedArtist?.isEmpty == false || source != nil else {
            return nil
        }

        let state: NowPlayingState
        switch stateText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "playing":
            state = .playing
        case "paused":
            state = .paused
        default:
            state = .unknown
        }

        return NowPlayingSnapshot(
            state: state,
            title: cleanedTitle.isEmpty ? source : cleanedTitle,
            artist: cleanedArtist?.isEmpty == false ? cleanedArtist : source,
            appName: appName,
            albumTitle: cleanedOptionalString(albumTitle),
            artworkData: artworkData,
            elapsedTime: validElapsedTime(elapsedTime),
            duration: validDuration(duration),
            sourceURL: URL(string: url)
        )
    }

    public static func likelyMediaTabSnapshot(appName: String, title: String, url: String) -> NowPlayingSnapshot? {
        let cleanedTitle = cleanTitle(title)
        let source = sourceName(forGenericURL: url)
        guard !cleanedTitle.isEmpty,
              isLikelyMediaPage(title: cleanedTitle, url: url)
        else {
            return nil
        }

        return NowPlayingSnapshot(
            state: .unknown,
            title: cleanedTitle,
            artist: source,
            appName: appName,
            sourceURL: URL(string: url)
        )
    }

    private static func isSupportedMediaURL(_ url: String) -> Bool {
        let lowercaseURL = url.lowercased()
        return lowercaseURL.contains("youtube.com")
            || lowercaseURL.contains("youtu.be")
            || lowercaseURL.contains("music.youtube.com")
    }

    private static func cleanTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - YouTube Music", " - YouTube"] where trimmed.hasSuffix(suffix) {
            return String(trimmed.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return trimmed
    }

    private static func cleanedOptionalString(_ value: String?) -> String? {
        let cleaned = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned?.isEmpty == false ? cleaned : nil
    }

    private static func validElapsedTime(_ value: TimeInterval?) -> TimeInterval? {
        guard let value, value.isFinite, value >= 0 else {
            return nil
        }
        return value
    }

    private static func validDuration(_ value: TimeInterval?) -> TimeInterval? {
        guard let value, value.isFinite, value > 0 else {
            return nil
        }
        return value
    }

    private static func sourceName(for url: String) -> String {
        url.lowercased().contains("music.youtube.com") ? "YouTube Music" : "YouTube"
    }

    private static func sourceName(forGenericURL url: String) -> String? {
        guard let host = URL(string: url)?.host(percentEncoded: false) else {
            return nil
        }

        let cleanedHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if cleanedHost == "localhost" || cleanedHost == "127.0.0.1" || cleanedHost == "::1" {
            return L10n.tr("Yerel medya")
        }
        return cleanedHost
    }

    private static func isLikelyMediaPage(title: String, url: String) -> Bool {
        let haystack = "\(title) \(url)"
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "tr_TR"))
            .lowercased()
        let keywords = [
            "video", "watch", "player", "stream", "live",
            "izle", "bolum", "film", "dizi", "parca", "episode"
        ]

        return keywords.contains { haystack.contains($0) }
    }
}

private extension NowPlayingSnapshot {
    func withState(_ preferredState: NowPlayingState?) -> NowPlayingSnapshot {
        guard let preferredState, preferredState != .unknown, preferredState != .unavailable else {
            return self
        }

        return NowPlayingSnapshot(
            state: preferredState,
            title: title,
            artist: artist,
            appName: appName,
            albumTitle: albumTitle,
            artworkData: artworkData,
            elapsedTime: elapsedTime,
            duration: duration,
            sourceURL: sourceURL
        )
    }
}
