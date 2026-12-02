import AppKit

/// Çalan uygulamanın (Müzik, Spotify, tarayıcı…) simgesi; adından çözülür ve önbelleğe alınır.
@MainActor
enum MediaSourceIcon {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 32
        return cache
    }()
    private static var misses: Set<String> = []

    static func bundleIdentifier(forAppName name: String) -> String? {
        MediaSourceCatalog.bundleIdentifier(forAppName: name)
    }

    /// Uygulama simgesi bulunamazsa kullanılacak SF Symbol (bilinmeyen kaynak için nil).
    static func fallbackSymbol(forAppName name: String?) -> String? {
        guard let name, let id = MediaSourceCatalog.bundleIdentifier(forAppName: name) else { return nil }
        return MediaSourceCatalog.symbol(forBundleIdentifier: id)
    }

    static func icon(forAppName name: String?) -> NSImage? {
        guard let name, !name.isEmpty else { return nil }
        if let cached = cache.object(forKey: name as NSString) { return cached }
        guard !misses.contains(name) else { return nil }
        let workspace = NSWorkspace.shared
        var url: URL?
        if let id = bundleIdentifier(forAppName: name) { url = workspace.urlForApplication(withBundleIdentifier: id) }
        if url == nil {
            url = workspace.runningApplications.first {
                $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame
            }?.bundleURL
        }
        guard let url else { misses.insert(name); return nil }
        let image = workspace.icon(forFile: url.path)
        cache.setObject(image, forKey: name as NSString)
        return image
    }
}

/// Medya kaynaklarının paket kimliği, görünen adı ve yedek SF Symbol eşlemesi (saf veri).
enum MediaSourceCatalog {
    struct Entry {
        let bundleIdentifier: String
        let displayName: String
        let symbol: String
        /// Karşılaştırma için sadeleştirilmiş (küçük harf, aksansız) ek adlar.
        let aliases: [String]
    }

    static let genericSymbol = "music.note"

    static let entries: [Entry] = [
        Entry(bundleIdentifier: "com.apple.Music", displayName: "Music", symbol: "music.note", aliases: ["music", "apple music", "muzik"]),
        Entry(bundleIdentifier: "com.spotify.client", displayName: "Spotify", symbol: "waveform", aliases: ["spotify"]),
        Entry(bundleIdentifier: "com.apple.Safari", displayName: "Safari", symbol: "safari", aliases: ["safari"]),
        Entry(bundleIdentifier: "com.google.Chrome", displayName: "Google Chrome", symbol: "globe", aliases: ["google chrome", "chrome"]),
        Entry(bundleIdentifier: "com.microsoft.edgemac", displayName: "Microsoft Edge", symbol: "globe", aliases: ["microsoft edge"]),
        Entry(bundleIdentifier: "org.mozilla.firefox", displayName: "Firefox", symbol: "globe", aliases: ["firefox"]),
        Entry(bundleIdentifier: "company.thebrowser.Browser", displayName: "Arc", symbol: "globe", aliases: ["arc"]),
        Entry(bundleIdentifier: "com.tidal.desktop", displayName: "TIDAL", symbol: "waveform", aliases: ["tidal"]),
        Entry(bundleIdentifier: "com.amazon.music", displayName: "Amazon Music", symbol: "waveform", aliases: ["amazon music"]),
        Entry(bundleIdentifier: "com.apple.podcasts", displayName: "Podcasts", symbol: "mic.fill", aliases: ["podcasts", "apple podcasts", "podcast"]),
        Entry(bundleIdentifier: "com.apple.TV", displayName: "Apple TV", symbol: "tv", aliases: ["apple tv", "tv"]),
        Entry(bundleIdentifier: "com.github.th-ch.youtube-music", displayName: "YouTube Music", symbol: "play.rectangle.fill", aliases: ["youtube music"]),
        Entry(bundleIdentifier: "com.deezer.deezer-desktop", displayName: "Deezer", symbol: "waveform", aliases: ["deezer"]),
        Entry(bundleIdentifier: "org.videolan.vlc", displayName: "VLC", symbol: "play.tv", aliases: ["vlc", "vlc media player"]),
        Entry(bundleIdentifier: "com.colliderli.iina", displayName: "IINA", symbol: "play.tv", aliases: ["iina"]),
        Entry(bundleIdentifier: "com.apple.QuickTimePlayerX", displayName: "QuickTime Player", symbol: "play.rectangle", aliases: ["quicktime player", "quicktime"]),
        Entry(bundleIdentifier: "com.apple.airplay", displayName: "AirPlay", symbol: "airplayaudio", aliases: ["airplay"])
    ]

    private static func normalize(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
    }

    static func entry(forBundleIdentifier id: String) -> Entry? {
        entries.first { $0.bundleIdentifier.caseInsensitiveCompare(id) == .orderedSame }
    }

    static func bundleIdentifier(forAppName name: String) -> String? {
        let normalized = normalize(name)
        return entries.first { $0.aliases.contains(normalized) }?.bundleIdentifier
    }

    static func displayName(forBundleIdentifier id: String) -> String? { entry(forBundleIdentifier: id)?.displayName }

    /// Bilinmeyen kimlik için genel müzik simgesi.
    static func symbol(forBundleIdentifier id: String) -> String {
        entry(forBundleIdentifier: id)?.symbol ?? genericSymbol
    }
}
