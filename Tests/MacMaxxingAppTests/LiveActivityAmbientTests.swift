import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Yan bilgiler: kulakçık eşlemesi, dakika hizası, gizli kulakçıklar, gerçek aktivite önceliği, kapsam ve çizim.
@MainActor
final class LiveActivityAmbientTests: LocalizedTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private let locale = Locale(identifier: "tr_TR")
    /// 2026-11-05 10:00:23 UTC
    private var now: Date { Date(timeIntervalSince1970: 1_793_872_823) }

    private func event(_ title: String, in seconds: TimeInterval) -> CalendarEvent {
        CalendarEvent(title: title, timeRange: "", startDate: now.addingTimeInterval(seconds))
    }

    private func makePreferences() throws -> IslandAmbientPreferences {
        IslandAmbientPreferences(
            defaults: try XCTUnwrap(InMemoryTestDefaults(suiteName: "LiveActivityAmbientTests.\(UUID().uuidString)")),
            notifies: false
        )
    }

    private func activities(
        left: IslandAmbientSlot, right: IslandAmbientSlot,
        events: [CalendarEvent] = [], battery: LiveActivityChargingSource.PowerState? = nil
    ) -> [LiveActivity] {
        LiveActivityAmbientSource.activities(
            left: left, right: right, inputs: .init(now: now, events: events, battery: battery),
            calendar: calendar, locale: locale
        )
    }

    // MARK: Tercihler

    func testPreferenceDefaults() throws {
        let preferences = try makePreferences()
        XCTAssertFalse(preferences.isEnabled, "Kalıcı hap üst tutamacı bastırdığı için varsayılan kapalı")
        XCTAssertEqual(preferences.left, .nextEvent)
        XCTAssertEqual(preferences.right, .clock)
        XCTAssertTrue(preferences.notchlessOnly)
    }

    func testPreferenceRoundTripAndKeys() throws {
        let preferences = try makePreferences()
        preferences.isEnabled = true
        preferences.left = .battery
        preferences.right = .none
        preferences.notchlessOnly = false
        XCTAssertTrue(preferences.isEnabled)
        XCTAssertEqual(preferences.left, .battery)
        XCTAssertEqual(preferences.right, .none)
        XCTAssertFalse(preferences.notchlessOnly)
        XCTAssertEqual(IslandAmbientPreferences.enabledKey, "island.ambient.enabled")
        XCTAssertEqual(IslandAmbientPreferences.leftKey, "island.ambient.left")
        XCTAssertEqual(IslandAmbientPreferences.rightKey, "island.ambient.right")
        XCTAssertEqual(IslandAmbientPreferences.notchlessOnlyKey, "island.ambient.notchlessOnly")
    }

    // MARK: Kulakçık eşlemesi

    func testSlotsMapToLeftPriorityTwoAndRightPriorityOne() {
        let result = activities(left: .clock, right: .date)
        XCTAssertEqual(result.map(\.id), ["ambient.left", "ambient.right"])
        XCTAssertEqual(result.map(\.priority), [2, 1])
        XCTAssertTrue(result.allSatisfy { $0.kind == .ambient && $0.detailLines.isEmpty && $0.expiresAt == nil })
    }

    func testClockAndDateText() throws {
        let result = activities(left: .clock, right: .date)
        XCTAssertEqual(result[0].trailing, .text("10:00"))
        XCTAssertEqual(result[1].trailing, .text("5 Kas"))
    }

    func testNextEventShowsTitleAndCountdown() throws {
        let result = activities(left: .nextEvent, right: .none, events: [event("Tasarım toplantısı", in: 25 * 60 - 20)])
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].trailing, .twoLine("Tasarım toplantısı", "25 dk"))
        XCTAssertTrue(result[0].accessibilityLabel.contains("Tasarım toplantısı"))
    }

    func testCountdownFormatsHours() {
        XCTAssertEqual(LiveActivityAmbientSource.countdownText(from: now, to: now.addingTimeInterval(30)), "1 dk")
        XCTAssertEqual(LiveActivityAmbientSource.countdownText(from: now, to: now.addingTimeInterval(2 * 3600)), "2 sa")
        XCTAssertEqual(LiveActivityAmbientSource.countdownText(from: now, to: now.addingTimeInterval(80 * 60)), "1sa 20dk")
    }

    func testNextEventPicksEarliestUpcomingWithinTwelveHours() {
        let events = [event("Geçmiş", in: -60), event("Uzak", in: 13 * 3600), event("Sonra", in: 7200), event("Yakın", in: 600)]
        XCTAssertEqual(LiveActivityAmbientSource.nextEvent(in: events, now: now)?.title, "Yakın")
    }

    func testBatteryShowsPercentAndSymbol() {
        let result = activities(left: .battery, right: .none, battery: .init(percent: 82, onAC: false))
        XCTAssertEqual(result[0].trailing, .text("%82"))
        XCTAssertEqual(result[0].leading, .symbol("battery.75percent"))
        let charging = activities(left: .battery, right: .none, battery: .init(percent: 50, onAC: true))
        XCTAssertEqual(charging[0].leading, .symbol("battery.100percent.bolt"))
    }

    // MARK: Gizli kulakçıklar

    func testHiddenSlots() {
        XCTAssertTrue(activities(left: .none, right: .none).isEmpty)
        XCTAssertTrue(activities(left: .nextEvent, right: .nextEvent, events: [event("Uzak", in: 13 * 3600)]).isEmpty,
                      "12 saat içinde etkinlik yoksa gizli")
        XCTAssertTrue(activities(left: .battery, right: .battery, battery: nil).isEmpty, "Pilsiz masaüstünde gizli")
        let onlyRight = activities(left: .nextEvent, right: .clock)
        XCTAssertEqual(onlyRight.map(\.id), ["ambient.right"], "Etkinlik yoksa yalnızca sağ kulakçık görünür")
    }

    // MARK: Dakika hizası

    func testNextMinuteBoundaryAlignsToMinuteStart() {
        let boundary = LiveActivityAmbientSource.nextMinuteBoundary(after: now, calendar: calendar)
        XCTAssertEqual(calendar.component(.second, from: boundary), 0)
        XCTAssertEqual(boundary.timeIntervalSince(now), 37, accuracy: 0.001)
        let exact = LiveActivityAmbientSource.nextMinuteBoundary(after: boundary, calendar: calendar)
        XCTAssertEqual(exact.timeIntervalSince(boundary), 60, accuracy: 0.001, "Tam dakika başında bir sonrakine geçer")
    }

    func testOnlyTimeBasedSlotsNeedAMinuteTick() {
        XCTAssertTrue(IslandAmbientSlot.clock.needsMinuteTick)
        XCTAssertTrue(IslandAmbientSlot.date.needsMinuteTick)
        XCTAssertTrue(IslandAmbientSlot.nextEvent.needsMinuteTick)
        XCTAssertFalse(IslandAmbientSlot.battery.needsMinuteTick, "Pil güç kaynağı bildirimleriyle güncellenir")
        XCTAssertFalse(IslandAmbientSlot.none.needsMinuteTick)
    }

    // MARK: Gerçek aktivite önceliği

    private func real(_ id: String, kind: LiveActivityKind = .media, priority: Int = 10) -> LiveActivity {
        LiveActivity(id: id, kind: kind, priority: priority, leading: .symbol("music.note"), trailing: .text("1"), tint: .white, accessibilityLabel: id)
    }

    private func makeCenter(sideBySide: Bool) throws -> LiveActivityCenter {
        let side = LiveActivitySideBySidePreferences(defaults: try XCTUnwrap(InMemoryTestDefaults(suiteName: "LiveActivityAmbientTests.\(UUID().uuidString)")))
        side.isEnabled = sideBySide
        let center = LiveActivityCenter(sideBySide: side)
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: Set(LiveActivityKind.allCases)))
        return center
    }

    func testAmbientFillsBothEarsWhenNothingElseIsShowing() throws {
        let center = try makeCenter(sideBySide: true)
        activities(left: .clock, right: .date).forEach(center.post)
        XCTAssertEqual(center.visiblePair?.primary.id, "ambient.left")
        XCTAssertEqual(center.visiblePair?.secondary?.id, "ambient.right")
    }

    func testRealActivityOutranksAmbient() throws {
        let center = try makeCenter(sideBySide: true)
        activities(left: .clock, right: .date).forEach(center.post)
        center.post(real("media"))
        XCTAssertEqual(center.visiblePair?.primary.id, "media", "Gerçek aktivite sol kulağı alır")
        XCTAssertEqual(center.visiblePair?.secondary?.id, "ambient.left", "Yan bilgi yalnızca boş kalan kulağı doldurur")

        center.post(real("timer", kind: .timers, priority: 10))
        XCTAssertEqual(Set([center.visiblePair?.primary.id, center.visiblePair?.secondary?.id].compactMap { $0 }), ["media", "timer"])

        let single = try makeCenter(sideBySide: false)
        activities(left: .clock, right: .date).forEach(single.post)
        single.post(real("media"))
        XCTAssertEqual(single.visiblePair?.primary.id, "media")
        XCTAssertNil(single.visiblePair?.secondary)
    }

    func testAmbientTapOpensHomeTab() {
        XCTAssertEqual(LiveActivityTapTarget.tab(for: .ambient), .home)
    }

    // MARK: Kapsam anahtarı

    func testScopeSwitch() throws {
        let preferences = try makePreferences()
        XCTAssertFalse(LiveActivityAmbientSource.isInScope(preferences: preferences, targetHasNotch: false), "Kapalıyken hiç görünmez")
        preferences.isEnabled = true
        XCTAssertTrue(LiveActivityAmbientSource.isInScope(preferences: preferences, targetHasNotch: false))
        XCTAssertFalse(LiveActivityAmbientSource.isInScope(preferences: preferences, targetHasNotch: true), "Varsayılan: yalnızca çentiksiz")
        preferences.notchlessOnly = false
        XCTAssertTrue(LiveActivityAmbientSource.isInScope(preferences: preferences, targetHasNotch: true))
    }

    // MARK: Kaynak

    private func makeSource(
        center: LiveActivityCenter, preferences: IslandAmbientPreferences, hasNotch: @escaping @MainActor () -> Bool = { false },
        events: [CalendarEvent] = []
    ) -> LiveActivityAmbientSource {
        let snapshot = CalendarSnapshot(status: .available, events: events)
        let current = now
        return LiveActivityAmbientSource(
            center: center, preferences: preferences, readCalendar: { _ in snapshot },
            readBattery: { .init(percent: 64, onAC: false) }, targetHasNotch: hasNotch,
            now: { current }, calendar: calendar, locale: locale
        )
    }

    func testSourcePostsOnlyWhenEnabledAndEndsWhenDisabled() throws {
        let center = try makeCenter(sideBySide: true)
        let preferences = try makePreferences()
        preferences.left = .clock
        preferences.right = .battery
        let source = makeSource(center: center, preferences: preferences)
        source.start()
        XCTAssertTrue(center.activities.isEmpty, "Kapalıyken hiçbir şey yayımlanmaz")

        preferences.isEnabled = true
        source.refresh()
        XCTAssertEqual(Set(center.activities.keys), ["ambient.left", "ambient.right"])
        XCTAssertEqual(center.activities["ambient.right"]?.trailing, .text("%64"))

        preferences.isEnabled = false
        source.refresh()
        XCTAssertTrue(center.activities.isEmpty)
        source.stop()
    }

    func testSourceRespectsNotchScope() throws {
        let center = try makeCenter(sideBySide: true)
        let preferences = try makePreferences()
        preferences.isEnabled = true
        preferences.left = .clock
        preferences.right = .none
        var hasNotch = true
        let source = makeSource(center: center, preferences: preferences, hasNotch: { hasNotch })
        source.start()
        XCTAssertTrue(center.activities.isEmpty, "Çentikli hedef ekranda varsayılan olarak gizli")
        hasNotch = false
        source.refresh()
        XCTAssertEqual(Set(center.activities.keys), ["ambient.left"])
        source.stop()
        XCTAssertTrue(center.activities.isEmpty, "Durdurunca kulakçıklar bırakılır")
    }

    func testSourceIngestsCalendarForNextEvent() throws {
        let center = try makeCenter(sideBySide: true)
        let preferences = try makePreferences()
        preferences.isEnabled = true
        preferences.left = .nextEvent
        preferences.right = .none
        let source = makeSource(center: center, preferences: preferences)
        source.start()
        XCTAssertNil(center.activities["ambient.left"], "Takvim okunana kadar gizli")
        source.ingest(CalendarSnapshot(status: .available, events: [event("Diş randevusu", in: 3600)]), at: now)
        XCTAssertEqual(center.activities["ambient.left"]?.trailing, .twoLine("Diş randevusu", "1 sa"))
        source.ingest(CalendarSnapshot(status: .available, events: []), at: now)
        XCTAssertNil(center.activities["ambient.left"])
        source.stop()
    }

    // MARK: Tür geçiş uyumu

    func testAmbientKindMetadataAndLegacySelections() {
        XCTAssertEqual(LiveActivityKind.ambient.title, "Yan bilgiler")
        XCTAssertFalse(LiveActivityKind.legacyStoredKinds.contains(.ambient))
        // Eski kayıt (2.0 betası): ambient kayıtta yok ama kapalı sayılmaz.
        let legacy = LiveActivityKind.enabledKinds(storedDisabled: nil, legacyStoredEnabled: ["media", "charging"])
        XCTAssertEqual(legacy?.contains(.ambient), true)
        XCTAssertEqual(legacy?.contains(.devices), false, "Eski kayıtta kapatılan tür kapalı kalır")
        XCTAssertEqual(legacy?.contains(.downloads), true)
        let modern = LiveActivityKind.enabledKinds(storedDisabled: ["media"], legacyStoredEnabled: nil)
        XCTAssertEqual(modern, Set(LiveActivityKind.allCases).subtracting([.media]))
    }

    // MARK: Çizim

    private func brightPixels(_ rep: NSBitmapImageRep, columns: Range<Int>) -> Int {
        var count = 0
        for x in columns where x >= 0 && x < rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                if color.redComponent + color.greenComponent + color.blueComponent > 0.9 { count += 1 }
            }
        }
        return count
    }

    func testAmbientPillStaysInsideEarsOnEveryNotchGeometry() throws {
        let geometries: [(String, LiveActivityMetrics)] = [
            ("çentikli", LiveActivityLayout.metrics(safeAreaTop: 32, screenWidth: 1512, leftAreaWidth: 660, rightAreaWidth: 660)),
            ("çentiksiz ada", LiveActivityLayout.metrics(safeAreaTop: 0, screenWidth: 2560, leftAreaWidth: nil, rightAreaWidth: nil)),
            ("sanal çentik", LiveActivityLayout.metrics(
                safeAreaTop: 0, screenWidth: 2560, leftAreaWidth: nil, rightAreaWidth: nil, menuBarHeight: 30, style: .notch
            ))
        ]
        let long = event("Çok uzun bir toplantı başlığı", in: 80 * 60)
        let slotPairs: [(IslandAmbientSlot, IslandAmbientSlot)] = [(.nextEvent, .clock), (.battery, .date), (.clock, .nextEvent)]
        for (name, metrics) in geometries {
            let size = NSSize(width: metrics.windowSize.width, height: metrics.windowSize.height)
            let inset = Int(LiveActivityLayout.hoverInsetX)
            let ear = Int(metrics.earWidth) + inset
            let notchEnd = ear + Int(metrics.notchWidth)
            for (left, right) in slotPairs {
                let items = activities(left: left, right: right, events: [long], battery: .init(percent: 100, onAC: true))
                XCTAssertEqual(items.count, 2)
                let rep = try renderTestBitmap(
                    AnyView(LiveActivityPill(activity: items[0], secondary: items[1], expanded: true, metrics: metrics)
                        .background(Color.gray.opacity(0.2))),
                    size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
                )
                let label = "\(name) \(left.rawValue)/\(right.rawValue)"
                XCTAssertGreaterThan(brightPixels(rep, columns: inset..<ear), 0, "Sol kulakçık boş: \(label)")
                XCTAssertGreaterThan(brightPixels(rep, columns: (notchEnd + 1)..<rep.pixelsWide), 0, "Sağ kulakçık boş: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: (ear + 2)..<(notchEnd - 2)), 0, "İçerik çentik bölgesine taştı: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: 0..<inset), 0, "Hap dışına taştı: \(label)")
                XCTAssertEqual(brightPixels(rep, columns: (rep.pixelsWide - inset)..<rep.pixelsWide), 0, "Hap dışına taştı: \(label)")
            }
        }
    }
}
