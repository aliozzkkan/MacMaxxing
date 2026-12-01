import Foundation
import XCTest
@testable import MacMaxxingApp

final class QuickEntryParserTests: LocalizedTestCase {
    private let zone = TimeZone(identifier: "Europe/Istanbul")!
    private let turkish = Locale(identifier: "tr_TR")

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        calendar.firstWeekday = 2
        calendar.locale = turkish
        return calendar
    }

    /// Thursday, 5 November 2026, 10:00.
    private var now: Date { date(2026, 11, 5, 10, 0) }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func parse(_ text: String, locale: Locale? = nil) -> QuickEntry? {
        QuickEntryParser.parse(text, now: now, calendar: calendar, locale: locale ?? turkish)
    }

    private struct Case {
        let input: String
        let kind: QuickEntryKind
        let title: String
        let start: Date?
        let end: Date?
        let allDay: Bool
        var list: String?
        var place: String?
    }

    private func event(_ input: String, _ title: String, _ start: Date, _ end: Date? = nil, list: String? = nil, place: String? = nil) -> Case {
        Case(input: input, kind: .event, title: title, start: start, end: end ?? start.addingTimeInterval(3600), allDay: false, list: list, place: place)
    }

    private func allDayEvent(_ input: String, _ title: String, _ day: Date) -> Case {
        Case(input: input, kind: .event, title: title, start: day, end: calendar.date(byAdding: .day, value: 1, to: day), allDay: true)
    }

    private func reminder(_ input: String, _ title: String, _ start: Date? = nil, allDay: Bool = false, list: String? = nil) -> Case {
        Case(input: input, kind: .reminder, title: title, start: start, end: nil, allDay: allDay, list: list)
    }

    private var table: [Case] {
        [
            // Turkish events
            event("Yarın 15:00 toplantı", "toplantı", date(2026, 11, 6, 15)),
            event("yarın saat 9'da diş hekimi", "diş hekimi", date(2026, 11, 6, 9)),
            event("bugün 17:30 spor", "spor", date(2026, 11, 5, 17, 30)),
            event("bugün akşam 8 yemek", "yemek", date(2026, 11, 5, 20)),
            event("yarın sabah 7 koşu", "koşu", date(2026, 11, 6, 7)),
            event("öbür gün 14-15 sunum", "sunum", date(2026, 11, 7, 14), date(2026, 11, 7, 15)),
            event("cuma 14:00–15:30 Ali ile görüşme", "Ali ile görüşme", date(2026, 11, 6, 14), date(2026, 11, 6, 15, 30)),
            event("gelecek salı 10:00 müşteri toplantısı", "müşteri toplantısı", date(2026, 11, 10, 10)),
            event("haftaya cuma 11:00 planlama", "planlama", date(2026, 11, 13, 11)),
            event("12/11/2026 15:00 mahkeme", "mahkeme", date(2026, 11, 12, 15)),
            event("3 aralık 18:00 konser", "konser", date(2026, 12, 3, 18)),
            event("10 dk sonra çamaşırı al", "çamaşırı al", date(2026, 11, 5, 10, 10), date(2026, 11, 5, 11, 10)),
            event("2 saat sonra su iç", "su iç", date(2026, 11, 5, 12)),
            event("yarın 14:00 toplantı 2 saat", "toplantı", date(2026, 11, 6, 14), date(2026, 11, 6, 16)),
            event("yarın 9'da kahvaltı 45 dk", "kahvaltı", date(2026, 11, 6, 9), date(2026, 11, 6, 9, 45)),
            event("yarın öğleden sonra 3 toplantı", "toplantı", date(2026, 11, 6, 15)),
            event("yarın öğlen yemek", "yemek", date(2026, 11, 6, 12)),
            event("yarın 20:00 akşam yemeği", "akşam yemeği", date(2026, 11, 6, 20)),
            event("Pazartesi saat 10 yoga", "yoga", date(2026, 11, 9, 10)),
            event("cumartesi 21.30 sinema", "sinema", date(2026, 11, 7, 21, 30)),
            event("yarın gece 11 kitap", "kitap", date(2026, 11, 6, 23)),
            event("sabah 7 koşu", "koşu", date(2026, 11, 6, 7)),
            event("9:00 standup", "standup", date(2026, 11, 6, 9)),
            event("akşam 8 film", "film", date(2026, 11, 5, 20)),
            event("yarın 24:00 yılbaşı", "yılbaşı", date(2026, 11, 7, 0)),
            event("saat 15 toplantı", "toplantı", date(2026, 11, 5, 15)),
            event("yarın saat 9 buçuk toplantı", "toplantı", date(2026, 11, 6, 9, 30)),
            event("bu cuma 18:00 maç", "maç", date(2026, 11, 6, 18)),
            event("SALI 9'da yoga", "yoga", date(2026, 11, 10, 9)),
            event("yarin 15:00 toplanti", "toplanti", date(2026, 11, 6, 15)),
            event("Yarın 15:00 ALİ ile Görüşme", "ALİ ile Görüşme", date(2026, 11, 6, 15)),
            event("yarın 15:00 toplantı #iş", "toplantı", date(2026, 11, 6, 15), list: "iş"),
            event("Yarın 10:00 sunum @ofis", "sunum", date(2026, 11, 6, 10), place: "ofis"),
            event("cuma 12:00 yemek @\"Kadıköy Ofis\"", "yemek", date(2026, 11, 6, 12), place: "Kadıköy Ofis"),
            // Turkish all-day events
            allDayEvent("cumaya rapor teslimi", "rapor teslimi", date(2026, 11, 6)),
            allDayEvent("haftaya toplantı", "toplantı", date(2026, 11, 12)),
            allDayEvent("12 kasım doğum günü partisi", "doğum günü partisi", date(2026, 11, 12)),
            allDayEvent("12.11 muayene", "muayene", date(2026, 11, 12)),
            allDayEvent("15 ocak tatil", "tatil", date(2027, 1, 15)),
            allDayEvent("cuma günü toplantı", "toplantı", date(2026, 11, 6)),
            // Turkish reminders
            reminder("Annemi ara hatırlat yarın 9'da", "Annemi ara", date(2026, 11, 6, 9)),
            reminder("bana hatırlat süt al", "süt al"),
            reminder("hatırlat: faturayı öde cuma", "faturayı öde", date(2026, 11, 6), allDay: true),
            reminder("süt al", "süt al"),
            reminder("- ekmek al", "ekmek al"),
            reminder("[ ] vergi beyannamesi", "vergi beyannamesi"),
            reminder("liste: Alışveriş süt al", "süt al", list: "Alışveriş"),
            reminder("#alışveriş yumurta al", "yumurta al", list: "alışveriş"),
            reminder("yapılacak: çatıyı onar", "çatıyı onar"),
            // English
            event("tomorrow 3pm meeting", "meeting", date(2026, 11, 6, 15)),
            event("meeting tomorrow at 3:30pm", "meeting", date(2026, 11, 6, 15, 30)),
            event("next tuesday 10am dentist", "dentist", date(2026, 11, 10, 10)),
            event("call mom in 20 minutes", "call mom", date(2026, 11, 5, 10, 20), date(2026, 11, 5, 11, 20)),
            event("lunch with Sam friday 12:30 for 90 min", "lunch with Sam", date(2026, 11, 6, 12, 30), date(2026, 11, 6, 14)),
            event("dentist nov 12 4pm", "dentist", date(2026, 11, 12, 16)),
            event("day after tomorrow 9am flight", "flight", date(2026, 11, 7, 9)),
            event("yoga on monday 7am", "yoga", date(2026, 11, 9, 7)),
            event("tonight dinner with Anna", "dinner with Anna", date(2026, 11, 5, 19)),
            event("workout tomorrow 6-7pm", "workout", date(2026, 11, 6, 18), date(2026, 11, 6, 19)),
            event("in 2 hours check oven", "check oven", date(2026, 11, 5, 12)),
            event("meeting at 14:00", "meeting", date(2026, 11, 5, 14)),
            allDayEvent("november 20th birthday", "birthday", date(2026, 11, 20)),
            allDayEvent("2026-12-24 party", "party", date(2026, 12, 24)),
            allDayEvent("Team sync next week", "Team sync", date(2026, 11, 12)),
            reminder("remind me to buy milk tomorrow", "buy milk", date(2026, 11, 6), allDay: true),
            reminder("todo: finish report", "finish report"),
            reminder("remind me to call John at 5pm", "call John", date(2026, 11, 5, 17))
        ]
    }

    func testPhraseTable() {
        XCTAssertGreaterThanOrEqual(table.count, 40)
        for item in table {
            guard let entry = parse(item.input) else { XCTFail("nil: \(item.input)"); continue }
            XCTAssertEqual(entry.kind, item.kind, item.input)
            XCTAssertEqual(entry.title, item.title, item.input)
            XCTAssertEqual(entry.start, item.start, "start: \(item.input)")
            XCTAssertEqual(entry.end, item.end, "end: \(item.input)")
            XCTAssertEqual(entry.isAllDay, item.allDay, "allDay: \(item.input)")
            XCTAssertEqual(entry.listName, item.list, "list: \(item.input)")
            XCTAssertEqual(entry.location, item.place, "place: \(item.input)")
        }
    }

    // MARK: Edge cases

    func testEmptyAndOnlyDateOrTimeGiveNil() {
        XCTAssertNil(parse(""))
        XCTAssertNil(parse("   "))
        XCTAssertNil(parse("yarın 15:00"))
        XCTAssertNil(parse("15:00"))
        XCTAssertNil(parse("hatırlat"))
        XCTAssertNil(parse("- "))
        XCTAssertNil(parse("#liste"))
    }

    func testPastTimeTodayRollsToTomorrowButExplicitTodayStays() {
        XCTAssertEqual(parse("09:00 standup")?.start, date(2026, 11, 6, 9))
        XCTAssertEqual(parse("22:00 film")?.start, date(2026, 11, 5, 22))
        XCTAssertEqual(parse("bugün 09:00 standup")?.start, date(2026, 11, 5, 9))
        // A weekday that is today with a passed time moves a week.
        XCTAssertEqual(parse("perşembe 9'da yoga")?.start, date(2026, 11, 12, 9))
        XCTAssertEqual(parse("perşembe 18:00 yoga")?.start, date(2026, 11, 5, 18))
    }

    func testInvalidTimesAndDatesStayInTheTitle() {
        let hour = parse("25:00 toplantı")
        XCTAssertEqual(hour?.kind, .reminder)
        XCTAssertEqual(hour?.title, "25:00 toplantı")
        XCTAssertNil(hour?.start)

        let february = parse("31 şubat doktor")
        XCTAssertEqual(february?.kind, .reminder)
        XCTAssertEqual(february?.title, "31 şubat doktor")

        let impossible = parse("13/13/2026 test")
        XCTAssertEqual(impossible?.title, "13/13/2026 test")
        XCTAssertNil(impossible?.start)

        let halfPast = parse("yarın 24:30 toplantı")
        XCTAssertEqual(halfPast?.title, "24:30 toplantı")
        XCTAssertTrue(halfPast?.isAllDay ?? false)
    }

    func testBareDurationIsNotASchedule() {
        let entry = parse("45 dk yürüyüş")
        XCTAssertEqual(entry?.kind, .reminder)
        XCTAssertEqual(entry?.title, "45 dk yürüyüş")
        XCTAssertNil(entry?.start)
    }

    func testSlashDatesFollowTheLocale() {
        XCTAssertEqual(parse("11/12/2026 toplantı")?.start, date(2026, 12, 11))
        XCTAssertEqual(parse("11/12/2026 meeting", locale: Locale(identifier: "en_US"))?.start, date(2026, 11, 12))
        // Falls back to the other order when the first is impossible.
        XCTAssertEqual(parse("12/25/2026 party", locale: turkish)?.start, date(2026, 12, 25))
    }

    func testReminderCueDetection() {
        XCTAssertTrue(QuickEntryParser.startsWithReminderCue("hatırlat süt al"))
        XCTAssertTrue(QuickEntryParser.startsWithReminderCue("Remind me to call"))
        XCTAssertTrue(QuickEntryParser.startsWithReminderCue("todo: x"))
        XCTAssertTrue(QuickEntryParser.startsWithReminderCue("- x"))
        XCTAssertTrue(QuickEntryParser.startsWithReminderCue("[ ] x"))
        XCTAssertFalse(QuickEntryParser.startsWithReminderCue("yarın 15:00 toplantı"))
        XCTAssertFalse(QuickEntryParser.startsWithReminderCue("annemi ara hatırlat"))
    }

    func testPresentationFormatsDayTimeListAndPlace() {
        let entry = parse("Yarın 15:00 toplantı #iş @ofis")!
        let detail = QuickEntryPresentation.detailText(entry, now: now, calendar: calendar, locale: turkish)
        XCTAssertTrue(detail.contains("Yarın"), detail)
        XCTAssertTrue(detail.contains("15"), detail)
        XCTAssertTrue(detail.contains("#iş"), detail)
        XCTAssertTrue(detail.contains("@ofis"), detail)
        let undated = parse("süt al")!
        XCTAssertEqual(QuickEntryPresentation.detailText(undated, now: now, calendar: calendar, locale: turkish), "Tarihsiz")
    }
}
