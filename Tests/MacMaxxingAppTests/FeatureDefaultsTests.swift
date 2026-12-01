import XCTest
@testable import MacMaxxingApp

final class FeatureDefaultsTests: LocalizedTestCase {
    private struct Sample: Codable, Equatable { var name: String; var count: Int }

    private func makeDefaults() throws -> InMemoryTestDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "FeatureDefaultsTests.\(UUID().uuidString)"))
    }

    func testKeysAreNamespacedPerFeature() throws {
        let raw = try makeDefaults()
        let a = FeatureDefaults(featureID: "snap", defaults: raw)
        let b = FeatureDefaults(featureID: "ring", defaults: raw)
        a.set(true, for: "flag")
        XCTAssertEqual(raw.object(forKey: "feature.snap.flag") as? Bool, true)
        XCTAssertTrue(a.bool("flag", default: false))
        XCTAssertFalse(b.bool("flag", default: false))
    }

    func testFallbacksApplyOnlyWhenUnset() throws {
        let store = FeatureDefaults(featureID: "t", defaults: try makeDefaults())
        XCTAssertTrue(store.bool("x", default: true))
        XCTAssertEqual(store.double("d", default: 2.5), 2.5)
        XCTAssertEqual(store.integer("i", default: 7), 7)
        XCTAssertNil(store.string("s"))
        store.set(false, for: "x")
        store.set(0.0, for: "d")
        store.set(0, for: "i")
        XCTAssertFalse(store.bool("x", default: true))
        XCTAssertEqual(store.double("d", default: 2.5), 0)
        XCTAssertEqual(store.integer("i", default: 7), 0)
    }

    func testStringAndCodableRoundTrip() throws {
        let store = FeatureDefaults(featureID: "t", defaults: try makeDefaults())
        store.set("hello", for: "s")
        XCTAssertEqual(store.string("s"), "hello")
        store.set(nil as String?, for: "s")
        XCTAssertNil(store.string("s"))
        let sample = Sample(name: "a", count: 3)
        store.setValue(sample, for: "v")
        XCTAssertEqual(store.value("v", as: Sample.self), sample)
        store.setValue(nil as Sample?, for: "v")
        XCTAssertNil(store.value("v", as: Sample.self))
    }
}
