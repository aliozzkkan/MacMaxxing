import XCTest
@testable import MacMaxxingApp

final class SystemMediaControlServiceTests: LocalizedTestCase {
    func testRecognizesAppsWithAbsoluteTimelineControl() {
        XCTAssertEqual(
            SystemMediaControlService.scriptableTimelineBundleIdentifier(preferredAppName: "Apple Music"),
            "com.apple.Music"
        )
        XCTAssertEqual(
            SystemMediaControlService.scriptableTimelineBundleIdentifier(preferredAppName: "Spotify"),
            "com.spotify.client"
        )
        XCTAssertNil(SystemMediaControlService.scriptableTimelineBundleIdentifier(preferredAppName: "Safari"))
    }

    func testSeekCommandsPreferTheActiveBrowserTimeline() {
        XCTAssertEqual(
            SystemMediaControlService.preferredBrowserForTimelineControl(
                command: .skipBackward15,
                preferredAppName: "Microsoft Edge",
                browserControlsEnabled: true
            ),
            "Microsoft Edge"
        )
        XCTAssertEqual(
            SystemMediaControlService.preferredBrowserForTimelineControl(
                command: .skipForward15,
                preferredAppName: "Safari",
                browserControlsEnabled: true
            ),
            "Safari"
        )
    }

    func testNonSeekCommandsStillUseTheNormalMediaControlRoute() {
        XCTAssertNil(
            SystemMediaControlService.preferredBrowserForTimelineControl(
                command: .next,
                preferredAppName: "Microsoft Edge",
                browserControlsEnabled: true
            )
        )
    }

    func testBrowserTimelineIsNotPreferredWhenBrowserControlsAreDisabled() {
        XCTAssertNil(
            SystemMediaControlService.preferredBrowserForTimelineControl(
                command: .skipForward15,
                preferredAppName: "Google Chrome",
                browserControlsEnabled: false
            )
        )
    }

    func testSeekCommandsUseExpectedTimelineOffsets() {
        XCTAssertEqual(SystemMediaControlService.seekOffset(for: .skipBackward15), -15)
        XCTAssertEqual(SystemMediaControlService.seekOffset(for: .skipForward15), 15)
        XCTAssertNil(SystemMediaControlService.seekOffset(for: .playPause))
    }

    func testMusicAndSpotifySeekUseTheirOwnPlayerTimelines() {
        XCTAssertEqual(
            SystemMediaControlService.preferredScriptableTimelineBundleIdentifier(
                command: .skipForward15,
                preferredAppName: "Music"
            ),
            "com.apple.Music"
        )
        XCTAssertEqual(
            SystemMediaControlService.preferredScriptableTimelineBundleIdentifier(
                command: .skipBackward15,
                preferredAppName: "Apple Music"
            ),
            "com.apple.Music"
        )
        XCTAssertEqual(
            SystemMediaControlService.preferredScriptableTimelineBundleIdentifier(
                command: .skipForward15,
                preferredAppName: "Müzik"
            ),
            "com.apple.Music"
        )
        XCTAssertEqual(
            SystemMediaControlService.preferredScriptableTimelineBundleIdentifier(
                command: .skipBackward15,
                preferredAppName: "Spotify"
            ),
            "com.spotify.client"
        )
        XCTAssertNil(
            SystemMediaControlService.preferredScriptableTimelineBundleIdentifier(
                command: .playPause,
                preferredAppName: "Music"
            )
        )
    }
}
