import XCTest
@testable import MacMaxxingApp
import MacMaxxingCore

final class AudioLevelMonitorTests: XCTestCase {
    private func sine(_ hz: Double, amplitude: Float = 0.5, rate: Double = 48_000, count: Int = 1024) -> [Float] {
        (0..<count).map { amplitude * Float(sin(2 * .pi * hz * Double($0) / rate)) }
    }

    func testSilenceGivesZeroLevels() {
        let levels = AudioBandAnalyzer().bandLevels(samples: [Float](repeating: 0, count: 1024), sampleRate: 48_000)
        XCTAssertEqual(levels, [0, 0, 0, 0, 0])
    }

    func testSineEnergyLandsInExpectedBand() {
        let analyzer = AudioBandAnalyzer()
        let cases: [(Double, Int)] = [(80, 0), (300, 1), (1_000, 2), (4_000, 3), (10_000, 4)]
        for (hz, band) in cases {
            let levels = analyzer.bandLevels(samples: sine(hz), sampleRate: 48_000)
            XCTAssertEqual(levels.firstIndex(of: levels.max()!), band, "\(hz) Hz → \(levels)")
            XCTAssertGreaterThan(levels[band], 0.5, "\(hz) Hz")
        }
    }

    func testShortBufferIsSafe() {
        XCTAssertEqual(AudioBandAnalyzer().bandLevels(samples: [1, 2, 3], sampleRate: 48_000), [0, 0, 0, 0, 0])
    }

    func testSmoothingAttacksFasterThanItDecays() {
        let rise = AudioLevelSmoother.smooth(previous: [0], target: [1], dt: 0.04)[0]
        let fall = AudioLevelSmoother.smooth(previous: [1], target: [0], dt: 0.04)[0]
        XCTAssertGreaterThan(rise, 1 - fall)
        XCTAssertLessThan(rise, 1)
        XCTAssertGreaterThan(fall, 0)
        var value: [Float] = [0]
        for _ in 0..<200 { value = AudioLevelSmoother.smooth(previous: value, target: [0.6], dt: 0.04) }
        XCTAssertEqual(value[0], 0.6, accuracy: 0.001)
    }

    func testFallbackSelection() {
        let live: [Float] = [0.1, 0.2, 0.3, 0.4, 0.5]
        XCTAssertEqual(AudioLevelFallback.usableLevels(live, silentFor: 0), live)
        XCTAssertNil(AudioLevelFallback.usableLevels(nil, silentFor: 0))
        XCTAssertNil(AudioLevelFallback.usableLevels(live, silentFor: 10), "uzun tam sessizlik izin yok sayılır")
        XCTAssertNil(AudioLevelFallback.usableLevels([0.1], silentFor: 0))
        XCTAssertEqual(AudioLevelFallback.barHeight(live: nil, index: 1, canned: 0.7), 0.7)
        XCTAssertEqual(AudioLevelFallback.barHeight(live: live, index: 4, canned: 0.7), 0.12 + 0.88 * 0.5, accuracy: 1e-6)
        XCTAssertTrue(AudioLevelFallback.shouldAttemptStart(enabled: true, running: false, lastFailure: nil, now: 100))
        XCTAssertFalse(AudioLevelFallback.shouldAttemptStart(enabled: false, running: false, lastFailure: nil, now: 100))
        XCTAssertFalse(AudioLevelFallback.shouldAttemptStart(enabled: true, running: true, lastFailure: nil, now: 100))
        XCTAssertFalse(AudioLevelFallback.shouldAttemptStart(enabled: true, running: false, lastFailure: 90, now: 100))
        XCTAssertTrue(AudioLevelFallback.shouldAttemptStart(enabled: true, running: false, lastFailure: 50, now: 100))
        XCTAssertTrue(AudioLevelFallback.shouldStopIdle(lastPull: 10, now: 12))
        XCTAssertFalse(AudioLevelFallback.shouldStopIdle(lastPull: 10, now: 11))
    }

    func testAudioReactivePreferenceDefaultsOffAndUpdates() {
        XCTAssertFalse(NotchExtrasPreferences.default.audioReactiveWaveform)
        let on = NotchExtrasPreferences.default.updating(audioReactiveWaveform: true)
        XCTAssertTrue(on.audioReactiveWaveform)
        XCTAssertFalse(on.updating(systemHUDEnabled: true).audioReactiveWaveform == false)
    }
}
