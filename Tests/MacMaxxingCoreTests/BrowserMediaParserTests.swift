import XCTest
@testable import MacMaxxingCore

final class BrowserMediaParserTests: LocalizedTestCase {
    func testBuildsYouTubeArtworkURLFromWatchPage() {
        XCTAssertEqual(
            BrowserMediaParser.youtubeArtworkURL(
                for: "https://www.youtube.com/watch?v=Zhdqv8HBjZE&list=example"
            )?.absoluteString,
            "https://i.ytimg.com/vi/Zhdqv8HBjZE/maxresdefault.jpg"
        )
    }

    func testBuildsYouTubeArtworkURLFromShortLink() {
        XCTAssertEqual(
            BrowserMediaParser.youtubeArtworkURL(for: "https://youtu.be/Zhdqv8HBjZE?t=30")?.absoluteString,
            "https://i.ytimg.com/vi/Zhdqv8HBjZE/maxresdefault.jpg"
        )
    }

    func testDoesNotBuildArtworkURLForNonYouTubeOrInvalidVideoID() {
        XCTAssertNil(BrowserMediaParser.youtubeArtworkURL(for: "https://example.com/watch?v=Zhdqv8HBjZE"))
        XCTAssertNil(BrowserMediaParser.youtubeArtworkURL(for: "https://youtube.com/watch?v=bad/id"))
    }

    func testParsesYouTubeTabTitle() {
        let snapshot = BrowserMediaParser.snapshot(
            appName: "Safari",
            title: "Radiohead - Everything In Its Right Place - YouTube",
            url: "https://www.youtube.com/watch?v=abc"
        )

        XCTAssertEqual(snapshot, NowPlayingSnapshot(
            state: .unknown,
            title: "Radiohead - Everything In Its Right Place",
            artist: "YouTube",
            appName: "Safari",
            sourceURL: URL(string: "https://www.youtube.com/watch?v=abc")
        ))
    }

    func testParsesYouTubeMusicTitleWithoutLeavingMusicSuffix() {
        let snapshot = BrowserMediaParser.snapshot(
            appName: "Google Chrome",
            title: "Everything In Its Right Place - YouTube Music",
            url: "https://music.youtube.com/watch?v=abc"
        )

        XCTAssertEqual(snapshot?.title, "Everything In Its Right Place")
        XCTAssertEqual(snapshot?.artist, "YouTube Music")
    }

    func testIgnoresNonMediaBrowserTab() {
        let snapshot = BrowserMediaParser.snapshot(
            appName: "Safari",
            title: "Apple Developer",
            url: "https://developer.apple.com"
        )

        XCTAssertNil(snapshot)
    }

    func testParsesLikelyVideoBrowserTabWhenJavaScriptMediaCheckIsUnavailable() {
        let snapshot = BrowserMediaParser.likelyMediaTabSnapshot(
            appName: "Microsoft Edge",
            title: "Survivor 2026 142.Bölüm izle Full 4 Haziran | Ddizi - 7.Parça",
            url: "https://www.ddizi.im/izle/91282/survivor-2026-142-bolum-izle-4-haziran.htm/7"
        )

        XCTAssertEqual(snapshot, NowPlayingSnapshot(
            state: .unknown,
            title: "Survivor 2026 142.Bölüm izle Full 4 Haziran | Ddizi - 7.Parça",
            artist: "ddizi.im",
            appName: "Microsoft Edge",
            sourceURL: URL(string: "https://www.ddizi.im/izle/91282/survivor-2026-142-bolum-izle-4-haziran.htm/7")
        ))
    }

    func testIgnoresLikelyMediaFallbackForNormalPages() {
        let snapshot = BrowserMediaParser.likelyMediaTabSnapshot(
            appName: "Microsoft Edge",
            title: "Apple Developer",
            url: "https://developer.apple.com"
        )

        XCTAssertNil(snapshot)
    }

    func testFindsYouTubeInBackgroundTabWithoutJavaScript() {
        let match = BrowserMediaParser.bestTabSnapshot(
            appName: "Microsoft Edge",
            tabs: [
                .init(title: "ui component for ai agents - Arama / X", url: "https://x.com/search?q=ui"),
                .init(
                    title: "Sırlar Dünyası - MAKAM İÇİN YAPILAN FİŞLEME - YouTube",
                    url: "https://www.youtube.com/watch?v=hlEmvzojwVk"
                )
            ],
            preferredState: .playing
        )

        XCTAssertEqual(match?.snapshot.title, "Sırlar Dünyası - MAKAM İÇİN YAPILAN FİŞLEME")
        XCTAssertEqual(match?.snapshot.state, .playing)
        XCTAssertEqual(match?.snapshot.appName, "Microsoft Edge")
        XCTAssertEqual(match?.url, "https://www.youtube.com/watch?v=hlEmvzojwVk")
    }

    func testAllTabFallbackDoesNotMistakeOrdinaryPagesForMedia() {
        XCTAssertNil(BrowserMediaParser.bestTabSnapshot(
            appName: "Microsoft Edge",
            tabs: [
                .init(title: "Apple Developer", url: "https://developer.apple.com"),
                .init(title: "Search", url: "https://x.com/search?q=swift")
            ],
            preferredState: .playing
        ))
    }

    func testParsesGenericBrowserMediaWhenPageHasActiveMedia() {
        let artwork = Data([0x01, 0x02])
        let snapshot = BrowserMediaParser.activeMediaSnapshot(
            appName: "Safari",
            stateText: "playing",
            title: "Course Lesson 4",
            url: "https://example.com/watch/lesson-4",
            albumTitle: "Swift Course",
            artworkData: artwork,
            elapsedTime: 42,
            duration: 180
        )

        XCTAssertEqual(snapshot, NowPlayingSnapshot(
            state: .playing,
            title: "Course Lesson 4",
            artist: "example.com",
            appName: "Safari",
            albumTitle: "Swift Course",
            artworkData: artwork,
            elapsedTime: 42,
            duration: 180,
            sourceURL: URL(string: "https://example.com/watch/lesson-4")
        ))
    }

    func testIgnoresGenericBrowserMediaWithoutTitleOrURL() {
        let snapshot = BrowserMediaParser.activeMediaSnapshot(
            appName: "Safari",
            stateText: "playing",
            title: " ",
            url: ""
        )

        XCTAssertNil(snapshot)
    }

    func testLabelsLocalWebPlayersReadably() {
        let snapshot = BrowserMediaParser.activeMediaSnapshot(
            appName: "Google Chrome",
            stateText: "paused",
            title: "VidCut · Film Tanımı · Üretimler",
            url: "http://127.0.0.1:3000/projects"
        )

        XCTAssertEqual(snapshot?.artist, "Yerel medya")
        XCTAssertEqual(snapshot?.state, .paused)
    }

    func testDoesNotTreatUnexpectedBrowserStateAsPlaying() {
        let snapshot = BrowserMediaParser.activeMediaSnapshot(
            appName: "Google Chrome",
            stateText: "buffering",
            title: "A Movie",
            url: "https://example.com/watch"
        )

        XCTAssertEqual(snapshot?.state, .unknown)
    }

    func testPrefersBrowserMediaSessionArtistOverHostName() {
        let snapshot = BrowserMediaParser.activeMediaSnapshot(
            appName: "Google Chrome",
            stateText: "playing",
            title: "Everything In Its Right Place",
            url: "https://music.example.com/player",
            artist: "Radiohead"
        )

        XCTAssertEqual(snapshot?.artist, "Radiohead")
    }

    func testBrowserMediaControlRecognizesOnlyRealToggleResults() {
        XCTAssertTrue(BrowserMediaControl.didToggleMedia(fromAppleScriptOutput: "play"))
        XCTAssertTrue(BrowserMediaControl.didToggleMedia(fromAppleScriptOutput: "pause"))
        XCTAssertFalse(BrowserMediaControl.didToggleMedia(fromAppleScriptOutput: "no-media"))
        XCTAssertFalse(BrowserMediaControl.didToggleMedia(fromAppleScriptOutput: ""))
        XCTAssertFalse(BrowserMediaControl.didToggleMedia(fromAppleScriptOutput: nil))
    }

    func testBrowserMediaControlJavaScriptReturnsNoMediaInsteadOfFalseSuccess() {
        XCTAssertTrue(BrowserMediaControl.playPauseJavaScript.contains("return 'no-media'"))
        XCTAssertTrue(BrowserMediaControl.playPauseJavaScript.contains("active.play()"))
        XCTAssertTrue(BrowserMediaControl.playPauseJavaScript.contains("active.pause()"))
    }

    func testPlayingOnlyScriptsFilterToPlayingElements() {
        let filter = "!item.paused && !item.ended && item.readyState > 2"
        for action in [BrowserMediaControl.Action.playPause, .play, .skipForward15, .next] {
            XCTAssertTrue(BrowserMediaControl.javaScript(for: action, playingOnly: true).contains(filter))
            XCTAssertFalse(BrowserMediaControl.javaScript(for: action).contains("readyState > 2"))
        }
        XCTAssertTrue(BrowserMediaControl.seekJavaScript(to: 10, playingOnly: true).contains(filter))
        XCTAssertFalse(BrowserMediaControl.seekJavaScript(to: 10).contains(filter))
    }

    func testExplicitPauseOnlyTargetsPlayingMedia() {
        let script = BrowserMediaControl.javaScript(for: .pause)

        XCTAssertTrue(script.contains("!item.paused"))
        XCTAssertTrue(script.contains("active.pause()"))
        XCTAssertFalse(script.contains("active.play()"))
    }

    func testRecognizesTrackNavigationResults() {
        XCTAssertTrue(BrowserMediaControl.didPerformAction(fromAppleScriptOutput: "next"))
        XCTAssertTrue(BrowserMediaControl.didPerformAction(fromAppleScriptOutput: "previous"))
        XCTAssertTrue(BrowserMediaControl.didPerformAction(fromAppleScriptOutput: "skip-backward-15"))
        XCTAssertTrue(BrowserMediaControl.didPerformAction(fromAppleScriptOutput: "skip-forward-15"))
        XCTAssertFalse(BrowserMediaControl.didPerformAction(fromAppleScriptOutput: "no-media"))
    }

    func testBrowserMediaControlBuildsFifteenSecondSeekScripts() {
        let backward = BrowserMediaControl.javaScript(for: .skipBackward15)
        let forward = BrowserMediaControl.javaScript(for: .skipForward15)

        XCTAssertTrue(backward.contains("currentTime - 15"))
        XCTAssertTrue(backward.contains("Math.max(0"))
        XCTAssertTrue(forward.contains("currentTime + 15"))
        XCTAssertTrue(forward.contains("Math.min(active.duration"))
    }

    func testBrowserMediaControlBuildsAbsoluteSeekScript() {
        let script = BrowserMediaControl.seekJavaScript(to: 123.5)

        XCTAssertTrue(script.contains("active.currentTime = Math.min(active.duration, 123.5)"))
        XCTAssertTrue(script.contains("return 'seek'"))
        XCTAssertEqual(BrowserMediaControl.seekJavaScript(to: -.infinity), "(() => 'no-media')();")
    }
}
