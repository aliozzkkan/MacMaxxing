import XCTest
@testable import MacMaxxingCore

final class ProductivityPoliciesTests: XCTestCase {
    func testLinkCleaningPreservesMeaningfulQueryAndFragment() {
        XCTAssertEqual(TrackingLinkCleaner.clean("https://example.com/p?id=42&utm_source=news&fbclid=abc#details"), "https://example.com/p?id=42#details")
        XCTAssertNil(TrackingLinkCleaner.clean("https://example.com/p?signature=abc&utm_source=news"))
        XCTAssertNil(TrackingLinkCleaner.clean("https://example.com/p?X-Amz-Credential=abc&utm_source=news"))
        XCTAssertNil(TrackingLinkCleaner.clean("Some text https://example.com/?utm_source=x"))
        XCTAssertNil(TrackingLinkCleaner.clean("file:///tmp/test?utm_source=x"))
        XCTAssertNil(TrackingLinkCleaner.clean("https://example.com/?q=hello"))
    }
    func testAwakeConditionsUseSelectedAppsAndAnyEnabledCondition() {
        var p = WidgetPreferences()
        XCTAssertFalse(ProductivityPreferences.matchesAwake(p, onPower: true, externalDisplay: true, runningApps: ["com.example.Editor"]))
        p.textOptions[ProductivityPreferences.awakeApps] = "com.example.Editor"
        XCTAssertFalse(ProductivityPreferences.matchesAwake(p, onPower: true, externalDisplay: true, runningApps: ["com.example.Other"]))
        XCTAssertTrue(ProductivityPreferences.matchesAwake(p, onPower: false, externalDisplay: false, runningApps: ["com.example.Editor"]))
        p.booleanOptions[ProductivityPreferences.awakePower] = true
        XCTAssertTrue(ProductivityPreferences.matchesAwake(p, onPower: true, externalDisplay: false, runningApps: []))
    }
    func testAutomationDoesNotOwnOrStopManualSession() {
        var state = AwakeAutomationState()
        state.manualStart()
        XCTAssertEqual(state.evaluate(matches: true, sessionActive: true, safeToStart: true), .none)
        XCTAssertEqual(state.evaluate(matches: false, sessionActive: true, safeToStart: true), .none)
    }
    func testManualStopStaysStoppedUntilConditionsDisappear() {
        var state = AwakeAutomationState()
        XCTAssertEqual(state.evaluate(matches: true, sessionActive: false, safeToStart: true), .start)
        state.startedAutomatically(success: true)
        state.stopped()
        XCTAssertEqual(state.evaluate(matches: true, sessionActive: false, safeToStart: true), .none)
        XCTAssertEqual(state.evaluate(matches: false, sessionActive: false, safeToStart: true), .none)
        XCTAssertEqual(state.evaluate(matches: true, sessionActive: false, safeToStart: true), .start)
    }
    func testAutomationStopsOnConditionLossAndProtectsBattery() {
        var state = AwakeAutomationState()
        XCTAssertEqual(state.evaluate(matches: true, sessionActive: false, safeToStart: false), .none)
        state.startedAutomatically(success: true)
        XCTAssertEqual(state.evaluate(matches: true, sessionActive: true, safeToStart: false), .stop)
        XCTAssertEqual(state.evaluate(matches: false, sessionActive: true, safeToStart: true), .stop)
    }
    func testFailedActivationDoesNotRetryEveryTick() {
        var state = AwakeAutomationState(); state.startedAutomatically(success: false)
        XCTAssertEqual(state.evaluate(matches: true, sessionActive: false, safeToStart: true), .none)
    }
    func testAppSelectionSurvivesSanitizationBeyond256Characters() {
        var p = WidgetPreferences()
        let ids = (0..<20).map { "com.example.application.long.name.\($0)" }
        p.textOptions[ProductivityPreferences.awakeApps] = ids.joined(separator: ",")
        let result = WidgetPreferences.sanitized(p)
        XCTAssertEqual(ProductivityPreferences.appIDs(result.text(ProductivityPreferences.awakeApps, default: "")), Set(ids))
    }
}
