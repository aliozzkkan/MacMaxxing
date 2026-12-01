import XCTest
import MacMaxxingCore
@testable import MacMaxxingApp

final class LyricsTests: XCTestCase {
    func testParsesTimeTagsMultipleTagsAndSkipsMetadata() {
        let lrc = """
        [ar:Sanatçı]
        [ti:Parça]
        [00:01.00]Satır bir
        [00:05.50]Satır iki
        [00:20][00:03.25]Tekrar eden
        [01:02:50]Üç parçalı

        düz metin
        [00:09.00]
        """
        let lines = LyricsParser.parseSynced(lrc)
        XCTAssertEqual(lines.map(\.text), ["Satır bir", "Tekrar eden", "Satır iki", "", "Tekrar eden", "Üç parçalı"])
        XCTAssertEqual(lines.map(\.time), [1, 3.25, 5.5, 9, 20, 62.5])
        XCTAssertEqual(lines.map(\.id), Array(0..<6))
    }

    func testCurrentIndexFollowsElapsedTime() {
        let lines = LyricsParser.parseSynced("[00:02.00]A\n[00:05.00]B\n[00:09.00]C")
        XCTAssertNil(LyricsParser.currentIndex(in: lines, at: 1.9))
        XCTAssertEqual(LyricsParser.currentIndex(in: lines, at: 2), 0)
        XCTAssertEqual(LyricsParser.currentIndex(in: lines, at: 8.99), 1)
        XCTAssertEqual(LyricsParser.currentIndex(in: lines, at: 500), 2)
        XCTAssertNil(LyricsParser.currentIndex(in: [], at: 3))
    }

    func testLyricsWindowCentersOnCurrentLine() {
        XCTAssertEqual(SyncedLyricsList.window(count: 10, current: 5), 3..<8)
        XCTAssertEqual(SyncedLyricsList.window(count: 10, current: nil), 0..<3)
        XCTAssertEqual(SyncedLyricsList.window(count: 10, current: 9), 7..<10)
        XCTAssertEqual(SyncedLyricsList.window(count: 0, current: nil), 0..<0)
    }

    func testPlainLyricsTrimEdges() {
        XCTAssertEqual(LyricsParser.parsePlain("\n Satır bir \n\nSatır iki\n\n"), ["Satır bir", "", "Satır iki"])
    }

    func testRequestURLCarriesOnlyTrackMetadata() throws {
        let query = try XCTUnwrap(LyricsQuery(title: "Parça Adı", artist: "Sanatçı & Ortak", album: "Albüm", duration: 200.4))
        let url = try XCTUnwrap(LyricsService.url(for: query))
        XCTAssertEqual(url.host, "lrclib.net")
        XCTAssertEqual(url.path, "/api/get")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.map(\.name), ["artist_name", "track_name", "album_name", "duration"])
        XCTAssertEqual(items.first?.value, "Sanatçı & Ortak")
        XCTAssertEqual(items.last?.value, "200")
        XCTAssertNil(LyricsQuery(title: nil, artist: "X", album: nil, duration: nil))
    }

    func testResponseContentPrefersSyncedThenPlainThenNotFound() {
        let synced = Data(#"{"syncedLyrics":"[00:01.00]Satır bir","plainLyrics":"Satır bir"}"#.utf8)
        XCTAssertEqual(LyricsService.content(fromResponse: synced), .synced([LyricLine(id: 0, time: 1, text: "Satır bir")]))
        let plain = Data(#"{"syncedLyrics":null,"plainLyrics":"Satır bir\nSatır iki"}"#.utf8)
        XCTAssertEqual(LyricsService.content(fromResponse: plain), .plain(["Satır bir", "Satır iki"]))
        XCTAssertEqual(LyricsService.content(fromResponse: Data(#"{"instrumental":true}"#.utf8)), .notFound)
        XCTAssertEqual(LyricsService.content(fromResponse: Data("x".utf8)), .notFound)
    }

    func testPlaybackModesParsing() {
        XCTAssertEqual(SystemMediaControlService.parsePlaybackModes("true|false"), .init(shuffle: true, repeat: false))
        XCTAssertNil(SystemMediaControlService.parsePlaybackModes("missing value|false"))
        XCTAssertNil(SystemMediaControlService.parsePlaybackModes(""))
        XCTAssertTrue(SystemMediaControlService.supportsPlaybackModes(appName: "Spotify"))
        XCTAssertFalse(SystemMediaControlService.supportsPlaybackModes(appName: "Safari"))
    }

    @MainActor
    func testLyricsAreFetchedOnlyAfterEnablingAndCachedPerTrack() async throws {
        let counter = Counter()
        var source = IslandDataSource(
            readMedia: { nil }, readCalendar: { .init(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        )
        source.fetchLyrics = { _ in counter.increment(); return .plain(["Satır bir"]) }
        let model = IslandModel(dataSource: source)
        let track = NowPlayingSnapshot(state: .playing, title: "Parça", artist: "Sanatçı", appName: "Music", duration: 100)
        model.ingestMedia(track, at: Date())
        XCTAssertEqual(counter.value, 0)
        model.setLyricsEnabled(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(counter.value, 1)
        XCTAssertEqual(model.lyricsState, .content(.plain(["Satır bir"])))
        model.setLyricsEnabled(false)
        model.setLyricsEnabled(true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(counter.value, 1, "önbellekten gelmeli")
    }

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func increment() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }
}
