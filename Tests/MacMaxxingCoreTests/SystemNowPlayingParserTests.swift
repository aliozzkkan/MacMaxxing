import XCTest
@testable import MacMaxxingCore

final class SystemNowPlayingParserTests: LocalizedTestCase {
    func testBuildsSnapshotFromSystemNowPlayingInfo() {
        let snapshot = SystemNowPlayingParser.snapshot(
            info: [
                "kMRMediaRemoteNowPlayingInfoTitle": "Everything In Its Right Place",
                "kMRMediaRemoteNowPlayingInfoArtist": "Radiohead",
                "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1
            ],
            appName: "VLC"
        )

        XCTAssertEqual(snapshot, NowPlayingSnapshot(
            state: .playing,
            title: "Everything In Its Right Place",
            artist: "Radiohead",
            appName: "VLC"
        ))
    }

    func testMarksSnapshotPausedWhenPlaybackRateIsZero() {
        let snapshot = SystemNowPlayingParser.snapshot(
            info: [
                "kMRMediaRemoteNowPlayingInfoTitle": "A Movie",
                "kMRMediaRemoteNowPlayingInfoPlaybackRate": 0
            ],
            appName: nil
        )

        XCTAssertEqual(snapshot?.state, .paused)
        XCTAssertEqual(snapshot?.title, "A Movie")
    }

    func testIncludesArtworkAlbumAndPlaybackProgressWhenAvailable() {
        let artwork = Data([0x01, 0x02, 0x03])
        let snapshot = SystemNowPlayingParser.snapshot(
            info: [
                "kMRMediaRemoteNowPlayingInfoTitle": "Good Day",
                "kMRMediaRemoteNowPlayingInfoArtist": "Forrest Frank",
                "kMRMediaRemoteNowPlayingInfoAlbum": "CHILD OF GOD",
                "kMRMediaRemoteNowPlayingInfoArtworkData": artwork,
                "kMRMediaRemoteNowPlayingInfoElapsedTime": 11.5,
                "kMRMediaRemoteNowPlayingInfoDuration": 171.0,
                "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1
            ],
            appName: "Music"
        )

        XCTAssertEqual(snapshot?.albumTitle, "CHILD OF GOD")
        XCTAssertEqual(snapshot?.artworkData, artwork)
        XCTAssertEqual(snapshot?.elapsedTime, 11.5)
        XCTAssertEqual(snapshot?.duration, 171.0)
    }

    func testRejectsInvalidPlaybackTimes() {
        let snapshot = SystemNowPlayingParser.snapshot(
            info: [
                "kMRMediaRemoteNowPlayingInfoTitle": "A Movie",
                "kMRMediaRemoteNowPlayingInfoElapsedTime": -4,
                "kMRMediaRemoteNowPlayingInfoDuration": 0
            ],
            appName: nil
        )

        XCTAssertNil(snapshot?.elapsedTime)
        XCTAssertNil(snapshot?.duration)
    }

    func testIgnoresEmptySystemNowPlayingInfo() {
        let snapshot = SystemNowPlayingParser.snapshot(
            info: [
                "kMRMediaRemoteNowPlayingInfoTitle": "   ",
                "kMRMediaRemoteNowPlayingInfoArtist": ""
            ],
            appName: nil
        )

        XCTAssertNil(snapshot)
    }

    func testKeepsMetadataLimitedBrowserPlaybackForFallbackEnrichment() {
        let snapshot = SystemNowPlayingParser.snapshot(
            info: [
                "kMRMediaRemoteNowPlayingInfoTitle": "",
                "kMRMediaRemoteNowPlayingInfoArtist": "",
                "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1,
                "kMRMediaRemoteNowPlayingInfoElapsedTime": 2336.1,
                "kMRMediaRemoteNowPlayingInfoDuration": 3792.4
            ],
            appName: "Microsoft Edge"
        )

        XCTAssertEqual(snapshot?.state, .playing)
        XCTAssertEqual(snapshot?.appName, "Microsoft Edge")
        XCTAssertNil(snapshot?.title)
        XCTAssertEqual(snapshot?.duration, 3792.4)
    }

    func testRejectsMetadataLimitedPayloadWhenSourceAppIsUnknown() {
        XCTAssertNil(SystemNowPlayingParser.snapshot(
            info: [
                "kMRMediaRemoteNowPlayingInfoPlaybackRate": 1,
                "kMRMediaRemoteNowPlayingInfoDuration": 100
            ],
            appName: nil
        ))
    }

    func testDoesNotClaimMediaIsPlayingWhenSystemOmitsPlaybackRate() {
        let snapshot = SystemNowPlayingParser.snapshot(
            info: ["kMRMediaRemoteNowPlayingInfoTitle": "A Movie"],
            appName: "Google Chrome"
        )

        XCTAssertEqual(snapshot?.state, .unknown)
    }
}
