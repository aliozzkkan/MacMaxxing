import Foundation
import MacMaxxingCore

enum SystemMediaControlService {
    enum Command: Sendable, Equatable {
        case play
        case pause
        case playPause
        case next
        case previous
        case skipBackward15
        case skipForward15
        case toggleShuffle
        case toggleRepeat
        /// Apple Music: çalan parçanın beğeni durumunu tersine çevirir.
        case toggleFavorite
    }

    @discardableResult
    static func send(
        _ command: Command,
        preferredAppName: String?,
        browserControlsEnabled: Bool = true
    ) -> Bool {
        if command == .toggleFavorite {
            // Yalnızca Apple Music; başka kaynakta beğeni yok.
            guard supportsFavorites(appName: preferredAppName) else { return false }
            return send(command, to: "Music")
        }

        if command == .toggleShuffle || command == .toggleRepeat {
            guard let preferredAppName,
                  ["Music", "Apple Music", "Müzik", "Spotify"].contains(where: {
                      $0.localizedCaseInsensitiveCompare(preferredAppName) == .orderedSame
                  })
            else {
                return false
            }
            return send(command, to: preferredAppName == "Apple Music" || preferredAppName == "Müzik" ? "Music" : preferredAppName)
        }

        if let bundleIdentifier = preferredScriptableTimelineBundleIdentifier(
            command: command,
            preferredAppName: preferredAppName
        ) {
            // Music ve Spotify kendi AppleScript zaman çizgilerini güvenilir biçimde
            // destekliyor. MediaRemote bu uygulamalarda bazen başarı dönüp konumu
            // değiştirmediği için önce uygulamanın kendi oynatıcısını kullan.
            return sendTimelineSeek(command, applicationBundleIdentifier: bundleIdentifier)
        }

        if let preferredBrowser = preferredBrowserForTimelineControl(
            command: command,
            preferredAppName: preferredAppName,
            browserControlsEnabled: browserControlsEnabled
        ) {
            // Chromium tabanlı tarayıcılar MediaRemote sarma komutlarını başarılı
            // kabul edip videoyu hiç oynatmayabiliyor. Tarayıcı oturumunda yalnızca
            // sonucu doğrulanabilen sayfa içi kontrolü kullan.
            return sendBrowser(command, to: preferredBrowser)
        }

        if let seekOffset = seekOffset(for: command),
           MediaRemoteAdapterClient.seek(by: seekOffset) {
            return true
        }

        if MediaRemoteAdapterClient.send(commandID: mediaRemoteCommandID(for: command)) {
            return true
        }

        if sendThroughMediaRemote(command) {
            return true
        }

        let apps = orderedApps(
            preferredAppName: preferredAppName,
            browserControlsEnabled: browserControlsEnabled
        )
        for app in apps where send(command, to: app) {
            return true
        }
        return false
    }

    static func seekOffset(for command: Command) -> TimeInterval? {
        switch command {
        case .skipBackward15:
            return -15
        case .skipForward15:
            return 15
        case .play, .pause, .playPause, .next, .previous, .toggleShuffle, .toggleRepeat, .toggleFavorite:
            return nil
        }
    }

    @discardableResult
    static func seek(
        to position: TimeInterval,
        preferredAppName: String?,
        browserControlsEnabled: Bool = true
    ) -> Bool {
        guard position.isFinite, position >= 0 else {
            return false
        }

        if let bundleIdentifier = scriptableTimelineBundleIdentifier(
            preferredAppName: preferredAppName
        ), sendTimelineSeek(to: position, applicationBundleIdentifier: bundleIdentifier) {
            return true
        }

        if browserControlsEnabled,
           let browserName = preferredBrowser(preferredAppName),
           sendBrowserSeek(to: position, appName: browserName) {
            return true
        }

        return MediaRemoteAdapterClient.seek(to: position)
    }

    static func scriptableTimelineBundleIdentifier(preferredAppName: String?) -> String? {
        guard let preferredAppName else { return nil }
        let normalizedName = preferredAppName.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: .current
        ).lowercased()
        if ["music", "apple music", "muzik"].contains(normalizedName) {
            return "com.apple.Music"
        }
        if normalizedName == "spotify" {
            return "com.spotify.client"
        }
        return nil
    }

    static func preferredScriptableTimelineBundleIdentifier(
        command: Command,
        preferredAppName: String?
    ) -> String? {
        guard seekOffset(for: command) != nil else {
            return nil
        }
        return scriptableTimelineBundleIdentifier(preferredAppName: preferredAppName)
    }

    static func preferredBrowserForTimelineControl(
        command: Command,
        preferredAppName: String?,
        browserControlsEnabled: Bool
    ) -> String? {
        guard browserControlsEnabled,
              command == .skipBackward15 || command == .skipForward15,
              let preferredAppName
        else {
            return nil
        }

        return ["Safari", "Google Chrome", "Microsoft Edge"].first {
            $0.compare(preferredAppName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    private static func orderedApps(preferredAppName: String?, browserControlsEnabled: Bool) -> [String] {
        let browserApps = ["Safari", "Google Chrome", "Microsoft Edge"]
        let supported = ["Music", "Spotify"] + (browserControlsEnabled ? browserApps : [])
        guard let preferredAppName, supported.contains(preferredAppName) else {
            return supported
        }

        return [preferredAppName] + supported.filter { $0 != preferredAppName }
    }

    private static func send(_ command: Command, to appName: String) -> Bool {
        if ["Safari", "Google Chrome", "Microsoft Edge"].contains(appName) {
            return sendBrowser(command, to: appName)
        }

        if command == .skipBackward15 || command == .skipForward15 {
            let bundleIdentifier = appName == "Spotify" ? "com.spotify.client" : "com.apple.Music"
            return sendTimelineSeek(command, applicationBundleIdentifier: bundleIdentifier)
        }

        if command == .toggleFavorite {
            return runAppleScript(favoriteToggleScript) == "ok"
        }

        if command == .toggleShuffle || command == .toggleRepeat {
            let commandText: String
            if appName == "Spotify" {
                commandText = command == .toggleShuffle
                    ? "set shuffling to not shuffling"
                    : "set repeating to not repeating"
            } else {
                commandText = command == .toggleShuffle
                    ? "set shuffle enabled to not shuffle enabled"
                    : "if song repeat is off then\n              set song repeat to all\n            else\n              set song repeat to off\n            end if"
            }
            let script = """
            if application "\(appName)" is running then
              tell application "\(appName)"
                \(commandText)
              end tell
              return "ok"
            end if
            return ""
            """
            return runAppleScript(script) == "ok"
        }

        let verb: String
        switch command {
        case .play:
            verb = "play"
        case .pause:
            verb = "pause"
        case .playPause:
            verb = "playpause"
        case .next:
            verb = "next track"
        case .previous:
            verb = "previous track"
        case .skipBackward15, .skipForward15, .toggleShuffle, .toggleRepeat, .toggleFavorite:
            return false
        }

        let script = """
        if application "\(appName)" is running then
          tell application "\(appName)"
            \(verb)
          end tell
          return "ok"
        end if
        return ""
        """

        return runAppleScript(script) == "ok"
    }

    private static func sendTimelineSeek(
        _ command: Command,
        applicationBundleIdentifier: String
    ) -> Bool {
        guard seekOffset(for: command) != nil else {
            return false
        }

        let adjustment = command == .skipBackward15
            ? "if currentPosition > 15 then\n              set player position to currentPosition - 15\n            else\n              set player position to 0\n            end if"
            : "set player position to currentPosition + 15"
        let script = """
        if application id "\(applicationBundleIdentifier)" is running then
          tell application id "\(applicationBundleIdentifier)"
            set currentPosition to player position
            \(adjustment)
          end tell
          return "ok"
        end if
        return ""
        """
        return runAppleScript(script) == "ok"
    }

    private static func sendTimelineSeek(
        to position: TimeInterval,
        applicationBundleIdentifier: String
    ) -> Bool {
        let script = """
        if application id "\(applicationBundleIdentifier)" is running then
          tell application id "\(applicationBundleIdentifier)"
            set player position to \(position)
          end tell
          return "ok"
        end if
        return ""
        """
        return runAppleScript(script) == "ok"
    }

    private static func preferredBrowser(_ preferredAppName: String?) -> String? {
        guard let preferredAppName else { return nil }
        return ["Safari", "Google Chrome", "Microsoft Edge"].first {
            $0.compare(preferredAppName, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        }
    }

    private static func sendBrowserSeek(to position: TimeInterval, appName: String) -> Bool {
        let javaScript = BrowserMediaControl.seekJavaScript(to: position)
        let playingFirst = BrowserMediaControl.seekJavaScript(to: position, playingOnly: true)
        return runBrowserJavaScript(javaScript, playingFirst: playingFirst, in: appName) == "seek"
    }

    private static func sendBrowser(_ command: Command, to appName: String) -> Bool {
        if sendBrowserJavaScript(command, to: appName) {
            return true
        }

        // Boşluk ve ok tuşları sayfayı kaydırabildiği veya metin alanına yazılabildiği için
        // tarayıcıya sahte klavye girdisi göndermiyoruz. MediaRemote ve sayfa içi kontrol
        // başarısızsa komutu uygulanmamış saymak daha güvenlidir.
        return false
    }

    private static func browserAction(for command: Command) -> BrowserMediaControl.Action {
        switch command {
        case .play:
            return .play
        case .pause:
            return .pause
        case .playPause:
            return .playPause
        case .next:
            return .next
        case .previous:
            return .previous
        case .skipBackward15:
            return .skipBackward15
        case .skipForward15:
            return .skipForward15
        case .toggleShuffle, .toggleRepeat, .toggleFavorite:
            return .playPause
        }
    }

    private static func sendBrowserJavaScript(_ command: Command, to appName: String) -> Bool {
        let action = browserAction(for: command)
        let output = runBrowserJavaScript(
            BrowserMediaControl.javaScript(for: action),
            playingFirst: BrowserMediaControl.javaScript(for: action, playingOnly: true),
            in: appName
        )
        return BrowserMediaControl.didPerformAction(fromAppleScriptOutput: output)
    }

    /// Two passes over every tab: first only tabs with media that is playing right now
    /// (`playingFirst`), then the regular script, so the active tab wins over an earlier paused one.
    private static func runBrowserJavaScript(
        _ javaScript: String, playingFirst: String? = nil, in appName: String
    ) -> String? {
        func escape(_ source: String) -> String {
            source
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "\n", with: " ")
        }
        func loop(_ source: String) -> String {
            let escaped = escape(source)
            let call = appName == "Safari"
                ? "do JavaScript \"\(escaped)\" in browserTab"
                : "execute browserTab javascript \"\(escaped)\""
            return """
                repeat with browserWindow in windows
                  repeat with browserTab in tabs of browserWindow
                    try
                      set mediaResult to \(call)
                      if mediaResult is not "no-media" then return mediaResult
                    end try
                  end repeat
                end repeat
            """
        }
        let passes = [playingFirst, javaScript].compactMap { $0 }.map(loop).joined(separator: "\n")
        let script = """
        if application "\(appName)" is running then
          tell application "\(appName)"
        \(passes)
          end tell
        end if
        return ""
        """
        return runAppleScript(script)
    }

    private static func sendThroughMediaRemote(_ command: Command) -> Bool {
        let commandID = mediaRemoteCommandID(for: command)
        guard let library = dlopen(
                  "/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
                  RTLD_NOW
              )
        else {
            return false
        }
        defer { dlclose(library) }

        guard let symbol = dlsym(library, "MRMediaRemoteSendCommand") else {
            return false
        }

        typealias SendCommand = @convention(c) (Int, CFDictionary?) -> Bool
        let sendCommand = unsafeBitCast(symbol, to: SendCommand.self)
        return sendCommand(commandID, nil)
    }

    private static func mediaRemoteCommandID(for command: Command) -> Int {
        switch command {
        case .play:
            return 0
        case .pause:
            return 1
        case .playPause:
            return 2
        case .next:
            return 4
        case .previous:
            return 5
        case .skipBackward15:
            return 12
        case .skipForward15:
            return 13
        case .toggleShuffle, .toggleRepeat, .toggleFavorite:
            return -1
        }
    }

    /// Karıştır / tekrarla durumu. Yalnızca Müzik ve Spotify için; diğer kaynaklarda nil.
    struct PlaybackModes: Equatable, Sendable {
        var shuffle: Bool
        var `repeat`: Bool
    }

    static func supportsPlaybackModes(appName: String?) -> Bool {
        guard let appName else { return false }
        return ["Music", "Apple Music", "Müzik", "Spotify"].contains {
            $0.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }
    }

    static func readPlaybackModes(appName: String?) -> PlaybackModes? {
        guard supportsPlaybackModes(appName: appName), let appName else { return nil }
        let isSpotify = appName.localizedCaseInsensitiveCompare("Spotify") == .orderedSame
        let bundleIdentifier = isSpotify ? "com.spotify.client" : "com.apple.Music"
        let body = isSpotify
            ? "return (shuffling as text) & \"|\" & (repeating as text)"
            : "set repeatOn to ((song repeat as text) is not \"off\")\n    return (shuffle enabled as text) & \"|\" & (repeatOn as text)"
        let script = """
        if application id "\(bundleIdentifier)" is running then
          tell application id "\(bundleIdentifier)"
            \(body)
          end tell
        end if
        return ""
        """
        return parsePlaybackModes(runAppleScript(script))
    }

    static func parsePlaybackModes(_ output: String?) -> PlaybackModes? {
        guard let parts = output?.split(separator: "|", omittingEmptySubsequences: false), parts.count == 2,
              ["true", "false"].contains(String(parts[0])), ["true", "false"].contains(String(parts[1])) else { return nil }
        return PlaybackModes(shuffle: parts[0] == "true", repeat: parts[1] == "true")
    }

    // MARK: Beğeni ve sıra (Apple Music)

    /// Beğeni yalnızca Apple Music'te vardır.
    static func supportsFavorites(appName: String?) -> Bool {
        guard let appName else { return false }
        return ["Music", "Apple Music", "Müzik"].contains {
            $0.localizedCaseInsensitiveCompare(appName) == .orderedSame
        }
    }

    /// `favorited` yoksa (eski Music) `loved` denenir. Hiçbiri yazılamıyorsa (akış, kayıtsız parça)
    /// `ok` dönmez.
    static let favoriteToggleScript = """
    if application "Music" is running then
      tell application "Music"
        try
          set favorited of current track to (not (favorited of current track))
          return "ok"
        on error
          try
            set loved of current track to (not (loved of current track))
            return "ok"
          end try
        end try
      end tell
    end if
    return ""
    """

    /// Kalıcı kimlikle (`database ID`) çalma listesindeki parçayı hemen çalar. Liste bağlamı
    /// korunduğu için ardından gelen parçalar da aynı listeden sürer.
    static func playTrackScript(databaseID: String) -> String? {
        guard !databaseID.isEmpty, databaseID.allSatisfy(\.isNumber) else { return nil }
        return """
        if application "Music" is running then
          tell application "Music"
            play (first track of current playlist whose database ID is \(databaseID))
          end tell
          return "ok"
        end if
        return ""
        """
    }

    @discardableResult
    static func playMusicTrack(databaseID: String) -> Bool {
        guard let script = playTrackScript(databaseID: databaseID) else { return false }
        return runAppleScript(script) == "ok"
    }

    private static func runAppleScript(_ script: String) -> String? {
        ProcessCommandRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", script],
            timeoutSeconds: 2
        )?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
