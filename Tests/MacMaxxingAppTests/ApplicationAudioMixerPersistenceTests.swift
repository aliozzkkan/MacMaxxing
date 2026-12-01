import XCTest
@testable import MacMaxxingApp

final class ApplicationAudioMixerPersistenceTests: XCTestCase {
    private func makeStore() throws -> AppAudioLevelStore {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "ApplicationAudioMixerPersistenceTests.\(UUID().uuidString)"))
        return AppAudioLevelStore(defaults: FeatureDefaults(featureID: "app-audio", defaults: defaults))
    }

    func testSaveLoadRoundTrip() throws {
        let store = try makeStore()
        store.save(0.4, for: "com.spotify.client")
        store.save(1.5, for: "com.apple.Music")
        XCTAssertEqual(store.level(for: "com.spotify.client"), 0.4, accuracy: 0.0001)
        XCTAssertEqual(store.level(for: "com.apple.Music"), 1.5, accuracy: 0.0001)
        XCTAssertEqual(store.levels.count, 2)
    }

    func testUnknownBundleDefaultsToOne() throws {
        let store = try makeStore()
        XCTAssertEqual(store.level(for: "com.example.unknown"), 1.0)
    }

    func testSavingOneForgetsAndResetClearsAll() throws {
        let store = try makeStore()
        store.save(0.5, for: "a")
        store.save(1.0, for: "a")
        XCTAssertNil(store.levels["a"])
        store.save(1.8, for: "b")
        store.resetAll()
        XCTAssertTrue(store.levels.isEmpty)
    }

    func testSavedLevelIsClampedToMaximum() throws {
        let store = try makeStore()
        store.save(5, for: "loud")
        XCTAssertEqual(store.level(for: "loud"), 2.0)
        store.save(-1, for: "quiet")
        XCTAssertEqual(store.level(for: "quiet"), 0.0)
    }

    func testClampAndSnap() {
        XCTAssertEqual(MixerGain.clamp(3), 2)
        XCTAssertEqual(MixerGain.clamp(-0.5), 0)
        XCTAssertEqual(MixerGain.clamp(.nan), 1)
        XCTAssertEqual(MixerGain.snap(1.02), 1)
        XCTAssertEqual(MixerGain.snap(0.98), 1)
        XCTAssertEqual(MixerGain.snap(1.2), 1.2)
        XCTAssertFalse(MixerGain.isBoosted(1))
        XCTAssertTrue(MixerGain.isBoosted(1.5))
    }

    func testGainMathClampsBoostedSamples() {
        var samples: [Float] = [0.25, -0.25, 0.6, -0.9, 0]
        samples.withUnsafeMutableBufferPointer { MixerGain.apply(to: $0.baseAddress!, count: $0.count, gain: 2) }
        XCTAssertEqual(samples, [0.5, -0.5, 1.0, -1.0, 0])
    }

    func testGainBelowOneDoesNotClampOrBoost() {
        var samples: [Float] = [0.8, -0.8]
        samples.withUnsafeMutableBufferPointer { MixerGain.apply(to: $0.baseAddress!, count: $0.count, gain: 0.5) }
        XCTAssertEqual(samples, [0.4, -0.4])
    }
}
