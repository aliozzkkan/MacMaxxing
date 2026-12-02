import AppKit
import Foundation
import MacMaxxingCore

enum SystemNowPlayingReader {
    /// Tüm tüketiciler için ortak giriş: `SharedNowPlayingProvider` akışı/önbelleği kullanır.
    static func read() -> NowPlayingSnapshot? {
        SharedNowPlayingProvider.shared.read()
    }

    /// Önbelleksiz, doğrudan okuma (yoklama yedeği).
    static func readDirect() -> NowPlayingSnapshot? {
        // macOS 15.4 ve sonrasında doğrudan MediaRemote çağrıları eksik metadata
        // döndürebiliyor. Entitled sistem süreci üzerinden çalışan adaptörü önce dene.
        let systemMedia = MediaRemoteAdapterClient.read() ?? MediaRemoteNowPlayingReader.read()
        return resolve(
            systemMedia: systemMedia,
            readMusic: readMusic,
            readSpotify: readSpotify,
            readBrowser: { appName, state in
                readBrowserMedia(preferredAppName: appName, preferredState: state)
            }
        )
    }

    /// Sistem oturumunun uygulaması tarayıcı/Müzik/Spotify ise zenginleştirme (sıra, beğeni, kaynak URL)
    /// için ilgili AppleScript okumasını yapar; diğer uygulamalar için `nil`.
    static func enrichment(for systemMedia: NowPlayingSnapshot) -> NowPlayingSnapshot? {
        if isBrowserApp(systemMedia.appName) {
            return readBrowserMedia(preferredAppName: systemMedia.appName, preferredState: systemMedia.state)
        }
        if isMusicApp(systemMedia.appName) { return readMusic() }
        if isSpotifyApp(systemMedia.appName) { return readSpotify() }
        return nil
    }

    /// Sistem oturumu yokken yalnızca AppleScript ile bulunabilen oynatıcıları arar.
    static func readAppleScriptFallback() -> NowPlayingSnapshot? {
        resolve(
            systemMedia: nil,
            readMusic: readMusic,
            readSpotify: readSpotify,
            readBrowser: { appName, state in readBrowserMedia(preferredAppName: appName, preferredState: state) }
        )
    }

    static func resolve(
        systemMedia: NowPlayingSnapshot?,
        readMusic: () -> NowPlayingSnapshot?,
        readSpotify: () -> NowPlayingSnapshot?,
        readBrowser: (_ preferredAppName: String?, _ preferredState: NowPlayingState?) -> NowPlayingSnapshot?
    ) -> NowPlayingSnapshot? {
        if let systemMedia, systemMedia.state == .playing || systemMedia.state == .paused {
            if isBrowserApp(systemMedia.appName),
               let browserMedia = readBrowser(systemMedia.appName, systemMedia.state)
            {
                return merged(systemMedia: systemMedia, enrichment: browserMedia)
            }
            if isMusicApp(systemMedia.appName), let music = readMusic() {
                return merged(systemMedia: systemMedia, enrichment: music)
            }
            if isSpotifyApp(systemMedia.appName), let spotify = readSpotify() {
                return merged(systemMedia: systemMedia, enrichment: spotify)
            }
            return systemMedia
        }

        let candidates = [readMusic(), readSpotify(), readBrowser(nil, nil)].compactMap { $0 }
        return candidates.first { $0.state == .playing }
            ?? candidates.first { $0.state == .paused }
            ?? systemMedia
            ?? candidates.first
    }

    static func merged(
        systemMedia: NowPlayingSnapshot,
        enrichment: NowPlayingSnapshot
    ) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: systemMedia.state,
            title: systemMedia.title ?? enrichment.title,
            artist: systemMedia.artist ?? enrichment.artist,
            appName: systemMedia.appName ?? enrichment.appName,
            albumTitle: systemMedia.albumTitle ?? enrichment.albumTitle,
            artworkData: preferredArtworkData(systemMedia.artworkData, enrichment.artworkData),
            elapsedTime: systemMedia.elapsedTime ?? enrichment.elapsedTime,
            duration: systemMedia.duration ?? enrichment.duration,
            sourceURL: enrichment.sourceURL ?? systemMedia.sourceURL,
            queueItems: enrichment.queueItems.isEmpty ? systemMedia.queueItems : enrichment.queueItems,
            isFavorite: enrichment.isFavorite ?? systemMedia.isFavorite
        )
    }

    private static func preferredArtworkData(_ first: Data?, _ second: Data?) -> Data? {
        guard let first else { return second }
        guard let second else { return first }

        let firstPixels = artworkPixelCount(first)
        let secondPixels = artworkPixelCount(second)
        if firstPixels != secondPixels {
            return firstPixels > secondPixels ? first : second
        }
        return first.count >= second.count ? first : second
    }

    private static func artworkPixelCount(_ data: Data) -> Int {
        NSImage(data: data)?.representations.reduce(0) {
            max($0, max(0, $1.pixelsWide) * max(0, $1.pixelsHigh))
        } ?? 0
    }

    private static func isBrowserApp(_ appName: String?) -> Bool {
        guard let appName else {
            return false
        }
        return ["Safari", "Google Chrome", "Microsoft Edge"].contains {
            $0.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }
    }

    private static func isMusicApp(_ appName: String?) -> Bool {
        guard let appName else { return false }
        return ["Music", "Apple Music", "Müzik"].contains {
            $0.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }
    }

    private static func isSpotifyApp(_ appName: String?) -> Bool {
        appName?.localizedCaseInsensitiveCompare("Spotify") == .orderedSame
    }

    /// Apple Music'ten okunan sıradaki parça sayısı.
    static let musicQueueLength = NowPlayingSnapshot.maxQueueItems

    /// Çalan parça, beğeni durumu ve sıradaki parçalar tek AppleScript çağrısında okunur.
    /// Çıktı: `durum||ad||sanatçı||albüm||konum||süre||beğeni||QUEUE||kayıtlar`; beğeni `true`, `false`
    /// ya da (desteklenmiyorsa) boş. Kayıt: `id␟ad␟sanatçı␟süre` (kayıtlar `␞` ile ayrılır).
    static func musicReadScript(queueLength: Int = musicQueueLength) -> String {
        """
        if application "Music" is running then
          tell application "Music"
            if player state is playing or player state is paused then
              set activeTrack to current track
              set favoriteText to ""
              try
                set favoriteText to (favorited of activeTrack) as text
              on error
                try
                  set favoriteText to (loved of activeTrack) as text
                end try
              end try
              set resultText to (player state as text) & "||" & name of activeTrack & "||" & artist of activeTrack & "||" & album of activeTrack & "||" & (player position as text) & "||" & (duration of activeTrack as text) & "||" & favoriteText
              try
                set activePlaylist to current playlist
                set playlistIDs to database ID of every track of activePlaylist
                set activeDatabaseID to database ID of activeTrack
                set activeIndex to 0
                repeat with trackIndex from 1 to count of playlistIDs
                  if item trackIndex of playlistIDs is activeDatabaseID then
                    set activeIndex to trackIndex
                    exit repeat
                  end if
                end repeat
                if activeIndex > 0 then
                  set queueText to ""
                  set lastIndex to count of playlistIDs
                  repeat with queueIndex from activeIndex + 1 to activeIndex + \(queueLength)
                    if queueIndex > lastIndex then exit repeat
                    set queueTrack to track queueIndex of activePlaylist
                    set queueText to queueText & (database ID of queueTrack as text) & (ASCII character 31) & name of queueTrack & (ASCII character 31) & artist of queueTrack & (ASCII character 31) & (duration of queueTrack as text) & (ASCII character 30)
                  end repeat
                  set resultText to resultText & "||QUEUE||" & queueText
                end if
              end try
              return resultText
            end if
          end tell
        end if
        return ""
        """
    }

    /// Uygulama çalışmıyorsa osascript başlatmamak için süreç içi kontrol (iş parçacığı güvenli).
    static func isApplicationRunning(bundleIdentifier: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty
    }

    static func bundleIdentifier(forBrowser appName: String) -> String? {
        switch appName {
        case "Safari": return "com.apple.Safari"
        case "Google Chrome": return "com.google.Chrome"
        case "Microsoft Edge": return "com.microsoft.edgemac"
        default: return nil
        }
    }

    private static func readMusic() -> NowPlayingSnapshot? {
        guard isApplicationRunning(bundleIdentifier: "com.apple.Music") else { return nil }
        return parseApplicationMedia(runAppleScript(musicReadScript()), appName: "Music")
    }

    private static func readSpotify() -> NowPlayingSnapshot? {
        guard isApplicationRunning(bundleIdentifier: "com.spotify.client") else { return nil }
        let script = """
        if application "Spotify" is running then
          tell application "Spotify"
            if player state is playing or player state is paused then
              set activeTrack to current track
              return (player state as text) & "||" & name of activeTrack & "||" & artist of activeTrack & "||" & album of activeTrack & "||" & (player position as text) & "||" & ((duration of activeTrack) / 1000 as text)
            end if
          end tell
        end if
        return ""
        """

        return parseApplicationMedia(runAppleScript(script), appName: "Spotify")
    }

    private static func readBrowserMedia(
        preferredAppName: String? = nil,
        preferredState: NowPlayingState? = nil
    ) -> NowPlayingSnapshot? {
        for appName in orderedBrowserApps(preferredAppName: preferredAppName) {
            if let snapshot = readBrowser(appName: appName, preferredState: preferredState) {
                return snapshot
            }
        }

        return nil
    }

    private static func orderedBrowserApps(preferredAppName: String?) -> [String] {
        let apps = ["Safari", "Google Chrome", "Microsoft Edge"]
        guard let preferredAppName,
              let preferred = apps.first(where: {
                  $0.localizedCaseInsensitiveCompare(preferredAppName) == .orderedSame
              })
        else {
            return apps
        }

        // MediaRemote kaynak uygulamayı bildirdiğinde başka bir tarayıcıdaki
        // ilgisiz sekmeyle yanlışlıkla eşleşmemek için yalnız o uygulamayı tara.
        return [preferred]
    }

    private static func readBrowser(
        appName: String,
        preferredState: NowPlayingState? = nil
    ) -> NowPlayingSnapshot? {
        if let bundleID = bundleIdentifier(forBrowser: appName),
           !isApplicationRunning(bundleIdentifier: bundleID) {
            return nil
        }
        return resolveBrowser(
            appName: appName,
            preferredState: preferredState,
            readActiveMedia: { readActiveBrowserMedia(appName: appName) },
            readTabs: {
                guard let output = runAppleScript(browserTabsScript(appName: appName)), !output.isEmpty else {
                    return []
                }
                return parseBrowserTabs(output)
            },
            readArtwork: { readArtworkData(from: $0) }
        )
    }

    static func resolveBrowser(
        appName: String,
        preferredState: NowPlayingState? = nil,
        readActiveMedia: () -> NowPlayingSnapshot?,
        readTabs: () -> [BrowserMediaParser.Tab],
        readArtwork: (URL) -> Data?
    ) -> NowPlayingSnapshot? {
        if let activeMedia = readActiveMedia() {
            return activeMedia
        }

        guard let match = BrowserMediaParser.bestTabSnapshot(
            appName: appName,
            tabs: readTabs(),
            preferredState: preferredState
        ) else {
            return nil
        }

        let snapshot = match.snapshot
        let artworkData = firstArtwork(
            in: BrowserMediaParser.youtubeArtworkURLs(for: match.url),
            readArtwork: readArtwork
        )
        return NowPlayingSnapshot(
            state: snapshot.state,
            title: snapshot.title,
            artist: snapshot.artist,
            appName: snapshot.appName,
            albumTitle: snapshot.albumTitle,
            artworkData: artworkData,
            elapsedTime: snapshot.elapsedTime,
            duration: snapshot.duration,
            sourceURL: URL(string: match.url)
        )
    }

    private static func browserTabsScript(appName: String) -> String {
        let titleProperty = appName == "Safari" ? "name" : "title"
        return """
        if application "\(appName)" is running then
          tell application "\(appName)"
            set tabResults to ""
            repeat with browserWindow in windows
              repeat with browserTab in tabs of browserWindow
                try
                  set tabTitle to \(titleProperty) of browserTab
                  set tabURL to URL of browserTab
                  set tabResults to tabResults & tabTitle & "\u{1F}" & tabURL & "\u{1E}"
                end try
              end repeat
            end repeat
            return tabResults
          end tell
        end if
        return ""
        """
    }

    private static func parseBrowserTabs(_ output: String) -> [BrowserMediaParser.Tab] {
        output.split(separator: "\u{1E}", omittingEmptySubsequences: true).compactMap { record in
            let fields = record.split(separator: "\u{1F}", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else {
                return nil
            }
            return BrowserMediaParser.Tab(title: String(fields[0]), url: String(fields[1]))
        }
    }

    private static func readActiveBrowserMedia(appName: String) -> NowPlayingSnapshot? {
        guard let output = runBrowserJavaScript(BrowserMediaControl.activeMediaJavaScript, appName: appName),
              output != "no-media"
        else {
            return nil
        }

        let fields = output.components(separatedBy: "||")
        guard fields.count == 8 else {
            return nil
        }

        let decoded = fields.map { $0.removingPercentEncoding ?? $0 }
        let pageURL = decoded[2]
        let artworkURLs = browserArtworkURLs(explicitURL: decoded[5], pageURL: pageURL)

        return BrowserMediaParser.activeMediaSnapshot(
            appName: appName,
            stateText: decoded[0],
            title: decoded[1],
            url: pageURL,
            artist: decoded[3],
            albumTitle: decoded[4],
            artworkData: firstArtwork(in: artworkURLs, readArtwork: { readArtworkData(from: $0) }),
            elapsedTime: TimeInterval(decoded[6]),
            duration: TimeInterval(decoded[7])
        )
    }

    private static func browserArtworkURLs(explicitURL: String, pageURL: String) -> [URL] {
        var urls = BrowserMediaParser.youtubeArtworkURLs(for: pageURL)
        if let explicit = URL(string: explicitURL), explicit.scheme == "https", !urls.contains(explicit) {
            urls.append(explicit)
        }
        return urls
    }

    private static func firstArtwork(
        in urls: [URL],
        readArtwork: (URL) -> Data?
    ) -> Data? {
        for url in urls {
            if let artwork = readArtwork(url) {
                return artwork
            }
        }
        return nil
    }

    static func readArtworkData(from url: URL,
                                configuration: URLSessionConfiguration = .default) -> Data? {
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 1)
        request.setValue("image/*", forHTTPHeaderField: "Accept")

        return try? BoundedHTTPReader.readSynchronously(request, maximumBytes: 5_000_000,
            timeout: 1.2, mimePrefix: "image/", configuration: configuration).data
    }

    private static func runBrowserJavaScript(_ javaScript: String, appName: String) -> String? {
        let escapedJavaScript = javaScript
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")

        let script: String
        if appName == "Safari" {
            script = """
            if application "Safari" is running then
              tell application "Safari"
                set pausedResult to ""
                repeat with browserWindow in windows
                  repeat with browserTab in tabs of browserWindow
                    try
                      set mediaResult to do JavaScript "\(escapedJavaScript)" in browserTab
                      if mediaResult starts with "playing||" then return mediaResult
                      if mediaResult starts with "paused||" and pausedResult is "" then set pausedResult to mediaResult
                    end try
                  end repeat
                end repeat
                return pausedResult
              end tell
            end if
            return ""
            """
        } else {
            script = """
            if application "\(appName)" is running then
              tell application "\(appName)"
                set pausedResult to ""
                repeat with browserWindow in windows
                  repeat with browserTab in tabs of browserWindow
                    try
                      set mediaResult to execute browserTab javascript "\(escapedJavaScript)"
                      if mediaResult starts with "playing||" then return mediaResult
                      if mediaResult starts with "paused||" and pausedResult is "" then set pausedResult to mediaResult
                    end try
                  end repeat
                end repeat
                return pausedResult
              end tell
            end if
            return ""
            """
        }

        return runAppleScript(script)
    }

    /// `true` / `false`; boş ya da tanınmayan değer (akış, kayıtsız parça) için `nil`.
    static func parseFavorite(_ text: String) -> Bool? {
        switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true": return true
        case "false": return false
        default: return nil
        }
    }

    static func parseApplicationMedia(_ output: String?, appName: String) -> NowPlayingSnapshot? {
        guard let output, !output.isEmpty else {
            return nil
        }

        let sections = output.components(separatedBy: "||QUEUE||")
        let fields = sections[0].components(separatedBy: "||")
        guard fields.count >= 3 else {
            return nil
        }

        let state: NowPlayingState = fields[0] == "playing" ? .playing : .paused
        let queueItems: [NowPlayingQueueItem]
        if sections.count > 1 {
            queueItems = sections[1]
                .split(separator: "\u{1E}", omittingEmptySubsequences: true)
                .compactMap { record in
                    let values = record.split(
                        separator: "\u{1F}",
                        maxSplits: 3,
                        omittingEmptySubsequences: false
                    ).map(String.init)
                    guard values.count == 4, !values[1].isEmpty else { return nil }
                    return NowPlayingQueueItem(
                        id: values[0].isEmpty ? "\(appName)-\(values[1])-\(values[2])" : values[0],
                        title: values[1],
                        artist: values[2].isEmpty ? nil : values[2],
                        duration: TimeInterval(values[3])
                    )
                }
        } else {
            queueItems = []
        }

        return NowPlayingSnapshot(
            state: state,
            title: fields[1],
            artist: fields[2],
            appName: appName,
            albumTitle: fields.count > 3 && !fields[3].isEmpty ? fields[3] : nil,
            elapsedTime: fields.count > 4 ? TimeInterval(fields[4]) : nil,
            duration: fields.count > 5 ? TimeInterval(fields[5]) : nil,
            queueItems: queueItems,
            isFavorite: fields.count > 6 ? parseFavorite(fields[6]) : nil
        )
    }

    private static func runAppleScript(_ script: String) -> String? {
        ProcessCommandRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", script],
            timeoutSeconds: 2
        )?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
