import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Toplantı ön uyarıları (10 dk / 1 dk): eşikler, tekrar önleme, gün boyu ve başlamış olaylar.
@MainActor
final class LiveActivityMeetingAlertTests: LocalizedTestCase {
    private typealias S = LiveActivityMeetingsSource
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    // 10:00 UTC gibi gece yarısından uzak bir an.
    private let now = Date(timeIntervalSince1970: 1_789_948_800 + 10 * 3600)

    private func event(_ title: String = "Plan", in seconds: TimeInterval, length: TimeInterval = 1800) -> CalendarEvent {
        let start = now.addingTimeInterval(seconds)
        return CalendarEvent(title: title, timeRange: "", startDate: start, endDate: start.addingTimeInterval(length))
    }

    func testNothingBeforeTenMinutes() {
        let d = S.alertDecision(events: [event(in: 601)], now: now, delivered: [], calendar: utc)
        XCTAssertNil(d.event)
        XCTAssertTrue(d.consumed.isEmpty)
    }

    func testTenMinuteThresholdFiresOnceThenOneMinute() {
        let e = event(in: 595)
        var delivered: Set<String> = []
        let first = S.alertDecision(events: [e], now: now, delivered: delivered, calendar: utc)
        XCTAssertEqual(first.threshold, 600)
        delivered.formUnion(first.consumed)
        let again = S.alertDecision(events: [e], now: now.addingTimeInterval(5), delivered: delivered, calendar: utc)
        XCTAssertNil(again.event, "aynı eşik tekrar etmez")
        let oneMinute = S.alertDecision(events: [e], now: now.addingTimeInterval(540), delivered: delivered, calendar: utc)
        XCTAssertEqual(oneMinute.threshold, 60)
    }

    func testLateDiscoveryAtOneMinuteSkipsTenAndFiresOne() {
        let d = S.alertDecision(events: [event(in: 50)], now: now, delivered: [], calendar: utc)
        XCTAssertEqual(d.threshold, 60)
        XCTAssertEqual(d.consumed.count, 2, "10 dk eşiği de tüketilir")
    }

    func testStaleThresholdIsConsumedSilently() {
        let d = S.alertDecision(events: [event(in: 300)], now: now, delivered: [], calendar: utc)
        XCTAssertNil(d.event, "5 dk kala 10 dk uyarısı yanıltıcı olur")
        XCTAssertEqual(d.consumed.count, 1)
    }

    func testStartedAndAllDayEventsExcluded() {
        let started = event(in: -10)
        let dayStart = utc.startOfDay(for: now).addingTimeInterval(86_400)
        let allDay = CalendarEvent(title: "Tatil", timeRange: "", startDate: dayStart, endDate: dayStart.addingTimeInterval(86_400))
        // allDay yarın 00:00: 10 dk içinde olması için now'ı gece yarısına yaklaştır.
        let near = dayStart.addingTimeInterval(-300)
        XCTAssertNil(S.alertDecision(events: [started], now: now, delivered: [], calendar: utc).event)
        XCTAssertTrue(S.isAllDay(allDay, calendar: utc))
        XCTAssertNil(S.alertDecision(events: [allDay], now: near, delivered: [], calendar: utc).event)
        XCTAssertFalse(S.isAllDay(event(in: 100), calendar: utc))
    }

    func testChangedStartIsNewKey() {
        let a = S.alertKey(event(in: 100), threshold: 600)
        let b = S.alertKey(event(in: 160), threshold: 600)
        XCTAssertNotEqual(a, b)
    }

    func testNextAlertTimePicksEarliestUndelivered() {
        let e = event(in: 1200)
        XCTAssertEqual(S.nextAlertTime(events: [e], now: now, delivered: [], calendar: utc), now.addingTimeInterval(600))
        let delivered: Set<String> = [S.alertKey(e, threshold: 600)]
        XCTAssertEqual(S.nextAlertTime(events: [e], now: now, delivered: delivered, calendar: utc), now.addingTimeInterval(1140))
        let all = delivered.union([S.alertKey(e, threshold: 60)])
        XCTAssertNil(S.nextAlertTime(events: [e], now: now, delivered: all, calendar: utc))
    }

    func testAlertActivityShape() {
        let a = S.alertActivity(for: event("Çok uzun bir toplantı başlığı burada", in: 590), threshold: 600, now: now)
        XCTAssertEqual(a.priority, 60)
        XCTAssertEqual(a.leading, .symbol("calendar"))
        XCTAssertEqual(a.expiresAt, now.addingTimeInterval(8))
        if case let .twoLine(first, second) = a.trailing {
            XCTAssertFalse(first.isEmpty)
            XCTAssertLessThanOrEqual(second?.count ?? 99, 22)
            XCTAssertTrue(second?.hasSuffix("…") ?? false)
        } else {
            XCTFail("twoLine bekleniyordu")
        }
    }

    func testIngestPostsAlertOncePerThreshold() {
        let center = LiveActivityCenter()
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true))
        let source = LiveActivityMeetingsSource(center: center, read: { _ in CalendarSnapshot(status: .available, events: []) })
        let snap = CalendarSnapshot(status: .available, events: [event(in: 590)])
        source.ingest(snap, now: now)
        XCTAssertNotNil(center.activities[S.alertID])
        center.end(id: S.alertID)
        source.ingest(snap, now: now.addingTimeInterval(10))
        XCTAssertNil(center.activities[S.alertID], "tekrar yayımlanmaz")
        source.stop()
    }
}
