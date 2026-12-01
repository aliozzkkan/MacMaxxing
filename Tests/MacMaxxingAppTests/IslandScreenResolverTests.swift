import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Hedef ekran çözümleyicisi, sentezlenmiş çentik ölçüleri ve ekran tercihleri.
final class IslandScreenResolverTests: LocalizedTestCase {
    private let builtIn = IslandDisplayInfo(
        id: "BUILTIN", name: "Yerleşik", isBuiltIn: true, hasNotch: true, frame: CGRect(x: 0, y: 0, width: 1512, height: 982)
    )
    private let external = IslandDisplayInfo(
        id: "EXT", name: "Harici", isBuiltIn: false, hasNotch: false, frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440)
    )
    private let second = IslandDisplayInfo(
        id: "EXT2", name: "İkinci", isBuiltIn: false, hasNotch: false, frame: CGRect(x: 4072, y: 0, width: 1920, height: 1080)
    )

    private func resolve(
        _ displays: [IslandDisplayInfo], pointer: CGPoint = .zero, main: String? = nil,
        target: IslandTargetScreen = .activeWindow, hidden: Set<String> = [], explicit: String? = nil
    ) -> String? {
        IslandScreenResolver.resolve(
            displays: displays, pointer: pointer, mainID: main, target: target, hidden: hidden, explicit: explicit
        )
    }

    // MARK: Çözümleyici tablosu

    func testSingleDisplayAlwaysWins() {
        for target in [IslandTargetScreen.activeWindow, .pointer, .builtIn, .display("YOK")] {
            XCTAssertEqual(resolve([external], target: target), "EXT")
        }
        XCTAssertNil(resolve([]))
    }

    func testActiveWindowFollowsMainScreen() {
        XCTAssertEqual(resolve([builtIn, external], main: "EXT"), "EXT")
        XCTAssertEqual(resolve([builtIn, external], main: "BUILTIN"), "BUILTIN")
    }

    func testPointerTargetFollowsPointer() {
        XCTAssertEqual(resolve([builtIn, external], pointer: CGPoint(x: 2000, y: 500), main: "BUILTIN", target: .pointer), "EXT")
        XCTAssertEqual(resolve([builtIn, external], pointer: CGPoint(x: 10, y: 10), main: "EXT", target: .pointer), "BUILTIN")
    }

    func testBuiltInTargetIgnoresMainAndPointer() {
        XCTAssertEqual(resolve([external, builtIn], pointer: CGPoint(x: 2000, y: 5), main: "EXT", target: .builtIn), "BUILTIN")
    }

    func testBuiltInTargetFallsBackToMainWhenNoBuiltInDisplay() {
        XCTAssertEqual(resolve([external, second], main: "EXT2", target: .builtIn), "EXT2")
    }

    func testSpecificDisplayTarget() {
        XCTAssertEqual(resolve([builtIn, external, second], main: "BUILTIN", target: .display("EXT2")), "EXT2")
    }

    func testUnpluggedSpecificDisplayFallsBackToMain() {
        XCTAssertEqual(resolve([builtIn, external], main: "EXT", target: .display("GONE")), "EXT")
        XCTAssertEqual(resolve([builtIn, external], main: nil, target: .display("GONE")), "BUILTIN")
    }

    func testHiddenTargetFallsBackToNextAllowedDisplay() {
        XCTAssertEqual(resolve([builtIn, external], main: "BUILTIN", target: .display("EXT"), hidden: ["EXT"]), "BUILTIN")
        XCTAssertEqual(resolve([builtIn, external, second], main: "EXT", target: .activeWindow, hidden: ["EXT"]), "BUILTIN")
        XCTAssertEqual(resolve([external, second], main: "EXT", target: .activeWindow, hidden: ["EXT"]), "EXT2")
    }

    func testAllHiddenFallsBackToBuiltInThenPrimary() {
        XCTAssertEqual(resolve([external, builtIn], main: "EXT", hidden: ["EXT", "BUILTIN"]), "BUILTIN")
        XCTAssertEqual(resolve([external, second], main: "EXT2", hidden: ["EXT", "EXT2"]), "EXT")
    }

    func testExplicitGestureKeepsItsScreenUnlessHidden() {
        XCTAssertEqual(resolve([builtIn, external], main: "BUILTIN", target: .builtIn, explicit: "EXT"), "EXT")
        XCTAssertEqual(resolve([builtIn, external], main: "BUILTIN", target: .builtIn, hidden: ["EXT"], explicit: "EXT"), "BUILTIN")
    }

    func testLastVisibleDisplayCannotBeHidden() {
        XCTAssertTrue(IslandScreenResolver.canHide("EXT", among: [builtIn, external], hidden: []))
        XCTAssertFalse(IslandScreenResolver.canHide("EXT", among: [builtIn, external], hidden: ["BUILTIN"]))
        XCTAssertTrue(IslandScreenResolver.canHide("EXT", among: [builtIn, external], hidden: ["EXT"]), "Zaten gizliyse geri alınabilir")
    }

    // MARK: Çentik ölçüleri

    func testRealNotchUsesMeasuredWidthAndSafeArea() throws {
        let notch = try XCTUnwrap(IslandScreenResolver.notchMetrics(
            safeAreaTop: 32, screenWidth: 1512, leftAreaWidth: 660, rightAreaWidth: 660, menuBarHeight: 37, style: .island
        ))
        XCTAssertEqual(notch, IslandNotchMetrics(width: 192, height: 32, isVirtual: false))
    }

    func testRealNotchIgnoresStyleAndFallsBackOnImplausibleMeasure() throws {
        let notch = try XCTUnwrap(IslandScreenResolver.notchMetrics(
            safeAreaTop: 32, screenWidth: 1512, leftAreaWidth: nil, rightAreaWidth: nil, menuBarHeight: 37, style: .notch
        ))
        XCTAssertEqual(notch.width, LiveActivityLayout.fallbackNotchWidth)
        XCTAssertFalse(notch.isVirtual)
    }

    func testNotchlessIslandStyleHasNoNotch() {
        XCTAssertNil(IslandScreenResolver.notchMetrics(
            safeAreaTop: 0, screenWidth: 2560, leftAreaWidth: nil, rightAreaWidth: nil, menuBarHeight: 24, style: .island
        ))
    }

    func testNotchlessNotchStyleSynthesizesMenuBarSizedNotch() throws {
        let notch = try XCTUnwrap(IslandScreenResolver.notchMetrics(
            safeAreaTop: 0, screenWidth: 2560, leftAreaWidth: nil, rightAreaWidth: nil, menuBarHeight: 30, style: .notch
        ))
        XCTAssertEqual(notch, IslandNotchMetrics(width: 190, height: 30, isVirtual: true))
        let hiddenMenuBar = IslandScreenResolver.notchMetrics(
            safeAreaTop: 0, screenWidth: 2560, leftAreaWidth: nil, rightAreaWidth: nil, menuBarHeight: 0, style: .notch
        )
        XCTAssertEqual(hiddenMenuBar?.height, IslandScreenResolver.minimumMenuBarHeight)
    }

    func testLiveActivityLayoutRoutesThroughTheSingleNotchDecision() {
        let real = LiveActivityLayout.metrics(safeAreaTop: 32, screenWidth: 1512, leftAreaWidth: 660, rightAreaWidth: 660)
        XCTAssertTrue(real.hasNotch)
        XCTAssertEqual(real.notchWidth, 192)
        XCTAssertEqual(real.height, 32 + LiveActivityLayout.pillExtraHeight)

        let island = LiveActivityLayout.metrics(safeAreaTop: 0, screenWidth: 2560, leftAreaWidth: nil, rightAreaWidth: nil)
        XCTAssertFalse(island.hasNotch)
        XCTAssertEqual(island.notchWidth, LiveActivityLayout.notchlessGap)

        let virtual = LiveActivityLayout.metrics(
            safeAreaTop: 0, screenWidth: 2560, leftAreaWidth: nil, rightAreaWidth: nil, menuBarHeight: 30, style: .notch
        )
        XCTAssertTrue(virtual.hasNotch, "Sanal çentik gerçek çentik gibi ekranın üstüne yapışır")
        XCTAssertEqual(virtual.notchWidth, 190)
        XCTAssertEqual(virtual.notchHeight, 30)
        let frame = LiveActivityLayout.frame(
            on: CGRect(x: 0, y: 0, width: 2560, height: 1440), visibleFrame: CGRect(x: 0, y: 0, width: 2560, height: 1410),
            metrics: virtual
        )
        XCTAssertEqual(frame.maxY, 1440, "Ekranın en üst kenarına bitişik")
    }

    func testSystemHUDLayoutGrowsFromSynthesizedNotch() {
        let size = SystemHUDLayout.notchSize(notchWidth: 190, notchHeight: 30)
        XCTAssertGreaterThan(size.width, 190)
        XCTAssertGreaterThanOrEqual(size.height, 30)
    }

    // MARK: Tercihler

    private func makePreferences() throws -> IslandScreenPreferences {
        IslandScreenPreferences(
            defaults: try XCTUnwrap(InMemoryTestDefaults(suiteName: "IslandScreenPreferencesTests.\(UUID().uuidString)")),
            notifies: false
        )
    }

    func testDefaultsAreActiveWindowIslandStyleAndVisible() throws {
        let preferences = try makePreferences()
        XCTAssertEqual(preferences.target, .activeWindow)
        XCTAssertTrue(preferences.displaySettings.isEmpty)
        XCTAssertEqual(preferences.settings(for: "X"), IslandDisplaySettings())
        XCTAssertTrue(preferences.hiddenIDs.isEmpty)
    }

    func testTargetRoundTrip() throws {
        let preferences = try makePreferences()
        for target in [IslandTargetScreen.pointer, .builtIn, .display("ABC-123"), .activeWindow] {
            preferences.target = target
            XCTAssertEqual(preferences.target, target)
        }
        XCTAssertEqual(IslandTargetScreen(storageValue: "display:"), .activeWindow)
        XCTAssertEqual(IslandTargetScreen(storageValue: "bozuk"), .activeWindow)
    }

    func testPerDisplaySettingsRoundTripAndStayKeyedByUUID() throws {
        let preferences = try makePreferences()
        preferences.setHidden(true, for: "EXT")
        preferences.setStyle(.notch, for: "EXT")
        preferences.setStyle(.notch, for: "EXT2")
        XCTAssertEqual(preferences.settings(for: "EXT"), IslandDisplaySettings(hidden: true, style: .notch))
        XCTAssertEqual(preferences.settings(for: "EXT2"), IslandDisplaySettings(hidden: false, style: .notch))
        XCTAssertEqual(preferences.hiddenIDs, ["EXT"])
        preferences.setHidden(false, for: "EXT")
        XCTAssertEqual(preferences.settings(for: "EXT").style, .notch)
    }

    func testSettingsOfDisconnectedDisplaysAreKept() throws {
        let preferences = try makePreferences()
        preferences.setStyle(.notch, for: "UNPLUGGED")
        preferences.setHidden(true, for: "UNPLUGGED")
        // Başka bir ekran değişince, bağlı olmayan ekranın ayarı budanmaz.
        preferences.setStyle(.notch, for: "OTHER")
        XCTAssertEqual(preferences.settings(for: "UNPLUGGED"), IslandDisplaySettings(hidden: true, style: .notch))
        XCTAssertEqual(Set(preferences.displaySettings.keys), ["UNPLUGGED", "OTHER"])
    }

    func testDefaultValuesAreNotStored() throws {
        let preferences = try makePreferences()
        preferences.setStyle(.notch, for: "A")
        preferences.setStyle(.island, for: "A")
        XCTAssertTrue(preferences.displaySettings.isEmpty)
        XCTAssertNil(preferences.defaults.data(forKey: IslandScreenPreferences.displaysKey))
    }

    func testChangeNotificationIsPostedWhenEnabled() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "IslandScreenPreferencesTests.\(UUID().uuidString)"))
        let preferences = IslandScreenPreferences(defaults: defaults)
        let posted = expectation(forNotification: IslandScreenPreferences.didChange, object: nil)
        preferences.target = .pointer
        wait(for: [posted], timeout: 1)
    }
}
