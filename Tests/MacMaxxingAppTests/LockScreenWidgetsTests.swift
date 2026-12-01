import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class LockScreenWidgetsTests: LocalizedTestCase {
    private func fullSnapshot() -> LockScreenWidgetSnapshot {
        LockScreenWidgetSnapshot(
            awake: .init(isActive: true, endsAt: nil),
            focus: FocusStatus(isActive: true, name: "Çalışma"),
            battery: .init(percent: 64, isCharging: true, isConnected: true),
            weather: .init(temperature: 21, symbol: "sun.max", condition: "Açık"),
            nextEvent: .init(title: "Toplantı", start: Date(timeIntervalSince1970: 1_800_000_000), isAllDay: false),
            timer: .init(phase: .focus, isRunning: true, endsAt: Date(timeIntervalSince1970: 1_800_000_900), progress: 0.4),
            isOnline: true,
            bluetooth: .init(name: "AirPods", percent: 55)
        )
    }

    // MARK: Ayarlar

    func testDefaultEnabledSetAndSanitizing() {
        XCTAssertEqual(NotchExtrasPreferences.default.lockScreenWidgets, [.nowPlaying, .battery, .focus, .awake, .nextEvent])
        XCTAssertEqual(LockScreenWidgetKind.enabledKinds(stored: nil), LockScreenWidgetKind.defaultEnabled)
        XCTAssertEqual(LockScreenWidgetKind.enabledKinds(stored: ["weather", "bilinmeyen", "weather", "timer"]), [.weather, .timer])
        XCTAssertEqual(LockScreenWidgetKind.enabledKinds(stored: []), [])
        let preferences = NotchExtrasPreferences(lockScreenWidgets: [.focus, .focus, .battery])
        XCTAssertEqual(preferences.lockScreenWidgets, [.focus, .battery])
        XCTAssertEqual(LockScreenWidgetKind.orderedForSettings(enabled: [.timer, .awake]).prefix(2), [.timer, .awake])
        XCTAssertEqual(Set(LockScreenWidgetKind.orderedForSettings(enabled: [.timer])), Set(LockScreenWidgetKind.allCases))
    }

    @MainActor
    func testWidgetListPersistsInStoredOrder() {
        let suiteName = "MacMaxxingAppTests.LockScreenWidgets.\(UUID().uuidString)"
        guard let defaults = InMemoryTestDefaults(suiteName: suiteName) else {
            return XCTFail("İzole UserDefaults oluşturulamadı")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = SettingsStore(defaults: defaults)
        // Eski kayıt (anahtar yok) varsayılanı verir.
        XCTAssertEqual(store.load().dashboardAppearance.notchExtras.lockScreenWidgets, LockScreenWidgetKind.defaultEnabled)

        let chosen: [LockScreenWidgetKind] = [.weather, .nowPlaying, .timer]
        let base = DashboardAppearance.default
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardAppearance: DashboardAppearance(
                backgroundColor: base.backgroundColor,
                widgetColor: base.widgetColor,
                buttonColor: base.buttonColor,
                borderColor: base.borderColor,
                usesDarkOverlay: base.usesDarkOverlay,
                notchExtras: base.notchExtras.updating(lockScreenWidgets: chosen)
            )
        )
        store.save(settings)
        XCTAssertEqual(defaults.stringArray(forKey: "lockScreenWidgets"), ["weather", "nowPlaying", "timer"])
        XCTAssertEqual(store.load().dashboardAppearance.notchExtras.lockScreenWidgets, chosen)
    }

    // MARK: Çipler

    func testChipsSkipKindsWithoutData() {
        let snapshot = LockScreenWidgetSnapshot(awake: .init(isActive: false, endsAt: nil), battery: .init(percent: 80, isCharging: false, isConnected: false))
        let chips = LockScreenWidgetLayout.chips(
            for: snapshot, enabled: [.nowPlaying, .battery, .focus, .weather, .awake, .nextEvent, .timer, .connectivity, .bluetoothBattery]
        )
        XCTAssertEqual(chips.map(\.kind), [.battery, .awake])
        XCTAssertTrue(LockScreenWidgetLayout.chips(for: LockScreenWidgetSnapshot(), enabled: LockScreenWidgetKind.allCases).isEmpty)
        XCTAssertTrue(LockScreenWidgetLayout.chips(for: fullSnapshot(), enabled: []).isEmpty)
    }

    func testChipOrderFollowsStoredList() {
        let snapshot = fullSnapshot()
        let first = LockScreenWidgetLayout.chips(for: snapshot, enabled: [.nowPlaying, .battery, .focus, .awake]).map(\.kind)
        XCTAssertEqual(first, [.battery, .focus, .awake])
        let reversed = LockScreenWidgetLayout.chips(for: snapshot, enabled: [.awake, .focus, .battery]).map(\.kind)
        XCTAssertEqual(reversed, [.awake, .focus, .battery])
        // Çalan parça çip değildir; en çok altı çip çizilir.
        let all = LockScreenWidgetLayout.chips(for: snapshot, enabled: LockScreenWidgetKind.allCases)
        XCTAssertFalse(all.contains { $0.kind == .nowPlaying })
        XCTAssertEqual(all.count, LockScreenWidgetLayout.maxChips)
    }

    func testChipValuesAndTints() throws {
        let snapshot = fullSnapshot()
        let chips = LockScreenWidgetLayout.chips(
            for: snapshot, enabled: [.battery, .weather, .connectivity, .bluetoothBattery],
            locale: Locale(identifier: "en_US")
        )
        let battery = try XCTUnwrap(chips.first { $0.kind == .battery })
        XCTAssertEqual(battery.value, "64%")
        XCTAssertEqual(battery.tint, .good)
        XCTAssertEqual(try XCTUnwrap(battery.progress), 0.64, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(chips.first { $0.kind == .weather }).value, "21°")
        XCTAssertEqual(try XCTUnwrap(chips.first { $0.kind == .bluetoothBattery }).title, "AirPods")
        let low = LockScreenWidgetSnapshot(battery: .init(percent: 8, isCharging: false, isConnected: false))
        XCTAssertEqual(LockScreenWidgetLayout.chips(for: low, enabled: [.battery]).first?.tint, .critical)
        let offline = LockScreenWidgetSnapshot(isOnline: false)
        XCTAssertEqual(LockScreenWidgetLayout.chips(for: offline, enabled: [.connectivity]).first?.tint, .critical)
    }

    func testRowsSplitIntoAtMostTwoRows() {
        let chips = LockScreenWidgetLayout.chips(for: fullSnapshot(), enabled: LockScreenWidgetKind.allCases)
        XCTAssertEqual(LockScreenWidgetLayout.rows(for: Array(chips.prefix(3))).map(\.count), [3])
        XCTAssertEqual(LockScreenWidgetLayout.rows(for: Array(chips.prefix(4))).map(\.count), [2, 2])
        XCTAssertEqual(LockScreenWidgetLayout.rows(for: Array(chips.prefix(5))).map(\.count), [3, 2])
        XCTAssertEqual(LockScreenWidgetLayout.rows(for: chips).map(\.count), [3, 3])
        XCTAssertTrue(LockScreenWidgetLayout.rows(for: []).isEmpty)
    }

    // MARK: Boyut

    func testContentSizeGrowsWithRows() {
        let player = FloatingPlayerSize.player.contentSize
        let playerOnly = LockScreenPlayerRootView.contentSize(showsPlayer: true, chipCount: 0)
        let oneRow = LockScreenPlayerRootView.contentSize(showsPlayer: true, chipCount: 3)
        let twoRows = LockScreenPlayerRootView.contentSize(showsPlayer: true, chipCount: 4)
        XCTAssertEqual(playerOnly, player)
        XCTAssertGreaterThan(oneRow.height, playerOnly.height)
        XCTAssertGreaterThan(twoRows.height, oneRow.height)
        XCTAssertEqual(twoRows.height - oneRow.height, LockScreenWidgetRow.rowHeight + LockScreenPlayerRootView.gap)
        // Müzik yokken yalnızca çip satırları.
        let chipsOnly = LockScreenPlayerRootView.contentSize(showsPlayer: false, chipCount: 2)
        XCTAssertEqual(chipsOnly.height, LockScreenWidgetRow.rowHeight)
        XCTAssertEqual(chipsOnly.width, player.width)
        XCTAssertEqual(LockScreenPlayerRootView.contentSize(showsPlayer: false, chipCount: 0).height, 0)
    }

    // MARK: Sağlayıcı

    @MainActor
    func testProviderReadsNothingUntilStartedAndOnlyEnabledKinds() async {
        var awakeReads = 0
        var powerReads = 0
        var sources = LockScreenWidgetSources()
        sources.awake = { awakeReads += 1; return .init(isActive: true, endsAt: nil) }
        sources.power = { powerReads += 1; return PowerMetrics(adapterWatts: nil, incomingWatts: nil, systemLoadWatts: nil, batteryWatts: nil, batteryPercent: 50, isCharging: false, isConnected: false) }
        let provider = LockScreenWidgetProvider(sources: sources, readTimeout: 0.5)
        provider.setEnabledKinds([.awake])
        await provider.refresh()
        XCTAssertEqual(awakeReads, 0, "kilit açıkken okuma yapılmaz")

        provider.start()
        await provider.refresh()
        XCTAssertGreaterThan(awakeReads, 0)
        XCTAssertEqual(powerReads, 0, "kapalı tür okunmaz")
        XCTAssertEqual(provider.snapshot.awake?.isActive, true)

        provider.stop()
        XCTAssertEqual(provider.snapshot, LockScreenWidgetSnapshot())
        let before = awakeReads
        await provider.refresh()
        XCTAssertEqual(awakeReads, before)
    }

    @MainActor
    func testProviderTimesOutSlowSources() async {
        var sources = LockScreenWidgetSources()
        sources.isOnline = {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            return true
        }
        let provider = LockScreenWidgetProvider(sources: sources, readTimeout: 0.2)
        provider.setEnabledKinds([.connectivity])
        provider.start()
        let started = Date()
        await provider.refresh()
        XCTAssertLessThan(Date().timeIntervalSince(started), 2)
        XCTAssertNil(provider.snapshot.isOnline)
        provider.stop()
    }

    // MARK: Çizim

    @MainActor
    func testRowDrawsInDarkAndLightPanelThemes() throws {
        let chips = LockScreenWidgetLayout.chips(for: fullSnapshot(), enabled: [.battery, .focus, .awake])
        let size = NSSize(width: 320, height: LockScreenWidgetRow.rowHeight)
        for (name, appearance) in [("koyu", NSAppearance.Name.darkAqua), ("açık", NSAppearance.Name.aqua)] {
            let bitmap = try renderTestBitmap(
                AnyView(LockScreenWidgetRow(chips: chips)),
                size: size, appearance: NSAppearance(named: appearance), settleSeconds: 0.2
            )
            var drawn = 0
            for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                    if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { drawn += 1 }
                }
            }
            XCTAssertGreaterThan(drawn, 500, "\(name) panel teması çizim yapmalı")
        }
    }

    @MainActor
    func testChipOnlyPanelRendersWithoutPlayer() throws {
        let chips = LockScreenWidgetLayout.chips(for: fullSnapshot(), enabled: LockScreenWidgetKind.allCases)
        let widgets = LockScreenWidgetModel()
        widgets.update(chips: chips, showsPlayer: false)
        let size = LockScreenPlayerRootView.contentSize(showsPlayer: false, chipCount: chips.count)
        let bitmap = try renderTestBitmap(
            AnyView(LockScreenPlayerRootView(
                model: NowPlayingSurfaceModel(size: .player), widgets: widgets,
                actions: NowPlayingSurfaceActions(), isInteractive: false
            )),
            size: NSSize(width: size.width, height: size.height),
            appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
        )
        XCTAssertEqual(bitmap.pixelsHigh, Int(size.height * 2))
        var drawnTop = 0
        for y in stride(from: 0, to: Int(LockScreenWidgetRow.rowHeight * 2), by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { drawnTop += 1 }
            }
        }
        XCTAssertGreaterThan(drawnTop, 500, "oynatıcı olmadan da ilk satır çizilir")
    }
}
