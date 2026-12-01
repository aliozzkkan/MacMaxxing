import Foundation
import XCTest
@testable import MacMaxxingApp
@testable import MacMaxxingCore

final class MediaRemoteAdapterClientTests: LocalizedTestCase {
    func testParsesCompleteAdapterPayload() {
        let artwork = Data([0x01, 0x02, 0x03])
        let json = """
        {
          "bundleIdentifier": "com.google.Chrome.helper",
          "parentApplicationBundleIdentifier": "com.google.Chrome",
          "playing": true,
          "title": "A Video",
          "artist": "An Artist",
          "album": "An Album",
          "duration": 240.5,
          "elapsedTime": 20,
          "elapsedTimeNow": 22.25,
          "playbackRate": 1,
          "artworkData": "\(artwork.base64EncodedString())"
        }
        """

        let snapshot = MediaRemoteAdapterClient.snapshot(from: json) { bundleID in
            XCTAssertEqual(bundleID, "com.google.Chrome")
            return "Google Chrome"
        }

        XCTAssertEqual(snapshot?.state, .playing)
        XCTAssertEqual(snapshot?.title, "A Video")
        XCTAssertEqual(snapshot?.artist, "An Artist")
        XCTAssertEqual(snapshot?.albumTitle, "An Album")
        XCTAssertEqual(snapshot?.appName, "Google Chrome")
        XCTAssertEqual(snapshot?.duration, 240.5)
        XCTAssertEqual(snapshot?.elapsedTime, 22.25)
        XCTAssertEqual(snapshot?.artworkData, artwork)
    }

    func testPausedPayloadProducesPlayButtonState() {
        let json = """
        {"bundleIdentifier":"com.spotify.client","playing":false,"title":"Track","artist":"Artist"}
        """

        let snapshot = MediaRemoteAdapterClient.snapshot(from: json) { _ in "Spotify" }

        XCTAssertEqual(snapshot?.state, .paused)
        XCTAssertEqual(snapshot?.appName, "Spotify")
    }

    func testRejectsNullMalformedAndMetadataFreePayloads() {
        XCTAssertNil(MediaRemoteAdapterClient.snapshot(from: "null"))
        XCTAssertNil(MediaRemoteAdapterClient.snapshot(from: "not-json"))
        XCTAssertNil(MediaRemoteAdapterClient.snapshot(from: "{\"playing\":true}"))
    }

    func testFindsPackagedRuntimeFromExplicitRoot() {
        let root = "/tmp/MacMaxxingAdapterFixture"
        let expected = Set([
            "\(root)/Frameworks/MediaRemoteAdapter.framework/MediaRemoteAdapter",
            "\(root)/Resources/MediaRemoteAdapter/mediaremote-adapter.pl",
            "\(root)/Resources/MediaRemoteAdapter/MediaRemoteAdapterTestClient"
        ])

        let paths = MediaRemoteAdapterClient.runtimePaths(
            environment: ["MACMAXXING_MEDIAREMOTE_ADAPTER_ROOT": root],
            fileExists: { expected.contains($0) }
        )

        XCTAssertEqual(paths?.framework.path, "\(root)/Frameworks/MediaRemoteAdapter.framework")
        XCTAssertEqual(paths?.script.path, "\(root)/Resources/MediaRemoteAdapter/mediaremote-adapter.pl")
        XCTAssertEqual(paths?.testClient.path, "\(root)/Resources/MediaRemoteAdapter/MediaRemoteAdapterTestClient")
    }

    func testSeekTargetMovesFifteenSecondsAndClampsToTimelineBounds() {
        XCTAssertEqual(
            MediaRemoteAdapterClient.seekTarget(elapsedTime: 40, duration: 100, offset: -15),
            25
        )
        XCTAssertEqual(
            MediaRemoteAdapterClient.seekTarget(elapsedTime: 8, duration: 100, offset: -15),
            0
        )
        XCTAssertEqual(
            MediaRemoteAdapterClient.seekTarget(elapsedTime: 94, duration: 100, offset: 15),
            100
        )
    }
}
