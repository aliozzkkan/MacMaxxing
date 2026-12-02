import Foundation
@testable import MacMaxxingApp
import XCTest

@MainActor
private final class FakeContextSource: ContextConditionSource {
    var state = ContextConditionState()
    var onChange: (() -> Void)?
    private(set) var startedSignals: ContextSignals?
    private(set) var stopCount = 0
    func start(watching signals: ContextSignals) { startedSignals = signals }
    func stop() { stopCount += 1; startedSignals = nil }
    func change(_ mutate: (inout ContextConditionState) -> Void) { mutate(&state); onChange?() }
}

@MainActor
final class ContextProfileEngineTests: XCTestCase {
    private var defaults: InMemoryTestDefaults!
    private var source: FakeContextSource!
    private var engine: ContextProfileEngine!
    private var store: ContextProfileStore!

    override func setUp() async throws {
        defaults = InMemoryTestDefaults(suiteName: "MacMaxxingContext-\(UUID().uuidString)")!
        source = FakeContextSource()
        store = ContextProfileStore(defaults: defaults)
        engine = ContextProfileEngine(defaults: defaults, source: source, notify: false, debounce: .milliseconds(10))
    }

    private func enable(_ rules: [ContextProfileRule]) {
        store.isEnabled = true
        store.rules = rules
        engine.configurationDidChange()
    }

    // MARK: Değerlendirici

    func testConditionMatching() {
        var state = ContextConditionState()
        XCTAssertFalse(ContextCondition.onBattery.isSatisfied(by: state))
        state.onBattery = true
        XCTAssertTrue(ContextCondition.onBattery.isSatisfied(by: state))
        state.focus = FocusStatus(isActive: true, name: "Çalışma")
        XCTAssertTrue(ContextCondition.focusActive(name: nil).isSatisfied(by: state))
        XCTAssertTrue(ContextCondition.focusActive(name: "çalışma").isSatisfied(by: state))
        XCTAssertFalse(ContextCondition.focusActive(name: "Uyku").isSatisfied(by: state))
        state.focus = nil
        XCTAssertFalse(ContextCondition.focusActive(name: nil).isSatisfied(by: state), "Okunamayan Odak eşleşmez")
        state.frontmostBundleID = "com.apple.Safari"
        XCTAssertTrue(ContextCondition.frontmostApp(bundleIDs: ["COM.apple.safari"]).isSatisfied(by: state))
        XCTAssertFalse(ContextCondition.frontmostApp(bundleIDs: []).isSatisfied(by: state))
    }

    func testFirstEnabledMatchWinsInOrder() {
        var state = ContextConditionState()
        state.onBattery = true
        state.lowPowerMode = true
        let battery = ContextProfileRule(condition: .onBattery, presetID: "a")
        let lowPower = ContextProfileRule(condition: .lowPowerMode, presetID: "b")
        XCTAssertEqual(ContextProfileEvaluator.firstMatch([lowPower, battery], state: state)?.id, lowPower.id)
        var disabled = lowPower
        disabled.isEnabled = false
        XCTAssertEqual(ContextProfileEvaluator.firstMatch([disabled, battery], state: state)?.id, battery.id)
        XCTAssertEqual(ContextProfileEvaluator.requiredSignals([disabled, battery]), .power)
    }

    // MARK: Motor

    func testAppliesPresetThenRevertsToBaseWhenConditionEnds() {
        defaults.set("1A2B3C", forKey: "dashboardBackgroundColor")
        enable([ContextProfileRule(condition: .onBattery, presetID: BuiltInAppearancePresets.highContrastID)])
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "1A2B3C", "Koşul yokken değişmez")
        XCTAssertEqual(source.startedSignals, .power)

        source.state.onBattery = true
        engine.reevaluate()
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "000000")
        XCTAssertEqual(defaults.string(forKey: "interfaceTextSize"), "large")
        XCTAssertNotNil(store.activeState)

        source.state.onBattery = false
        engine.reevaluate()
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "1A2B3C")
        XCTAssertNil(defaults.object(forKey: "interfaceTextSize"), "Temelde kayıtlı olmayan anahtar kaldırılır")
        XCTAssertNil(store.activeState)
    }

    func testNoChangeRuleBlocksLowerPriorityRule() {
        enable([
            ContextProfileRule(condition: .frontmostApp(bundleIDs: ["us.zoom.xos"]), presetID: nil),
            ContextProfileRule(condition: .onBattery, presetID: BuiltInAppearancePresets.minimalID)
        ])
        source.state.onBattery = true
        source.state.frontmostBundleID = "us.zoom.xos"
        engine.reevaluate()
        XCTAssertNil(store.activeState)
        source.state.frontmostBundleID = "com.apple.finder"
        engine.reevaluate()
        XCTAssertNotNil(store.activeState)
    }

    func testSwitchingBetweenRulesRestoresBaseBeforeNextProfile() {
        defaults.set("1A2B3C", forKey: "dashboardBackgroundColor")
        let battery = ContextProfileRule(condition: .onBattery, presetID: BuiltInAppearancePresets.highContrastID)
        let display = ContextProfileRule(condition: .externalDisplayConnected, presetID: BuiltInAppearancePresets.clearGlassID)
        enable([battery, display])
        source.state.onBattery = true
        engine.reevaluate()
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "000000")
        source.state.onBattery = false
        source.state.externalDisplayConnected = true
        engine.reevaluate()
        // Yüksek kontrastın yazdığı değerler geri alındı; berrak cam temel görünümün üzerine uygulandı.
        XCTAssertEqual(defaults.string(forKey: "liquidGlassMaterial"), "clear")
        XCTAssertEqual(defaults.string(forKey: "interfaceTextSize"), "normal", "Yüksek kontrastın büyük yazısı kalmamalı")
        XCTAssertEqual(store.activeState?.ruleID, display.id)
        XCTAssertNil(store.activeState?.base["interfaceTextSize"], "Temel, ara profilden değil gerçek görünümden alınır")
        XCTAssertEqual(store.activeState?.base["dashboardBackgroundColor"], .string("1A2B3C"))
        source.state.externalDisplayConnected = false
        engine.reevaluate()
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "1A2B3C")
        XCTAssertNil(defaults.object(forKey: "liquidGlassMaterial"))
        XCTAssertNil(defaults.object(forKey: "interfaceTextSize"))
    }

    func testUserChangesWhileProfileActiveAreKeptOnRevert() {
        defaults.set("1A2B3C", forKey: "dashboardBackgroundColor")
        enable([ContextProfileRule(condition: .onBattery, presetID: BuiltInAppearancePresets.highContrastID)])
        source.state.onBattery = true
        engine.reevaluate()
        defaults.set("FF0000", forKey: "dashboardBackgroundColor") // kullanıcı profil sırasında değiştirdi
        source.state.onBattery = false
        engine.reevaluate()
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "FF0000")
        XCTAssertNil(defaults.object(forKey: "interfaceTextSize"))
    }

    func testDisablingMasterSwitchRevertsAndStopsSource() {
        enable([ContextProfileRule(condition: .onBattery, presetID: BuiltInAppearancePresets.highContrastID)])
        source.state.onBattery = true
        engine.reevaluate()
        XCTAssertNotNil(store.activeState)
        store.isEnabled = false
        engine.configurationDidChange()
        XCTAssertNil(store.activeState)
        XCTAssertNil(defaults.object(forKey: "interfaceTextSize"))
        XCTAssertNil(source.startedSignals)
        XCTAssertFalse(engine.isRunning)
    }

    func testDeletedPresetFallsBackToBase() {
        enable([ContextProfileRule(condition: .onBattery, presetID: "silinmis-set")])
        source.state.onBattery = true
        engine.reevaluate()
        XCTAssertNil(store.activeState)
    }

    func testRecoversStoredActiveStateAfterRelaunch() {
        defaults.set("1A2B3C", forKey: "dashboardBackgroundColor")
        enable([ContextProfileRule(condition: .onBattery, presetID: BuiltInAppearancePresets.highContrastID)])
        source.state.onBattery = true
        engine.reevaluate()
        // Yeniden başlatma: yeni motor, koşul artık yok.
        let freshSource = FakeContextSource()
        let relaunched = ContextProfileEngine(defaults: defaults, source: freshSource, notify: false)
        relaunched.configurationDidChange()
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "1A2B3C")
        XCTAssertNil(store.activeState)
    }

    func testSourceSignalsAreLimitedToEnabledRules() {
        var focus = ContextProfileRule(condition: .focusActive(name: nil), presetID: "x")
        focus.isEnabled = false
        enable([focus, ContextProfileRule(condition: .lowPowerMode, presetID: "x")])
        XCTAssertEqual(source.startedSignals, .lowPower)
        enable([])
        XCTAssertNil(source.startedSignals)
    }

    func testSourceChangeIsDebouncedAndReevaluates() async throws {
        enable([ContextProfileRule(condition: .onBattery, presetID: BuiltInAppearancePresets.highContrastID)])
        source.change { $0.onBattery = true }
        source.change { $0.onBattery = true }
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertNotNil(store.activeState)
    }

    func testCorruptRuleDoesNotDropTheRest() {
        let good = ContextProfileRule(condition: .lowPowerMode, presetID: nil)
        let goodData = try! JSONEncoder().encode(good)
        var json = "[" + String(decoding: goodData, as: UTF8.self) + ",{\"broken\":true}]"
        defaults.set(Data(json.utf8), forKey: ContextProfileStore.rulesKey)
        json = ""
        XCTAssertEqual(store.rules.map(\.id), [good.id])
    }
}
