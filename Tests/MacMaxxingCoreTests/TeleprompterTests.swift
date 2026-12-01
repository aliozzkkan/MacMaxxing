import XCTest
@testable import MacMaxxingCore

final class TeleprompterTests: LocalizedTestCase {
    func testConfigurationClampsPersistedValuesAndRejectsNonFiniteNumbers() {
        XCTAssertEqual(TeleprompterConfiguration.sanitizedSpeed(-10), 12)
        XCTAssertEqual(TeleprompterConfiguration.sanitizedSpeed(500), 90)
        XCTAssertEqual(TeleprompterConfiguration.sanitizedSpeed(.nan), 34)
        XCTAssertEqual(TeleprompterConfiguration.sanitizedFontSize(.infinity), 24)
        XCTAssertEqual(TeleprompterConfiguration.sanitizedOpacity(-1), 0.25)
        XCTAssertEqual(TeleprompterConfiguration.sanitizedOpacity(2), 0.92)
        XCTAssertEqual(TeleprompterConfiguration.sanitizedWindowWidth(100), 320)
        XCTAssertEqual(TeleprompterConfiguration.sanitizedWindowHeight(1_000), 600)
    }

    func testPlaybackModeRequirementsAreExplicit() {
        XCTAssertFalse(TeleprompterPlaybackMode.classic.requiresMicrophone)
        XCTAssertTrue(TeleprompterPlaybackMode.voiceActivated.requiresMicrophone)
        XCTAssertTrue(TeleprompterPlaybackMode.wordTracking.requiresSpeechRecognition)
    }

    func testExternalDisplayMirrorScales() {
        XCTAssertEqual(TeleprompterExternalDisplayMode.normal.horizontalScale, 1)
        XCTAssertEqual(TeleprompterExternalDisplayMode.mirrorHorizontal.horizontalScale, -1)
        XCTAssertEqual(TeleprompterExternalDisplayMode.mirrorVertical.verticalScale, -1)
        XCTAssertEqual(TeleprompterExternalDisplayMode.mirrorBoth.verticalScale, -1)
    }

    func testScrollUsesElapsedTimeAndStopsExactlyAtTheEnd() {
        var state = TeleprompterScrollState()

        XCTAssertFalse(state.advance(elapsedSeconds: 0.5, pointsPerSecond: 40, maximumOffset: 100))
        XCTAssertEqual(state.offset, 20, accuracy: 0.0001)
        XCTAssertTrue(state.advance(elapsedSeconds: 3, pointsPerSecond: 40, maximumOffset: 100))
        XCTAssertEqual(state.offset, 100, accuracy: 0.0001)
    }

    func testScrollCanSynchronizeAfterManualScrollingAndRestart() {
        var state = TeleprompterScrollState(offset: 10)

        state.synchronize(to: 72, maximumOffset: 100)
        XCTAssertEqual(state.offset, 72)
        state.synchronize(to: 500, maximumOffset: 100)
        XCTAssertEqual(state.offset, 100)
        state.restart()
        XCTAssertEqual(state.offset, 0)
    }
}
