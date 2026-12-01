import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Ada takvimi: ay ızgarası, toplantı bağlantısı algılama ve liste/ay render'ı.
final class IslandCalendarTests: LocalizedTestCase {
    private func calendar(_ identifier: String) -> Calendar {
        var base = Calendar(identifier: .gregorian)
        base.timeZone = TimeZone(identifier: "Europe/Istanbul") ?? .current
        return IslandMonthGrid.calendar(locale: Locale(identifier: identifier), base: base)
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, cal: Calendar) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min)) ?? Date()
    }

    // MARK: Izgara

    func testWeekStartFollowsLocale() {
        let tr = calendar("tr_TR")
        let us = calendar("en_US")
        XCTAssertEqual(tr.firstWeekday, 2)
        XCTAssertEqual(us.firstWeekday, 1)
        XCTAssertEqual(IslandMonthGrid.weekdayLetters(calendar: tr), ["P", "S", "Ç", "P", "C", "C", "P"])
        XCTAssertEqual(IslandMonthGrid.weekdayLetters(calendar: us).first, "S")

        // Kasım 2026: 1 Kasım Pazar. TR'de ızgara 26 Ekim Pzt'de, US'de 1 Kasım'da başlar.
        let trMonth = date(2026, 11, 3, cal: tr)
        let trWeeks = IslandMonthGrid.weeks(month: trMonth, today: trMonth, selected: nil, events: [], calendar: tr)
        XCTAssertEqual(trWeeks.count, 6)
        XCTAssertTrue(trWeeks.allSatisfy { $0.count == 7 })
        XCTAssertEqual(trWeeks[0][0].day, 26)
        XCTAssertFalse(trWeeks[0][0].isInMonth)
        XCTAssertEqual(trWeeks[0][6].day, 1)
        XCTAssertTrue(trWeeks[0][6].isInMonth)

        let usWeeks = IslandMonthGrid.weeks(month: trMonth, today: trMonth, selected: nil, events: [], calendar: us)
        XCTAssertEqual(usWeeks[0][0].day, 1)
        XCTAssertTrue(usWeeks[0][0].isInMonth)
    }

    func testTodayMarkerSelectionAndEventDots() {
        let cal = calendar("tr_TR")
        let today = date(2026, 11, 3, cal: cal)
        let events = [
            CalendarEvent(title: "A", timeRange: "", startDate: date(2026, 11, 5, 9, cal: cal), endDate: date(2026, 11, 5, 10, cal: cal)),
            // Gece yarısını aşan etkinlik iki güne nokta koyar.
            CalendarEvent(title: "B", timeRange: "", startDate: date(2026, 11, 10, 23, cal: cal), endDate: date(2026, 11, 11, 1, cal: cal))
        ]
        let weeks = IslandMonthGrid.weeks(
            month: today, today: today, selected: date(2026, 11, 20, cal: cal), events: events, calendar: cal
        )
        let cells = weeks.flatMap { $0 }
        XCTAssertEqual(cells.filter(\.isToday).map(\.day), [3])
        XCTAssertEqual(cells.filter(\.isSelected).map(\.day), [20])
        XCTAssertEqual(cells.filter(\.hasEvents).map(\.day), [5, 10, 11])
        XCTAssertEqual(IslandMonthGrid.entries(on: date(2026, 11, 11, cal: cal), events: events, now: today, calendar: cal).map(\.title), ["B"])
        XCTAssertTrue(IslandMonthGrid.entries(on: date(2026, 11, 6, cal: cal), events: events, now: today, calendar: cal).isEmpty)
    }

    func testMonthShiftAndRange() {
        let cal = calendar("tr_TR")
        let december = IslandMonthGrid.shift(month: date(2026, 11, 30, cal: cal), by: 1, calendar: cal)
        XCTAssertEqual(cal.component(.month, from: december), 12)
        let range = IslandMonthGrid.gridRange(month: december, calendar: cal)
        XCTAssertEqual(cal.dateComponents([.day], from: range.start, to: range.end).day, 42)
    }

    func testMonthHeightFitsContentBudget() {
        let month = IslandLayoutMetrics.calendarHeight(.month)
        XCTAssertLessThanOrEqual(month, IslandLayoutMetrics.calendarHeight(.list(rows: 3)))
        let body = IslandLayoutMetrics.bodySize(
            for: .home, gridSize: CGSize(width: 1_090, height: 330),
            content: IslandContentHint(hasMedia: true, calendar: .month)
        )
        XCTAssertTrue((150...190).contains(body.height))
    }

    // MARK: Toplantı bağlantısı

    func testMeetingURLDetection() {
        func first(_ text: String) -> String? { MeetingURLDetector.firstURL(in: [text])?.absoluteString }
        XCTAssertEqual(first("https://us02web.zoom.us/j/123456?pwd=abc"), "https://us02web.zoom.us/j/123456?pwd=abc")
        XCTAssertEqual(first("Katıl: https://meet.google.com/abc-defg-hij."), "https://meet.google.com/abc-defg-hij")
        XCTAssertEqual(first("https://teams.microsoft.com/l/meetup-join/19%3ameeting"), "https://teams.microsoft.com/l/meetup-join/19%3ameeting")
        XCTAssertEqual(first("https://acme.webex.com/meet/ali"), "https://acme.webex.com/meet/ali")
        XCTAssertEqual(first("https://facetime.apple.com/join#v=1&p=abc"), "https://facetime.apple.com/join#v=1&p=abc")
        XCTAssertNil(first("https://example.com/zoom.us/j/1"))
        XCTAssertNil(first("Ofis, 3. kat"))
        // Birden çok alan: konum, not sırası.
        XCTAssertEqual(
            MeetingURLDetector.firstURL(in: [nil, "Oda 2", "Link: https://meet.google.com/xyz-abcd-efg"])?.host,
            "meet.google.com"
        )
    }

    func testJoinWindow() {
        let url = URL(string: "https://meet.google.com/abc-defg-hij")
        let now = Date(timeIntervalSince1970: 1_000_000)
        func join(_ startOffset: TimeInterval, _ length: TimeInterval = 3_600) -> URL? {
            MeetingURLDetector.joinURL(
                meetingURL: url, start: now.addingTimeInterval(startOffset),
                end: now.addingTimeInterval(startOffset + length), now: now
            )
        }
        XCTAssertNotNil(join(9 * 60))
        XCTAssertNotNil(join(10 * 60))
        XCTAssertNil(join(10 * 60 + 1))
        XCTAssertNotNil(join(-20 * 60), "sürüyor")
        XCTAssertNil(join(-2 * 3_600), "bitti")
        XCTAssertNil(MeetingURLDetector.joinURL(meetingURL: nil, start: now, end: nil, now: now))
    }

    // MARK: Render

    /// Fixed "today 10:00" so the list does not depend on when the suite runs (late in the day the
    /// 23:00 event is already over and only the meeting would be left).
    private static var fixedNow: Date {
        let cal = IslandMonthGrid.calendar()
        return cal.startOfDay(for: Date()).addingTimeInterval(10 * 3_600)
    }

    @MainActor
    private func model(mode: IslandCalendarMode, selected: Bool = false) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        let now = Self.fixedNow
        let cal = IslandMonthGrid.calendar()
        func event(_ title: String, dayOffset: Int, minutes: Int, length: Int, url: String? = nil, hex: String) -> CalendarEvent {
            let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) ?? now
            let start = day.addingTimeInterval(TimeInterval(minutes * 60))
            return CalendarEvent(
                title: title, timeRange: "", startDate: start, endDate: start.addingTimeInterval(TimeInterval(length * 60)),
                meetingURL: url.flatMap(URL.init(string:)), calendarColorHex: hex
            )
        }
        let startingSoon = Int(now.timeIntervalSince(cal.startOfDay(for: now)) / 60) + 5
        let events = [
            event("Tasarım gözden geçirme", dayOffset: 0, minutes: startingSoon, length: 45, url: "https://meet.google.com/abc-defg-hij", hex: "0A84FF"),
            event("Haftalık eşitleme", dayOffset: 0, minutes: 23 * 60, length: 30, hex: "30D158"),
            event("Ali ile birebir", dayOffset: 2, minutes: 10 * 60, length: 30, hex: "FF9F0A"),
            event("Sprint planlama", dayOffset: 5, minutes: 14 * 60, length: 60, url: "https://zoom.us/j/99", hex: "BF5AF2"),
            event("Doktor", dayOffset: 9, minutes: 9 * 60, length: 30, hex: "FF453A")
        ]
        model.ingestCalendar(CalendarSnapshot(status: .available, events: [], meetingEvents: events), now: now)
        model.monthEvents = events
        model.calendarMode = mode
        if selected { model.selectedDay = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) }
        return model
    }

    @MainActor
    func testListAndMonthRenderInsideColumnAndShowJoin() throws {
        for (mode, selected, name) in [(IslandCalendarMode.list, false, "liste"), (.month, false, "ay"), (.list, true, "gun")] {
            let model = model(mode: mode, selected: selected)
            let height = IslandLayoutMetrics.calendarHeight(model.contentHint.calendar)
            let size = NSSize(width: IslandLayoutMetrics.calendarWidth, height: height)
            let view = ZStack { Color.black; IslandCalendarView(model: model) }
            let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
            XCTAssertGreaterThan(bitmap.pixelsWide, 0, name)
            try writePreview(bitmap, name: "takvim-\(name)")
            // Sağ kenarda taşma yok: son sütun siyah (içerik sütun genişliğinde kalır).
            XCTAssertEqual(bitmap.pixelsWide, Int(size.width * 2))
        }
        let list = model(mode: .list)
        XCTAssertNotNil(list.calendar.entries.first?.joinURL(now: Self.fixedNow))
        XCTAssertNil(list.calendar.entries.last?.joinURL(now: Self.fixedNow))
    }

    private func writePreview(_ bitmap: NSBitmapImageRep, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let png = bitmap.representation(using: .png, properties: [:]) {
            try png.write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
        }
    }
}
