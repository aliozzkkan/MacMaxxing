import AppKit
import Foundation
import MacMaxxingCore

/// `ungive/mediaremote-adapter` ile macOS'un sistem genelindeki medya oturumuna erisir.
/// Adaptör bulunamaz veya gelecekteki bir macOS sürümünde çalışmazsa çağıran taraf
/// mevcut MediaRemote / AppleScript yöntemlerine otomatik olarak geri döner.
enum MediaRemoteAdapterClient {
    struct RuntimePaths: Equatable {
        let script: URL
        let framework: URL
        let testClient: URL
    }

    private struct Payload: Decodable {
        let bundleIdentifier: String?
        let parentApplicationBundleIdentifier: String?
        let playing: Bool?
        let title: String?
        let artist: String?
        let album: String?
        let duration: TimeInterval?
        let elapsedTime: TimeInterval?
        let elapsedTimeNow: TimeInterval?
        let playbackRate: Double?
        let artworkData: String?
    }

    static func read() -> NowPlayingSnapshot? {
        guard let paths = runtimePaths() else {
            return nil
        }

        let output = ProcessCommandRunner.run(
            executablePath: "/usr/bin/perl",
            arguments: adapterArguments(paths: paths, command: ["get", "--now"]),
            timeoutSeconds: 1.5
        )
        return output.flatMap { snapshot(from: $0, appNameForBundleID: applicationName) }
    }

    @discardableResult
    static func send(commandID: Int) -> Bool {
        guard let paths = runtimePaths() else {
            return false
        }

        return ProcessCommandRunner.run(
            executablePath: "/usr/bin/perl",
            arguments: adapterArguments(paths: paths, command: ["send", String(commandID)]),
            timeoutSeconds: 1.5
        ) != nil
    }

    @discardableResult
    static func seek(by offset: TimeInterval) -> Bool {
        guard let snapshot = read(),
              let target = seekTarget(
                  elapsedTime: snapshot.elapsedTime,
                  duration: snapshot.duration,
                  offset: offset
              )
        else {
            return false
        }

        return seek(to: target)
    }

    static func seekTarget(
        elapsedTime: TimeInterval?,
        duration: TimeInterval?,
        offset: TimeInterval
    ) -> TimeInterval? {
        guard let elapsedTime,
              elapsedTime.isFinite,
              elapsedTime >= 0,
              offset.isFinite
        else {
            return nil
        }

        let unclampedTarget = max(0, elapsedTime + offset)
        if let duration, duration.isFinite, duration > 0 {
            return min(duration, unclampedTarget)
        }
        return unclampedTarget
    }

    @discardableResult
    static func seek(to position: TimeInterval) -> Bool {
        guard position.isFinite,
              position >= 0,
              position <= Double(Int64.max) / 1_000_000,
              let paths = runtimePaths()
        else {
            return false
        }

        let microseconds = Int64((position * 1_000_000).rounded())
        return ProcessCommandRunner.run(
            executablePath: "/usr/bin/perl",
            arguments: adapterArguments(paths: paths, command: ["seek", String(microseconds)]),
            timeoutSeconds: 1.5
        ) != nil
    }

    /// Tanı ekranları ve sürüm kontrolleri için adaptörün kendi sağlık testini çalıştırır.
    /// Bu test medya çalmıyorken kısa süreli sahte bir oturum oluşturabildiğinden normal
    /// yenileme döngüsünde çağrılmaz.
    static func healthCheck() -> Bool {
        guard let paths = runtimePaths() else {
            return false
        }

        return ProcessCommandRunner.run(
            executablePath: "/usr/bin/perl",
            arguments: adapterArguments(paths: paths, command: ["test"]),
            timeoutSeconds: 3
        ) != nil
    }

    static func runtimePaths(
        bundle: Bundle = .main,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileExists: (String) -> Bool = FileManager.default.fileExists(atPath:)
    ) -> RuntimePaths? {
        let framework: URL
        let resourceDirectory: URL

        // Ortam değişkeniyle adaptör kökü değiştirme yalnızca geliştirme (DEBUG) derlemelerinde geçerlidir;
        // yayın derlemesinde dışarıdan yönlendirilen bir perl betiği/çerçeve yüklenmesi engellenir.
        var overrideRoot: String?
        #if DEBUG
        overrideRoot = environment["MACMAXXING_MEDIAREMOTE_ADAPTER_ROOT"]
        #endif
        if let rootPath = overrideRoot, !rootPath.isEmpty {
            let root = URL(fileURLWithPath: rootPath, isDirectory: true)
            framework = root.appendingPathComponent("Frameworks/MediaRemoteAdapter.framework", isDirectory: true)
            resourceDirectory = root.appendingPathComponent("Resources/MediaRemoteAdapter", isDirectory: true)
        } else if let frameworksURL = bundle.privateFrameworksURL,
                  let resourcesURL = bundle.resourceURL {
            framework = frameworksURL.appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true)
            resourceDirectory = resourcesURL.appendingPathComponent("MediaRemoteAdapter", isDirectory: true)
        } else {
            return nil
        }

        let paths = RuntimePaths(
            script: resourceDirectory.appendingPathComponent("mediaremote-adapter.pl"),
            framework: framework,
            testClient: resourceDirectory.appendingPathComponent("MediaRemoteAdapterTestClient")
        )
        guard fileExists(paths.script.path),
              fileExists(paths.framework.appendingPathComponent("MediaRemoteAdapter").path),
              fileExists(paths.testClient.path)
        else {
            return nil
        }
        return paths
    }

    static func snapshot(
        from output: String,
        appNameForBundleID: (String) -> String? = { _ in nil }
    ) -> NowPlayingSnapshot? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "null", let data = trimmed.data(using: .utf8) else {
            return nil
        }

        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return nil
        }

        let title = cleaned(payload.title)
        let artist = cleaned(payload.artist)
        guard title != nil || artist != nil else {
            return nil
        }

        let bundleID = cleaned(payload.parentApplicationBundleIdentifier)
            ?? cleaned(payload.bundleIdentifier)
        let state: NowPlayingState
        if let playing = payload.playing {
            state = playing ? .playing : .paused
        } else if let playbackRate = payload.playbackRate {
            state = playbackRate > 0 ? .playing : .paused
        } else {
            state = .unknown
        }

        return NowPlayingSnapshot(
            state: state,
            title: title,
            artist: artist,
            appName: bundleID.flatMap(appNameForBundleID),
            albumTitle: cleaned(payload.album),
            artworkData: artworkData(from: payload.artworkData),
            elapsedTime: nonnegative(payload.elapsedTimeNow ?? payload.elapsedTime),
            duration: positive(payload.duration)
        )
    }

    private static func adapterArguments(paths: RuntimePaths, command: [String]) -> [String] {
        [paths.script.path, paths.framework.path, paths.testClient.path] + command
    }

    private static func applicationName(bundleIdentifier: String) -> String? {
        if let runningName = NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        ).first?.localizedName {
            return runningName
        }

        if let knownName = MediaSourceCatalog.displayName(forBundleIdentifier: bundleIdentifier) {
            return knownName
        }

        guard let appURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: bundleIdentifier
        ) else {
            return nil
        }
        return Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? Bundle(url: appURL)?.object(forInfoDictionaryKey: "CFBundleName") as? String
    }

    private static func artworkData(from encoded: String?) -> Data? {
        guard let encoded, encoded.count <= 8_000_000 else {
            return nil
        }
        return Data(base64Encoded: encoded, options: .ignoreUnknownCharacters)
    }

    private static func cleaned(_ value: String?) -> String? {
        guard let value else { return nil }
        let result = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return result.isEmpty ? nil : result
    }

    private static func nonnegative(_ value: TimeInterval?) -> TimeInterval? {
        guard let value, value.isFinite, value >= 0 else { return nil }
        return value
    }

    private static func positive(_ value: TimeInterval?) -> TimeInterval? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }
}
