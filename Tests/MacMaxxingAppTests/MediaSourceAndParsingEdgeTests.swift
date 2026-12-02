import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Medya katmanı uç durumları: kaynak kataloğu tutarlılığı, `AudioLevelMonitor` yaşam döngüsü
/// (gerçek ses motoru başlatılmadan) ve uygulama/tarayıcı çıktısı ayrıştırma.
final class MediaSourceAndParsingEdgeTests: LocalizedTestCase {
    // MARK: Katalog

    func testCatalogEntriesAreUniqueAndComplete() {
        let entries = MediaSourceCatalog.entries
        XCTAssertEqual(Set(entries.map { $0.bundleIdentifier.lowercased() }).count, entries.count, "paket kimlikleri tekil")
        let aliases = entries.flatMap(\.aliases)
        XCTAssertEqual(Set(aliases).count, aliases.count, "bir takma ad iki kaynağa eşlenemez")
        for entry in entries {
            XCTAssertFalse(entry.displayName.isEmpty, entry.bundleIdentifier)
            XCTAssertFalse(entry.symbol.isEmpty, entry.bundleIdentifier)
            XCTAssertFalse(entry.aliases.isEmpty, entry.bundleIdentifier)
            for alias in entry.aliases {
                XCTAssertEqual(alias, alias.lowercased(), "takma ad küçük harf: \(alias)")
            }
            XCTAssertEqual(MediaSourceCatalog.entry(forBundleIdentifier: entry.bundleIdentifier)?.displayName, entry.displayName)
        }
    }

    func testNameMatchingIgnoresCaseAndDiacriticsButNotWhitespace() {
        XCTAssertEqual(MediaSourceCatalog.bundleIdentifier(forAppName: "SPOTIFY"), "com.spotify.client")
        XCTAssertEqual(MediaSourceCatalog.bundleIdentifier(forAppName: "Amazon Music"), "com.amazon.music")
        XCTAssertEqual(MediaSourceCatalog.bundleIdentifier(forAppName: "Apple TV"), "com.apple.TV")
        XCTAssertEqual(MediaSourceCatalog.bundleIdentifier(forAppName: "TV"), "com.apple.TV")
        XCTAssertEqual(MediaSourceCatalog.bundleIdentifier(forAppName: "Podcast"), "com.apple.podcasts")
        XCTAssertEqual(MediaSourceCatalog.bundleIdentifier(forAppName: "MÜZİK"), "com.apple.Music", "Türkçe büyük harf ve aksan")
        XCTAssertNil(MediaSourceCatalog.bundleIdentifier(forAppName: ""))
        XCTAssertNil(MediaSourceCatalog.bundleIdentifier(forAppName: " Spotify "), "kenar boşlukları kırpılmaz")
        XCTAssertNil(MediaSourceCatalog.bundleIdentifier(forAppName: "Amazon"))
    }

    func testBundleIdentifierLookupIsCaseInsensitive() {
        XCTAssertEqual(MediaSourceCatalog.displayName(forBundleIdentifier: "COM.TIDAL.DESKTOP"), "TIDAL")
        XCTAssertEqual(MediaSourceCatalog.symbol(forBundleIdentifier: "com.APPLE.podcasts"), "mic.fill")
    }

    @MainActor
    func testIconLookupRejectsNilAndEmptyNamesWithoutTouchingWorkspace() {
        XCTAssertNil(MediaSourceIcon.icon(forAppName: nil))
        XCTAssertNil(MediaSourceIcon.icon(forAppName: ""))
        XCTAssertNil(MediaSourceIcon.fallbackSymbol(forAppName: nil))
        XCTAssertEqual(MediaSourceIcon.fallbackSymbol(forAppName: "Apple TV"), "tv")
        XCTAssertEqual(MediaSourceIcon.fallbackSymbol(forAppName: "Amazon Music"), "waveform")
    }

    // MARK: AudioLevelMonitor yaşam döngüsü

    func testDisabledMonitorNeverReportsLevelsAndNeverStartsAnEngine() {
        let monitor = AudioLevelMonitor()
        XCTAssertNil(monitor.levels(), "etkinleştirilmeden düzey yok")
        monitor.setEnabled(false)
        XCTAssertNil(monitor.levels())
        monitor.setEnabled(false)
        XCTAssertNil(monitor.levels(), "tekrarlanan kapatma zararsız")
    }

    @MainActor
    func testFirstEnableReportsIdleAndDisableReportsOffWithoutStartingAnEngine() async throws {
        let status = AudioLevelStatusModel.shared
        let original = status.state
        defer { status.state = original }
        status.state = .off
        let monitor = AudioLevelMonitor()

        monitor.setEnabled(true)   // ilk uygulama: yalnızca "boşta" yayımlar; motor başlamaz
        try await waitForState(.idle, status)
        monitor.setEnabled(false)
        try await waitForState(.off, status)
        XCTAssertNil(monitor.levels())
    }

    @MainActor
    private func waitForState(_ expected: AudioLevelState, _ status: AudioLevelStatusModel) async throws {
        for _ in 0..<100 where status.state != expected {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(status.state, expected)
    }

    @MainActor
    func testStatusSummaryExistsForEveryVisibleState() {
        let status = AudioLevelStatusModel.shared
        let original = status.state
        defer { status.state = original }
        status.state = .off
        XCTAssertEqual(status.summary, "")
        for state in [AudioLevelState.idle, .active, .noSignal, .unavailable] {
            status.state = state
            XCTAssertFalse(status.summary.isEmpty, "\(state)")
        }
    }

    func testRetryBackoffBoundaryAndIdleBoundary() {
        let delay = AudioLevelFallback.retryDelaySeconds
        XCTAssertFalse(AudioLevelFallback.shouldAttemptStart(enabled: true, running: false, lastFailure: 100, now: 100 + delay - 0.001))
        XCTAssertTrue(AudioLevelFallback.shouldAttemptStart(enabled: true, running: false, lastFailure: 100, now: 100 + delay))
        XCTAssertFalse(AudioLevelFallback.shouldStopIdle(lastPull: 10, now: 10 + AudioLevelFallback.idleStopSeconds), "tam sınırda durmaz")
        XCTAssertTrue(AudioLevelFallback.shouldStopIdle(lastPull: 10, now: 10 + AudioLevelFallback.idleStopSeconds + 0.001))
        XCTAssertEqual(AudioLevelFallback.barHeight(live: [2, -1], index: 0, canned: 0.3), 1.0, accuracy: 1e-6, "üst sınıra kırpılır")
        XCTAssertEqual(AudioLevelFallback.barHeight(live: [2, -1], index: 1, canned: 0.3), 0.12, accuracy: 1e-6, "alt sınıra kırpılır")
    }

    // MARK: Uygulama çıktısı ayrıştırma

    func testApplicationMediaRejectsEmptyAndTruncatedOutput() {
        XCTAssertNil(SystemNowPlayingReader.parseApplicationMedia(nil, appName: "Music"))
        XCTAssertNil(SystemNowPlayingReader.parseApplicationMedia("", appName: "Music"))
        XCTAssertNil(SystemNowPlayingReader.parseApplicationMedia("playing||Başlık", appName: "Music"))
    }

    func testApplicationMediaFieldDefaults() throws {
        let minimal = try XCTUnwrap(SystemNowPlayingReader.parseApplicationMedia("playing||Başlık||Sanatçı", appName: "Spotify"))
        XCTAssertEqual(minimal.state, .playing)
        XCTAssertEqual(minimal.appName, "Spotify")
        XCTAssertNil(minimal.albumTitle)
        XCTAssertNil(minimal.elapsedTime)
        XCTAssertNil(minimal.duration)
        XCTAssertNil(minimal.isFavorite)
        XCTAssertTrue(minimal.queueItems.isEmpty)

        let odd = try XCTUnwrap(SystemNowPlayingReader.parseApplicationMedia("stopped||T||A||||abc||12.5||maybe", appName: "Music"))
        XCTAssertEqual(odd.state, .paused, "playing dışındaki her değer duraklatıldı sayılır")
        XCTAssertNil(odd.albumTitle, "boş albüm nil")
        XCTAssertNil(odd.elapsedTime, "sayı olmayan konum nil")
        XCTAssertEqual(odd.duration, 12.5)
        XCTAssertNil(odd.isFavorite, "tanınmayan beğeni değeri nil")
    }

    func testApplicationMediaQueueSkipsMalformedRecordsAndSynthesizesIDs() throws {
        let queue = [
            "id1\u{1F}Bir\u{1F}Sanatçı\u{1F}120",
            "\u{1F}İki\u{1F}\u{1F}abc",        // kimlik yok, sanatçı yok, süre geçersiz
            "id3\u{1F}\u{1F}X\u{1F}10",         // başlık boş: atlanır
            "yalnizca-iki\u{1F}alan",           // alan sayısı yanlış: atlanır
            "id5\u{1F}Beş\u{1F}Ses\u{1F}30"
        ].joined(separator: "\u{1E}")
        let snapshot = try XCTUnwrap(SystemNowPlayingReader.parseApplicationMedia("paused||T||A||||1||2||true||QUEUE||" + queue, appName: "Music"))
        XCTAssertEqual(snapshot.isFavorite, true)
        XCTAssertEqual(snapshot.queueItems.map(\.title), ["Bir", "İki", "Beş"])
        XCTAssertEqual(snapshot.queueItems[1].id, "Music-İki-")
        XCTAssertNil(snapshot.queueItems[1].artist)
        XCTAssertNil(snapshot.queueItems[1].duration)
        XCTAssertEqual(snapshot.queueItems[0].duration, 120)
    }

    func testFavoriteParsingAndBrowserBundleMapping() {
        XCTAssertEqual(SystemNowPlayingReader.parseFavorite(" TRUE\n"), true)
        XCTAssertEqual(SystemNowPlayingReader.parseFavorite("False"), false)
        XCTAssertNil(SystemNowPlayingReader.parseFavorite(""))
        XCTAssertNil(SystemNowPlayingReader.parseFavorite("missing value"))
        XCTAssertEqual(SystemNowPlayingReader.bundleIdentifier(forBrowser: "Safari"), "com.apple.Safari")
        XCTAssertEqual(SystemNowPlayingReader.bundleIdentifier(forBrowser: "Google Chrome"), "com.google.Chrome")
        XCTAssertEqual(SystemNowPlayingReader.bundleIdentifier(forBrowser: "Microsoft Edge"), "com.microsoft.edgemac")
        XCTAssertNil(SystemNowPlayingReader.bundleIdentifier(forBrowser: "Arc"))
        XCTAssertNil(SystemNowPlayingReader.bundleIdentifier(forBrowser: "safari"))
    }
}
