import SwiftUI
import XCTest
@testable import MacMaxxingApp

@MainActor
private final class StubFeature: AppFeature {
    let id: String
    let title = "Stub"
    let summary = "Stub"
    let symbol = "star"
    let category = FeatureCategory.productivity
    let defaultEnabled: Bool
    var starts = 0
    var stops = 0
    var commandIDs: [String]
    var provider: (any PaletteQueryProvider)?

    init(id: String, defaultEnabled: Bool, commandIDs: [String] = []) {
        self.id = id
        self.defaultEnabled = defaultEnabled
        self.commandIDs = commandIDs
    }

    func start(context: FeatureContext) { starts += 1 }
    func stop() { stops += 1 }
    func paletteCommands() -> [PaletteCommand] {
        commandIDs.map { PaletteCommand(id: $0, title: $0, subtitle: "", symbol: "star", action: {}) }
    }
    var paletteProvider: (any PaletteQueryProvider)? { provider }
}

@MainActor
private final class StubProvider: PaletteQueryProvider {
    func results(for query: String) async -> [PaletteCommand] { [] }
}

@MainActor
final class FeatureCenterTests: LocalizedTestCase {
    private func makeDefaults() throws -> InMemoryTestDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "FeatureCenterTests.\(UUID().uuidString)"))
    }

    func testDefaultEnabledAppliesUntilUserChooses() throws {
        let defaults = try makeDefaults()
        let on = StubFeature(id: "on", defaultEnabled: true)
        let off = StubFeature(id: "off", defaultEnabled: false)
        let center = FeatureCenter(features: [on, off], defaults: defaults)
        XCTAssertTrue(center.isEnabled("on"))
        XCTAssertFalse(center.isEnabled("off"))
        center.setEnabled("on", false)
        center.setEnabled("off", true)
        XCTAssertFalse(center.isEnabled("on"))
        XCTAssertTrue(center.isEnabled("off"))
        XCTAssertEqual(defaults.object(forKey: "feature.on.enabled") as? Bool, false)
        let reloaded = FeatureCenter(features: [on, off], defaults: defaults)
        XCTAssertFalse(reloaded.isEnabled("on"))
        XCTAssertTrue(reloaded.isEnabled("off"))
        XCTAssertFalse(reloaded.isEnabled("unknown"))
    }

    func testStartsEnabledFeaturesExactlyOnce() throws {
        let defaults = try makeDefaults()
        let on = StubFeature(id: "on", defaultEnabled: true)
        let off = StubFeature(id: "off", defaultEnabled: false)
        let center = FeatureCenter(features: [on, off], defaults: defaults)
        let context = FeatureContext.testing(defaults: defaults)
        center.start(context: context)
        center.start(context: context)
        XCTAssertEqual(on.starts, 1)
        XCTAssertEqual(off.starts, 0)
        center.setEnabled("on", true)
        XCTAssertEqual(on.starts, 1)
    }

    func testToggleStartsAndStopsOnceEach() throws {
        let defaults = try makeDefaults()
        let feature = StubFeature(id: "tool", defaultEnabled: false)
        let center = FeatureCenter(features: [feature], defaults: defaults)
        center.setEnabled("tool", true)
        XCTAssertEqual(feature.starts, 0, "no context yet, so nothing runs")
        center.start(context: .testing(defaults: defaults))
        XCTAssertEqual(feature.starts, 1)
        center.setEnabled("tool", false)
        center.setEnabled("tool", false)
        XCTAssertEqual(feature.stops, 1)
        center.setEnabled("tool", true)
        XCTAssertEqual(feature.starts, 2)
        center.stopAll()
        center.stopAll()
        XCTAssertEqual(feature.stops, 2)
    }

    func testDisabledFeaturesContributeNoPaletteEntries() throws {
        let defaults = try makeDefaults()
        let on = StubFeature(id: "on", defaultEnabled: true, commandIDs: ["a", "b"])
        let off = StubFeature(id: "off", defaultEnabled: false, commandIDs: ["c"])
        on.provider = StubProvider()
        off.provider = StubProvider()
        let center = FeatureCenter(features: [on, off], defaults: defaults)
        XCTAssertEqual(center.paletteCommands().map(\.id), ["a", "b"])
        XCTAssertEqual(center.paletteProviders.count, 1)
        center.setEnabled("off", true)
        XCTAssertEqual(center.paletteCommands().map(\.id), ["a", "b", "c"])
        XCTAssertEqual(center.paletteProviders.count, 2)
    }

    func testRegistryStartsEmptyAndDefaultsAreInert() {
        let feature = StubFeature(id: "x", defaultEnabled: false)
        XCTAssertTrue(feature.requirements.isEmpty)
        XCTAssertNil(feature.settingsContent())
    }
}
