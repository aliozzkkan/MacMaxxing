import CoreGraphics
import Foundation
@testable import MacMaxxingApp
import XCTest

final class IslandHideRulesTests: XCTestCase {
    private let main = IslandHideScreen(id: "main", bounds: CGRect(x: 0, y: 0, width: 1710, height: 1112), menuBarHeight: 34)
    private let side = IslandHideScreen(id: "side", bounds: CGRect(x: 1710, y: 0, width: 2560, height: 1440), menuBarHeight: 24)
    private let menuBar = IslandHideWindowSample(
        ownerPID: 1, ownerName: "Window Server", layer: 24, bounds: CGRect(x: 0, y: 0, width: 1710, height: 34))

    private func window(pid: Int32 = 100, _ bounds: CGRect, layer: Int = 0, alpha: Double = 1) -> IslandHideWindowSample {
        IslandHideWindowSample(ownerPID: pid, ownerName: "App", layer: layer, bounds: bounds, alpha: alpha)
    }

    private func hidden(
        _ prefs: IslandHidePreferences, bundle: String? = "com.example.app", pid: Int32 = 100,
        windows: [IslandHideWindowSample], screens: [IslandHideScreen]? = nil
    ) -> Set<String> {
        IslandHideDecision.hiddenScreenIDs(
            preferences: prefs, frontmost: IslandHideFrontmost(bundleID: bundle, pid: pid),
            windows: windows, screens: screens ?? [main, side], ownPID: 999)
    }

    func testDefaultsAreOffAndHideNothing() {
        XCTAssertEqual(IslandHidePreferences(), IslandHidePreferences(hidesInFullscreen: false, hiddenAppBundleIDs: []))
        XCTAssertFalse(IslandHidePreferences().isActive)
        XCTAssertTrue(hidden(IslandHidePreferences(), windows: [window(main.bounds)]).isEmpty)
    }

    func testFullscreenWindowHidesOnlyItsOwnScreen() {
        let prefs = IslandHidePreferences(hidesInFullscreen: true)
        XCTAssertEqual(hidden(prefs, windows: [window(side.bounds)]), ["side"])
        XCTAssertEqual(hidden(prefs, windows: [window(main.bounds)]), ["main"])
    }

    func testMaximizedWindowBelowVisibleMenuBarIsNotFullscreen() {
        let prefs = IslandHidePreferences(hidesInFullscreen: true)
        let maximized = window(CGRect(x: 0, y: 34, width: 1710, height: 1078))
        XCTAssertTrue(hidden(prefs, windows: [menuBar, maximized]).isEmpty)
    }

    func testNotchedFullscreenBelowCameraWithHiddenMenuBarCounts() {
        let prefs = IslandHidePreferences(hidesInFullscreen: true)
        let belowNotch = window(CGRect(x: 0, y: 34, width: 1710, height: 1078))
        XCTAssertEqual(hidden(prefs, windows: [belowNotch], screens: [main]), ["main"], "Menü çubuğu penceresi yoksa")
    }

    func testOtherAppsWindowsAndOverlaysAreIgnored() {
        let prefs = IslandHidePreferences(hidesInFullscreen: true)
        XCTAssertTrue(hidden(prefs, windows: [window(pid: 7, main.bounds)]).isEmpty)
        XCTAssertTrue(hidden(prefs, windows: [window(main.bounds, layer: 25)]).isEmpty)
        XCTAssertTrue(hidden(prefs, windows: [window(main.bounds, alpha: 0)]).isEmpty)
        XCTAssertTrue(hidden(prefs, windows: [window(CGRect(x: 100, y: 100, width: 800, height: 600))]).isEmpty)
    }

    func testToleranceAllowsSubPointDifferences() {
        let prefs = IslandHidePreferences(hidesInFullscreen: true)
        XCTAssertEqual(hidden(prefs, windows: [window(main.bounds.insetBy(dx: 0.4, dy: 0.4))]), ["main"])
        XCTAssertTrue(hidden(prefs, windows: [window(main.bounds.insetBy(dx: 6, dy: 6))]).isEmpty)
    }

    func testAppListHidesOnAllScreensCaseInsensitively() {
        let prefs = IslandHidePreferences(hiddenAppBundleIDs: ["COM.Example.App"])
        XCTAssertEqual(hidden(prefs, windows: []), ["main", "side"])
        XCTAssertTrue(hidden(prefs, bundle: "com.other", windows: []).isEmpty)
        XCTAssertTrue(hidden(prefs, bundle: nil, windows: []).isEmpty)
    }

    func testOwnAppInFrontNeverHides() {
        let prefs = IslandHidePreferences(hidesInFullscreen: true, hiddenAppBundleIDs: ["com.example.app"])
        let result = IslandHideDecision.hiddenScreenIDs(
            preferences: prefs, frontmost: IslandHideFrontmost(bundleID: "com.example.app", pid: 999),
            windows: [window(pid: 999, main.bounds)], screens: [main], ownPID: 999)
        XCTAssertTrue(result.isEmpty)
        XCTAssertTrue(IslandHideDecision.hiddenScreenIDs(
            preferences: prefs, frontmost: nil, windows: [], screens: [main], ownPID: 999).isEmpty)
    }

    func testAppListWinsWithoutNeedingWindows() {
        let prefs = IslandHidePreferences(hidesInFullscreen: false, hiddenAppBundleIDs: ["com.example.app"])
        XCTAssertEqual(hidden(prefs, windows: []), ["main", "side"])
    }

    @MainActor
    func testPreferencesRoundTripAndSanitizing() {
        let defaults = InMemoryTestDefaults(suiteName: "MacMaxxingHide-\(UUID().uuidString)")!
        XCTAssertFalse(IslandHidePreferences.load(from: defaults).isActive)
        IslandHidePreferences(hidesInFullscreen: true, hiddenAppBundleIDs: [" a.b ", "A.B", "", "c.d"]).save(to: defaults)
        let loaded = IslandHidePreferences.load(from: defaults)
        XCTAssertTrue(loaded.hidesInFullscreen)
        XCTAssertEqual(loaded.hiddenAppBundleIDs, ["a.b", "c.d"])
        IslandHidePreferences().save(to: defaults)
        XCTAssertNil(defaults.object(forKey: IslandHidePreferences.appsKey))
        XCTAssertEqual(IslandHidePreferences.sanitized((0..<80).map { "id\($0)" }).count, IslandHidePreferences.maximumApps)
    }
}
