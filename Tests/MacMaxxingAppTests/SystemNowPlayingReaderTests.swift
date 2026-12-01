import AppKit
import XCTest
@testable import MacMaxxingApp
@testable import MacMaxxingCore

final class SystemNowPlayingReaderTests: LocalizedTestCase {
    func testBrowserRefreshKeepsHigherResolutionArtworkAndSourceURL() throws {
        let lowResolution = try artworkData(width: 120, height: 90)
        let highResolution = try artworkData(width: 1_280, height: 720)
        let sourceURL = URL(string: "https://www.youtube.com/watch?v=quality")!

        let resolved = SystemNowPlayingReader.resolve(
            systemMedia: NowPlayingSnapshot(
                state: .playing,
                title: "Video",
                artist: "YouTube",
                appName: "Microsoft Edge",
                artworkData: lowResolution,
                elapsedTime: 10,
                duration: 100
            ),
            readMusic: { nil },
            readSpotify: { nil },
            readBrowser: { _, _ in
                NowPlayingSnapshot(
                    state: .playing,
                    title: "Video",
                    artist: "YouTube",
                    appName: "Microsoft Edge",
                    artworkData: highResolution,
                    elapsedTime: 10,
                    duration: 100,
                    sourceURL: sourceURL
                )
            }
        )

        XCTAssertEqual(resolved?.artworkData, highResolution)
        XCTAssertEqual(resolved?.sourceURL, sourceURL)
    }

    func testMusicParserReadsAllRealQueueItemsUpToTheLimit() {
        let recordSeparator = "\u{1E}"
        let fieldSeparator = "\u{1F}"
        let queue = [
            ["1", "Instant Crush", "Daft Punk", "337"],
            ["2", "The Less I Know the Better", "Tame Impala", "216"],
            ["3", "505", "Arctic Monkeys", "253"],
            ["4", "Should Not Render", "Artist", "180"] // 12 parçaya kadar sıra okunur
        ]
            .map { $0.joined(separator: fieldSeparator) }
            .joined(separator: recordSeparator)

        let snapshot = SystemNowPlayingReader.parseApplicationMedia(
            "playing||Midnight City||M83||Hurry Up, We're Dreaming||82||244||QUEUE||\(queue)",
            appName: "Music"
        )

        XCTAssertEqual(snapshot?.title, "Midnight City")
        XCTAssertEqual(snapshot?.albumTitle, "Hurry Up, We're Dreaming")
        XCTAssertEqual(snapshot?.elapsedTime, 82)
        XCTAssertEqual(snapshot?.duration, 244)
        XCTAssertEqual(snapshot?.queueItems.map(\.title), [
            "Instant Crush", "The Less I Know the Better", "505", "Should Not Render"
        ])
        XCTAssertEqual(snapshot?.queueItems.first?.duration, 337)
    }

    func testSystemMusicPlaybackIsEnrichedWithPlaylistQueueWithoutReplacingArtwork() {
        let systemArtwork = Data([0x01])
        let queue = [NowPlayingQueueItem(id: "next", title: "Sıradaki", artist: "Sanatçı", duration: 180)]
        let resolved = SystemNowPlayingReader.resolve(
            systemMedia: NowPlayingSnapshot(
                state: .playing,
                title: "Parça",
                artist: "Sanatçı",
                appName: "Music",
                artworkData: systemArtwork
            ),
            readMusic: {
                NowPlayingSnapshot(
                    state: .playing,
                    title: "Parça",
                    artist: "Sanatçı",
                    appName: "Music",
                    albumTitle: "Albüm",
                    elapsedTime: 12,
                    duration: 120,
                    queueItems: queue
                )
            },
            readSpotify: { XCTFail("Music oynatılırken Spotify okunmamalı"); return nil },
            readBrowser: { _, _ in XCTFail("Music oynatılırken tarayıcı okunmamalı"); return nil }
        )

        XCTAssertEqual(resolved?.artworkData, systemArtwork)
        XCTAssertEqual(resolved?.albumTitle, "Albüm")
        XCTAssertEqual(resolved?.queueItems, queue)
    }

    func testEnrichesMetadataLimitedBrowserPlaybackFromMatchingBrowser() {
        let systemMedia = NowPlayingSnapshot(
            state: .playing,
            title: nil,
            artist: nil,
            appName: "Microsoft Edge",
            elapsedTime: 2_336.1,
            duration: 3_792.4
        )
        var requestedAppName: String?
        var requestedState: NowPlayingState?

        let resolved = SystemNowPlayingReader.resolve(
            systemMedia: systemMedia,
            readMusic: { XCTFail("Sistem oynatması varken Music okunmamalı"); return nil },
            readSpotify: { XCTFail("Sistem oynatması varken Spotify okunmamalı"); return nil },
            readBrowser: { appName, state in
                requestedAppName = appName
                requestedState = state
                return NowPlayingSnapshot(
                    state: .playing,
                    title: "Sırlar Dünyası - MAKAM İÇİN YAPILAN FİŞLEME",
                    artist: "YouTube",
                    appName: "Microsoft Edge",
                    artworkData: Data([0x01])
                )
            }
        )

        XCTAssertEqual(requestedAppName, "Microsoft Edge")
        XCTAssertEqual(requestedState, .playing)
        XCTAssertEqual(resolved?.title, "Sırlar Dünyası - MAKAM İÇİN YAPILAN FİŞLEME")
        XCTAssertEqual(resolved?.artist, "YouTube")
        XCTAssertEqual(resolved?.state, .playing)
        XCTAssertEqual(resolved?.elapsedTime, 2_336.1)
        XCTAssertEqual(resolved?.duration, 3_792.4)
        XCTAssertEqual(resolved?.artworkData, Data([0x01]))
    }

    func testDoesNotMixSystemPlaybackWithAnotherBrowserWhenMetadataIsComplete() {
        let systemMedia = NowPlayingSnapshot(
            state: .paused,
            title: "Track",
            artist: "Artist",
            appName: "Music",
            albumTitle: "Album",
            artworkData: Data([0x01]),
            elapsedTime: 12,
            duration: 120
        )

        let resolved = SystemNowPlayingReader.resolve(
            systemMedia: systemMedia,
            readMusic: { nil },
            readSpotify: { nil },
            readBrowser: { _, _ in
                XCTFail("Eksiksiz ve tarayıcı dışı medya için tarayıcı okunmamalı")
                return nil
            }
        )

        XCTAssertEqual(resolved, systemMedia)
    }

    func testBrowserResolutionUsesBackgroundTabWhenJavaScriptIsUnavailable() {
        var didReadTabs = false

        let resolved = SystemNowPlayingReader.resolveBrowser(
            appName: "Microsoft Edge",
            preferredState: .playing,
            readActiveMedia: { nil },
            readTabs: {
                didReadTabs = true
                return [
                    .init(title: "ui component for ai agents - Arama / X", url: "https://x.com/search?q=ui"),
                    .init(
                        title: "Sırlar Dünyası - MAKAM İÇİN YAPILAN FİŞLEME - YouTube",
                        url: "https://www.youtube.com/watch?v=hlEmvzojwVk"
                    )
                ]
            },
            readArtwork: { url in
                XCTAssertEqual(url.absoluteString, "https://i.ytimg.com/vi/hlEmvzojwVk/maxresdefault.jpg")
                return Data([0x01])
            }
        )

        XCTAssertTrue(didReadTabs)
        XCTAssertEqual(resolved?.title, "Sırlar Dünyası - MAKAM İÇİN YAPILAN FİŞLEME")
        XCTAssertEqual(resolved?.state, .playing)
        XCTAssertEqual(resolved?.appName, "Microsoft Edge")
        XCTAssertEqual(resolved?.artworkData, Data([0x01]))
        XCTAssertEqual(resolved?.sourceURL?.absoluteString, "https://www.youtube.com/watch?v=hlEmvzojwVk")
    }

    func testBrowserResolutionPrefersJavaScriptMetadataWhenAvailable() {
        let activeMedia = NowPlayingSnapshot(
            state: .playing,
            title: "Exact Media Session Title",
            artist: "Exact Artist",
            appName: "Microsoft Edge"
        )

        let resolved = SystemNowPlayingReader.resolveBrowser(
            appName: "Microsoft Edge",
            readActiveMedia: { activeMedia },
            readTabs: { XCTFail("Aktif medya bulunduğunda sekmeler taranmamalı"); return [] },
            readArtwork: { _ in XCTFail("Kapak yeniden okunmamalı"); return nil }
        )

        XCTAssertEqual(resolved, activeMedia)
    }

    private func artworkData(width: Int, height: Int) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }
}
