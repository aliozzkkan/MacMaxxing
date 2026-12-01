import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// M1: beğeni, 12 parçalık sıra, ada içi uygulama sesleri, kilit ekranı satırı ve geniş oynatıcıda sözler.
final class MediaCompletionTests: LocalizedTestCase {
    // MARK: Ayrıştırıcılar (osascript asla çalıştırılmaz)

    private func queueRecords(_ count: Int) -> String {
        (1...count).map { index in
            "\(1000 + index)\u{1F}Parça \(index)\u{1F}Sanatçı \(index)\u{1F}\(180 + index)\u{1E}"
        }.joined()
    }

    func testFavoriteStateParsesTrueFalseAndUnsupported() {
        func favorite(_ field: String) -> Bool?? {
            let snapshot = SystemNowPlayingReader.parseApplicationMedia(
                "playing||Şarkı||Sanatçı||Albüm||12||200||\(field)", appName: "Music"
            )
            return snapshot.map { $0.isFavorite }
        }
        XCTAssertEqual(favorite("true"), .some(true))
        XCTAssertEqual(favorite("false"), .some(false))
        // Akış / kayıtsız parça: boş alan → düğme gizli.
        XCTAssertEqual(favorite(""), .some(nil))
        XCTAssertEqual(favorite("missing value"), .some(nil))
        // Eski 6 alanlı çıktı da çalışır.
        let legacy = SystemNowPlayingReader.parseApplicationMedia("playing||Şarkı||Sanatçı||Albüm||12||200", appName: "Music")
        XCTAssertNotNil(legacy)
        XCTAssertNil(legacy?.isFavorite)
        XCTAssertEqual(SystemNowPlayingReader.parseFavorite(" TRUE\n"), true)
    }

    func testTwelveItemQueueParsesWithIDsAndDurations() throws {
        XCTAssertEqual(NowPlayingSnapshot.maxQueueItems, 12)
        XCTAssertEqual(SystemNowPlayingReader.musicQueueLength, 12)
        let output = "playing||Şarkı||Sanatçı||Albüm||12||200||true||QUEUE||\(queueRecords(12))"
        let snapshot = try XCTUnwrap(SystemNowPlayingReader.parseApplicationMedia(output, appName: "Music"))
        XCTAssertEqual(snapshot.queueItems.count, 12)
        XCTAssertEqual(snapshot.queueItems.first?.id, "1001")
        XCTAssertEqual(snapshot.queueItems.first?.title, "Parça 1")
        XCTAssertEqual(snapshot.queueItems.last?.id, "1012")
        XCTAssertEqual(snapshot.queueItems.last?.artist, "Sanatçı 12")
        XCTAssertEqual(snapshot.queueItems.last?.duration, 192)
        XCTAssertEqual(snapshot.isFavorite, true)
        // Üst sınır: fazlası kesilir.
        let long = try XCTUnwrap(SystemNowPlayingReader.parseApplicationMedia(
            "playing||Şarkı||Sanatçı||Albüm||12||200||false||QUEUE||\(queueRecords(15))", appName: "Music"
        ))
        XCTAssertEqual(long.queueItems.count, 12)
    }

    func testMusicReadScriptAsksForTwelveTracksAndFavoriteWithFallback() {
        let script = SystemNowPlayingReader.musicReadScript()
        XCTAssertTrue(script.contains("activeIndex + 12"))
        XCTAssertTrue(script.contains("favorited of activeTrack"))
        XCTAssertTrue(script.contains("loved of activeTrack"), "eski Music sürümleri için yedek")
        XCTAssertTrue(script.contains("||QUEUE||"))
    }

    func testFavoriteAndQueuePlaybackScripts() throws {
        XCTAssertTrue(SystemMediaControlService.supportsFavorites(appName: "Music"))
        XCTAssertTrue(SystemMediaControlService.supportsFavorites(appName: "Apple Music"))
        XCTAssertFalse(SystemMediaControlService.supportsFavorites(appName: "Spotify"))
        XCTAssertFalse(SystemMediaControlService.supportsFavorites(appName: nil))
        // Apple Music dışında komut hiç çalıştırılmadan reddedilir.
        XCTAssertFalse(SystemMediaControlService.send(.toggleFavorite, preferredAppName: "Spotify"))
        XCTAssertFalse(SystemMediaControlService.send(.toggleFavorite, preferredAppName: nil))

        XCTAssertTrue(SystemMediaControlService.favoriteToggleScript.contains("set favorited of current track"))
        XCTAssertTrue(SystemMediaControlService.favoriteToggleScript.contains("set loved of current track"))
        let play = try XCTUnwrap(SystemMediaControlService.playTrackScript(databaseID: "1042"))
        XCTAssertTrue(play.contains("first track of current playlist whose database ID is 1042"))
        // Kimlik yalnızca rakam olabilir: betiğe başka metin sızamaz.
        XCTAssertNil(SystemMediaControlService.playTrackScript(databaseID: "1; do shell script"))
        XCTAssertNil(SystemMediaControlService.playTrackScript(databaseID: ""))
        XCTAssertNil(SystemMediaControlService.playTrackScript(databaseID: "Music-Parça-Sanatçı"))
    }

    func testFavoriteSurvivesMergingWithSystemMedia() {
        let system = NowPlayingSnapshot(state: .playing, title: "Şarkı", artist: "Sanatçı", appName: "Music", duration: 200)
        let music = NowPlayingSnapshot(
            state: .playing, title: "Şarkı", artist: "Sanatçı", appName: "Music", duration: 200,
            queueItems: [NowPlayingQueueItem(id: "7", title: "Sıradaki")], isFavorite: true
        )
        let resolved = SystemNowPlayingReader.resolve(
            systemMedia: system, readMusic: { music }, readSpotify: { nil }, readBrowser: { _, _ in nil }
        )
        XCTAssertEqual(resolved?.isFavorite, true)
        XCTAssertEqual(resolved?.queueItems.map(\.id), ["7"])
    }

    // MARK: Odak

    private let assertionsActive = """
    {"data":[{"storeAssertionRecords":[{"assertionDetails":{"assertionDetailsModeIdentifier":"com.apple.focus.work","assertionDetailsIdentifier":"x"},"assertionStartDateTimestamp":1.0}]}],"header":{"version":1}}
    """
    private let assertionsIdle = #"{"data":[{"storeAssertionRecords":[]}],"header":{"version":1}}"#
    private let configurations = """
    {"data":[{"modeConfigurations":{
      "com.apple.focus.work":{"mode":{"modeIdentifier":"com.apple.focus.work","name":"İş"}},
      "com.apple.donotdisturb.mode.default":{"mode":{"name":"Rahatsız Etmeyin"}}}}]}
    """

    func testFocusParsingReadsActiveModeAndName() {
        let status = FocusStatusReader.parse(
            assertions: Data(assertionsActive.utf8), configurations: Data(configurations.utf8)
        )
        XCTAssertEqual(status, FocusStatus(isActive: true, name: "İş"))
        // Yapılandırma okunamıyorsa bilinen sistem odaklarının adı kullanılır.
        let builtIn = FocusStatusReader.parse(assertions: Data(assertionsActive.utf8), configurations: nil)
        XCTAssertEqual(builtIn?.isActive, true)
        XCTAssertEqual(builtIn?.name, "Çalışma")
        // Bilinmeyen kimlik: etkin ama adsız.
        let unknown = #"{"data":[{"storeAssertionRecords":[{"assertionDetails":{"assertionDetailsModeIdentifier":"com.example.custom"}}]}]}"#
        XCTAssertEqual(FocusStatusReader.parse(assertions: Data(unknown.utf8), configurations: nil), FocusStatus(isActive: true))
    }

    func testFocusParsingIdleAndBrokenInput() {
        XCTAssertEqual(
            FocusStatusReader.parse(assertions: Data(assertionsIdle.utf8), configurations: Data(configurations.utf8)),
            FocusStatus(isActive: false)
        )
        XCTAssertNil(FocusStatusReader.parse(assertions: nil, configurations: nil))
        XCTAssertNil(FocusStatusReader.parse(assertions: Data("bozuk".utf8), configurations: nil))
        XCTAssertNil(FocusStatusReader.parse(assertions: Data(#"{"data":"x"}"#.utf8), configurations: nil))
    }

    func testFocusStrategiesPreferIntentsThenFiles() {
        let files: (String) -> Data? = { path in
            if path.hasSuffix("Assertions.json") { return Data(self.assertionsActive.utf8) }
            if path.hasSuffix("ModeConfigurations.json") { return Data(self.configurations.utf8) }
            return nil
        }
        // İzin verilmiş ve odakta: ad dosyadan gelir.
        XCTAssertEqual(
            FocusStatusReader.current(intentsFocus: { true }, readFile: files, homeDirectory: "/h"),
            FocusStatus(isActive: true, name: "İş")
        )
        // İzin verilmiş ve odakta değil: dosya ne derse desin kapalı.
        XCTAssertEqual(
            FocusStatusReader.current(intentsFocus: { false }, readFile: files, homeDirectory: "/h"),
            FocusStatus(isActive: false)
        )
        // İzin yok: dosyaya düşer.
        XCTAssertEqual(
            FocusStatusReader.current(intentsFocus: { nil }, readFile: files, homeDirectory: "/h"),
            FocusStatus(isActive: true, name: "İş")
        )
        // İkisi de yoksa nil; çökme yok.
        XCTAssertNil(FocusStatusReader.current(intentsFocus: { nil }, readFile: { _ in nil }, homeDirectory: "/h"))
        // İzinli ama ad okunamıyor: etkin, adsız.
        XCTAssertEqual(
            FocusStatusReader.current(intentsFocus: { true }, readFile: { _ in nil }, homeDirectory: "/h"),
            FocusStatus(isActive: true)
        )
    }

    // MARK: Kilit ekranı satırı

    func testLockScreenStatusTexts() {
        var status = LockScreenStatus()
        XCTAssertEqual(status.awakeValueText(), "Kapalı")
        XCTAssertNil(status.focusValueText, "Odak okunamıyorsa yalnızca Uyanık Tut")
        status.awake = AwakeStatusStore.State(isActive: true, endsAt: nil)
        XCTAssertEqual(status.awakeValueText(), "Süresiz")
        status.awake = AwakeStatusStore.State(isActive: true, endsAt: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(status.awakeValueText().hasPrefix("Bitiş "))
        status.focus = FocusStatus(isActive: true, name: "İş")
        XCTAssertEqual(status.focusValueText, "İş")
        status.focus = FocusStatus(isActive: true)
        XCTAssertEqual(status.focusValueText, "Açık")
        status.focus = FocusStatus(isActive: false)
        XCTAssertEqual(status.focusValueText, "Kapalı")
    }

    @MainActor
    func testAwakeStatusStoreDropsEndDateWhenInactive() {
        let store = AwakeStatusStore()
        store.update(isActive: true, endsAt: Date(timeIntervalSince1970: 100))
        XCTAssertTrue(store.state.isActive)
        store.update(isActive: false, endsAt: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(store.state, AwakeStatusStore.State())
    }

    // MARK: Boyut ve yoklama

    func testMediaBodyGrowsForMixerPageAndAlwaysIncludesTheSwitch() {
        let grid = CGSize(width: 1_090, height: 330)
        let player = IslandLayoutMetrics.bodySize(
            for: .media, gridSize: grid, content: IslandContentHint(hasMedia: true, mediaPage: .player)
        )
        let mixer = IslandLayoutMetrics.bodySize(
            for: .media, gridSize: grid, content: IslandContentHint(hasMedia: true, mediaPage: .mixer)
        )
        let pad = IslandLayoutMetrics.outerPadding * 2
        let chrome = IslandLayoutMetrics.mediaSwitchHeight + IslandLayoutMetrics.mediaSwitchGap + pad
        XCTAssertEqual(player.height, chrome + IslandLayoutMetrics.mediaArtwork)
        XCTAssertEqual(mixer.height, chrome + IslandLayoutMetrics.mixerContentHeight)
        XCTAssertGreaterThan(mixer.height, player.height)
        XCTAssertEqual(mixer.width, IslandLayoutMetrics.compactWidth)
        // Çalan medya olmasa da liste sığar.
        let idleMixer = IslandLayoutMetrics.bodySize(
            for: .media, gridSize: grid, content: IslandContentHint(hasMedia: false, mediaPage: .mixer)
        )
        XCTAssertEqual(idleMixer.height, mixer.height)
        // Pencere en büyük hâle göre kurulur: hiçbir medya sayfası pencereyi aşmaz.
        let tiny = CGSize(width: 400, height: 120)
        let window = IslandLayoutMetrics.windowBodySize(gridSize: tiny)
        XCTAssertLessThanOrEqual(
            IslandLayoutMetrics.bodySize(for: .media, gridSize: tiny, content: .tallest).height, window.height
        )
    }

    @MainActor
    func testMixerPollsOnlyWhileItsPageIsVisible() {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { .init(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        var calls: [Bool] = []
        model.mixerPollingHook = { calls.append($0) }
        model.setPanelVisible(true)
        XCTAssertEqual(calls, [], "panel açıldı ama sayfa görünmüyor")
        model.select(.media)
        model.setMediaPage(.mixer)
        XCTAssertEqual(calls, [true])
        model.setMediaPage(.mixer)
        XCTAssertEqual(calls, [true], "aynı durum tekrar bildirilmez")
        model.select(.home)
        XCTAssertEqual(calls, [true, false], "başka sekmeye geçince durur")
        model.select(.media)
        XCTAssertEqual(calls, [true, false, true])
        model.setPanelVisible(false)
        XCTAssertEqual(calls, [true, false, true, false], "ada kapanınca durur")
        model.setPanelVisible(true)
        XCTAssertEqual(calls.last, true)
        model.setMediaPage(.player)
        XCTAssertEqual(calls.last, false)
        model.setPanelVisible(false)
    }

    @MainActor
    func testFavoriteToggleIsOptimisticAndOnlyForAppleMusic() async throws {
        let sent = SentCommands()
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { .init(status: .unavailable, events: []) },
            sendCommand: { command, app in sent.record(command, app) }, seek: { _, _ in }
        ))
        let music = NowPlayingSnapshot(
            state: .playing, title: "A", artist: "B", appName: "Music", duration: 100, isFavorite: false
        )
        model.ingestMedia(music, at: Date())
        XCTAssertTrue(model.canFavorite)
        model.toggleFavorite()
        XCTAssertEqual(model.nowPlaying?.isFavorite, true, "beklemeden çevrilir")
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(sent.commands, [.toggleFavorite])
        XCTAssertEqual(sent.apps, ["Music"])

        // Spotify'da veya beğenisi okunamayan parçada düğme yok ve komut gitmez.
        let spotify = NowPlayingSnapshot(state: .playing, title: "A", artist: "B", appName: "Spotify", isFavorite: false)
        model.ingestMedia(spotify, at: Date())
        XCTAssertFalse(model.canFavorite)
        let stream = NowPlayingSnapshot(state: .playing, title: "A", artist: "B", appName: "Music")
        model.ingestMedia(stream, at: Date())
        XCTAssertFalse(model.canFavorite)
        model.toggleFavorite()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(sent.commands.count, 1)
    }

    @MainActor
    func testQueueRowPlaysByPersistentID() async throws {
        let played = SentCommands()
        var source = IslandDataSource(
            readMedia: { nil }, readCalendar: { .init(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        )
        source.playQueueItem = { played.recordPlayed($0) }
        let model = IslandModel(dataSource: source)
        model.ingestMedia(NowPlayingSnapshot(
            state: .playing, title: "A", artist: "B", appName: "Music",
            queueItems: [NowPlayingQueueItem(id: "1005", title: "Sıradaki")]
        ), at: Date())
        XCTAssertTrue(model.canPlayQueueItems)
        model.playQueueItem(NowPlayingQueueItem(id: "1005", title: "Sıradaki"))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(played.playedIDs, ["1005"])
        model.ingestMedia(NowPlayingSnapshot(state: .playing, title: "A", artist: "B", appName: "Spotify"), at: Date())
        XCTAssertFalse(model.canPlayQueueItems)
        model.playQueueItem(NowPlayingQueueItem(id: "9", title: "x"))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(played.playedIDs, ["1005"])
    }

    // MARK: Ortak söz önbelleği

    @MainActor
    func testSharedLyricsCacheFetchesOnceForConcurrentSurfaces() async throws {
        let counter = SentCommands()
        let cache = LyricsCache()
        let fetch: @Sendable (LyricsQuery) async -> LyricsContent? = { _ in
            counter.recordFetch()
            try? await Task.sleep(for: .milliseconds(80))
            return .plain(["Satır"])
        }
        let track = NowPlayingSnapshot(state: .playing, title: "Parça", artist: "Sanatçı", appName: "Music", duration: 100)
        let floating = LyricsLoader(cache: cache, fetch: fetch)
        let island = LyricsLoader(cache: cache, fetch: fetch)
        floating.setEnabled(true, snapshot: track)
        island.setEnabled(true, snapshot: track)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(counter.fetchCount, 1, "aynı şarkı ağdan bir kez istenmeli")
        XCTAssertEqual(floating.state, .content(.plain(["Satır"])))
        XCTAssertEqual(island.state, .content(.plain(["Satır"])))
        // Kapatıp açınca önbellekten gelir.
        floating.setEnabled(false, snapshot: track)
        floating.setEnabled(true, snapshot: track)
        XCTAssertEqual(floating.state, .content(.plain(["Satır"])))
        XCTAssertEqual(counter.fetchCount, 1)
    }

    // MARK: Yardımcı

    private final class SentCommands: @unchecked Sendable {
        private let lock = NSLock()
        private var _commands: [SystemMediaControlService.Command] = []
        private var _apps: [String?] = []
        private var _played: [String] = []
        private var _fetches = 0
        func record(_ command: SystemMediaControlService.Command, _ app: String?) {
            lock.lock(); _commands.append(command); _apps.append(app); lock.unlock()
        }
        func recordPlayed(_ id: String) { lock.lock(); _played.append(id); lock.unlock() }
        func recordFetch() { lock.lock(); _fetches += 1; lock.unlock() }
        var commands: [SystemMediaControlService.Command] { lock.lock(); defer { lock.unlock() }; return _commands }
        var apps: [String?] { lock.lock(); defer { lock.unlock() }; return _apps }
        var playedIDs: [String] { lock.lock(); defer { lock.unlock() }; return _played }
        var fetchCount: Int { lock.lock(); defer { lock.unlock() }; return _fetches }
    }
}
