import XCTest
@testable import MacMaxxingApp

final class MediaSourceIconTests: XCTestCase {
    func testNewSourcesHaveNamesAndSymbols() {
        let expected: [(String, String, String)] = [
            ("com.tidal.desktop", "TIDAL", "waveform"),
            ("com.amazon.music", "Amazon Music", "waveform"),
            ("com.apple.podcasts", "Podcasts", "mic.fill"),
            ("com.apple.TV", "Apple TV", "tv"),
            ("com.github.th-ch.youtube-music", "YouTube Music", "play.rectangle.fill"),
            ("com.deezer.deezer-desktop", "Deezer", "waveform"),
            ("org.videolan.vlc", "VLC", "play.tv"),
            ("com.colliderli.iina", "IINA", "play.tv"),
            ("com.apple.QuickTimePlayerX", "QuickTime Player", "play.rectangle"),
            ("com.apple.airplay", "AirPlay", "airplayaudio")
        ]
        for (id, name, symbol) in expected {
            XCTAssertEqual(MediaSourceCatalog.displayName(forBundleIdentifier: id), name, id)
            XCTAssertEqual(MediaSourceCatalog.symbol(forBundleIdentifier: id), symbol, id)
        }
    }

    @MainActor
    func testNameToBundleMappingIncludesNewAndExistingSources() {
        XCTAssertEqual(MediaSourceIcon.bundleIdentifier(forAppName: "TIDAL"), "com.tidal.desktop")
        XCTAssertEqual(MediaSourceIcon.bundleIdentifier(forAppName: "Apple Podcasts"), "com.apple.podcasts")
        XCTAssertEqual(MediaSourceIcon.bundleIdentifier(forAppName: "IINA"), "com.colliderli.iina")
        XCTAssertEqual(MediaSourceIcon.bundleIdentifier(forAppName: "Spotify"), "com.spotify.client")
        XCTAssertEqual(MediaSourceIcon.bundleIdentifier(forAppName: "Müzik"), "com.apple.Music")
        XCTAssertEqual(MediaSourceIcon.fallbackSymbol(forAppName: "VLC"), "play.tv")
    }

    @MainActor
    func testUnknownSourceFallsBack() {
        XCTAssertNil(MediaSourceIcon.bundleIdentifier(forAppName: "Bilinmeyen Oynatıcı"))
        XCTAssertNil(MediaSourceIcon.fallbackSymbol(forAppName: "Bilinmeyen Oynatıcı"))
        XCTAssertNil(MediaSourceCatalog.displayName(forBundleIdentifier: "com.example.nope"))
        XCTAssertEqual(MediaSourceCatalog.symbol(forBundleIdentifier: "com.example.nope"), MediaSourceCatalog.genericSymbol)
    }
}
