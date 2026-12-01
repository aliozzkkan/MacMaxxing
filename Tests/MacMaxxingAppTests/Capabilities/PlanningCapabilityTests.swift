import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// `calendar.events` and `reminders.list` with fake stores, and the table rows of the three
/// planning packages (Calendar, Reminders, Next Meeting).
final class PlanningCapabilityTests: LocalizedTestCase {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private final class FakeCalendarSource: CalendarEventSource, @unchecked Sendable {
        private let lock = NSLock()
        private var windows: [(from: Date, to: Date)] = []
        var status: CalendarAccessStatus
        var records: [CalendarEventRecord]
        var statusAfterRequest: CalendarAccessStatus

        init(status: CalendarAccessStatus = .ok, records: [CalendarEventRecord] = [], statusAfterRequest: CalendarAccessStatus = .ok) {
            self.status = status
            self.records = records
            self.statusAfterRequest = statusAfterRequest
        }

        var requestedWindows: [(from: Date, to: Date)] { lock.withLock { windows } }

        func accessStatus() -> CalendarAccessStatus { status }

        func requestAccess() async -> CalendarAccessStatus {
            status = statusAfterRequest
            return status
        }

        func events(from: Date, to: Date) async -> [CalendarEventRecord] {
            lock.withLock { windows.append((from, to)) }
            return records
        }
    }

    private final class FakeReminderSource: ReminderSource, @unchecked Sendable {
        var status: CalendarAccessStatus
        var records: [ReminderRecord]?

        init(status: CalendarAccessStatus = .ok, records: [ReminderRecord]? = []) {
            self.status = status
            self.records = records
        }

        func accessStatus() -> CalendarAccessStatus { status }
        func requestAccess() async -> CalendarAccessStatus { status }
        func incompleteReminders(dueBeforeEndOf day: Date) async -> [ReminderRecord]? { records }
    }

    private static func record(
        _ id: String, title: String = "Etkinlik", start: TimeInterval, minutes: Double = 30,
        allDay: Bool = false, meeting: String? = nil
    ) -> CalendarEventRecord {
        CalendarEventRecord(
            id: id, title: title, start: now.addingTimeInterval(start),
            end: now.addingTimeInterval(start + minutes * 60), isAllDay: allDay, colorHex: "FF453A",
            meetingURL: meeting.flatMap(URL.init(string:))
        )
    }

    // MARK: calendar.events

    func testUpcomingClampsHoursToRange() async throws {
        let source = FakeCalendarSource()
        let capability = CalendarEventsCapability(source: source, opener: RecordingURLOpener(), clock: { Self.now })

        _ = try await capability.invoke(method: "upcoming", arguments: .object(["hours": .number(0)]))
        _ = try await capability.invoke(method: "upcoming", arguments: .object(["hours": .number(500)]))
        _ = try await capability.invoke(method: "upcoming", arguments: .object([:]))
        _ = try await capability.invoke(method: "upcoming", arguments: .object(["hours": .number(48)]))

        let hours = source.requestedWindows.map { Int($0.to.timeIntervalSince(Self.now) / 3_600) }
        XCTAssertEqual(hours, [1, 168, 24, 48])
        XCTAssertTrue(source.requestedWindows.allSatisfy { $0.from == Self.now }, "ended events stay out unless asked for")

        _ = try await capability.invoke(method: "upcoming", arguments: .object(["includeEnded": .bool(true)]))
        XCTAssertEqual(source.requestedWindows.last?.from, Calendar.current.startOfDay(for: Self.now))

        do {
            _ = try await capability.invoke(method: "upcoming", arguments: .object(["hours": .string("24")]))
            XCTFail("a non-number hours value is rejected")
        } catch let error as OfficialStatusCapabilityError {
            XCTAssertEqual(error, .invalidArguments("hours must be a number"))
        }
    }

    func testDeniedAccessReturnsStatusNotError() async throws {
        let denied = CalendarEventsCapability(source: FakeCalendarSource(status: .denied, records: [Self.record("a", start: 60)]), clock: { Self.now })
        let deniedResult = try await denied.invoke(method: "upcoming", arguments: .object([:]))
        XCTAssertEqual(deniedResult["status"], .string("denied"))
        XCTAssertEqual(deniedResult["events"], .array([]))

        let undecided = FakeCalendarSource(status: .needsAccess, records: [Self.record("a", start: 60)], statusAfterRequest: .ok)
        let capability = CalendarEventsCapability(source: undecided, clock: { Self.now })
        let before = try await capability.invoke(method: "upcoming", arguments: .object([:]))
        XCTAssertEqual(before["status"], .string("needsAccess"))
        let requested = try await capability.invoke(method: "requestAccess", arguments: .object([:]))
        XCTAssertEqual(requested["status"], .string("ok"))
        let after = try await capability.invoke(method: "upcoming", arguments: .object([:]))
        XCTAssertEqual(after["status"], .string("ok"))
        guard case .array(let events)? = after["events"] else { return XCTFail("events") }
        XCTAssertEqual(events.count, 1)

        let reminders = RemindersCapability(source: FakeReminderSource(status: .denied), clock: { Self.now })
        let remindersResult = try await reminders.invoke(method: "today", arguments: .object([:]))
        XCTAssertEqual(remindersResult["status"], .string("denied"))
        XCTAssertEqual(remindersResult["items"], .array([]))
        let timedOut = RemindersCapability(source: FakeReminderSource(records: nil), clock: { Self.now })
        let timedOutResult = try await timedOut.invoke(method: "today", arguments: .object([:]))
        XCTAssertEqual(timedOutResult["status"], .string("unavailable"))
    }

    func testUpcomingListsEventsWithTheDocumentedFields() async throws {
        let meeting = Self.record("m1", title: "Tasarım", start: 600, meeting: "https://meet.google.com/abc-defg-hij")
        let source = FakeCalendarSource(records: [
            Self.record("late", start: 7_200), meeting,
            Self.record("allday", start: 60, allDay: true),
            Self.record("over", start: -7_200, minutes: 30)
        ])
        let capability = CalendarEventsCapability(source: source, clock: { Self.now })

        let result = try await capability.invoke(method: "upcoming", arguments: .object([:]))

        guard case .array(let events)? = result["events"] else { return XCTFail("events") }
        XCTAssertEqual(events.compactMap { $0["id"]?.stringValue }, ["m1", "late"], "sorted, no all-day or ended events")
        let first = try XCTUnwrap(events.first)
        XCTAssertEqual(first["title"], .string("Tasarım"))
        XCTAssertEqual(first["start"], .number(Self.now.timeIntervalSince1970 + 600))
        XCTAssertEqual(first["end"], .number(Self.now.timeIntervalSince1970 + 600 + 1_800))
        XCTAssertEqual(first["calendarColor"], .string("FF453A"))
        XCTAssertEqual(first["meetingURL"], .string("https://meet.google.com/abc-defg-hij"))
        XCTAssertEqual(first["service"], .string("Google Meet"))
        XCTAssertNotNil(first["timeRange"]?.stringValue)
        XCTAssertNil(events[1]["meetingURL"])
    }

    func testJoinFromTimerIsRejected() async throws {
        let opener = RecordingURLOpener()
        let url = "https://zoom.us/j/123456789"
        let capability = CalendarEventsCapability(
            source: FakeCalendarSource(records: [Self.record("m1", start: 60, meeting: url)]), opener: opener, clock: { Self.now }
        )
        let harness = try await StatusCapabilityHarness(capability: capability, packageID: "app.macmaxxing.next-meeting")
        _ = try await harness.call("calendar.events", "upcoming")

        await harness.assertTimerCallIsRejected("calendar.events", "join", .object(["id": .string("m1")]))
        XCTAssertTrue(opener.opened.isEmpty, "a background timer never opens a meeting")

        let joined = try await harness.call("calendar.events", "join", .object(["id": .string("m1")]), userInitiated: true)
        XCTAssertEqual(joined["opened"], .bool(true))
        XCTAssertEqual(opener.opened, [URL(string: url)!])

        do {
            _ = try await harness.call("calendar.events", "join", .object(["id": .string("unknown")]), userInitiated: true)
            XCTFail("only listed events can be joined")
        } catch let error as OfficialStatusCapabilityError {
            XCTAssertEqual(error, .unknownItem)
        }
        // upcoming and requestAccess are not user actions.
        _ = try await harness.call("calendar.events", "requestAccess")
    }

    func testCalendarOpenPrivacySettingsIsAUserActionAndOpensCalendarsPane() async throws {
        let opener = RecordingURLOpener()
        let capability = CalendarEventsCapability(source: FakeCalendarSource(status: .denied), opener: opener, clock: { Self.now })
        let harness = try await StatusCapabilityHarness(capability: capability, packageID: "app.macmaxxing.calendar")

        await harness.assertTimerCallIsRejected("calendar.events", "openPrivacySettings")
        XCTAssertTrue(opener.opened.isEmpty)

        let result = try await harness.call("calendar.events", "openPrivacySettings", userInitiated: true)
        XCTAssertEqual(result["opened"], .bool(true))
        XCTAssertEqual(opener.opened.first?.absoluteString.hasSuffix("Privacy_Calendars"), true)
        XCTAssertTrue(CalendarEventsCapability.userActionMethods.contains("openPrivacySettings"))
    }

    // MARK: reminders.list

    func testRemindersTodayOrdersByDueDateAndMapsPriority() async throws {
        let today = Self.now
        let source = FakeReminderSource(records: [
            ReminderRecord(id: "c", title: "Tarihsiz", dueDate: nil, priority: 0),
            ReminderRecord(id: "b", title: "Sonra", dueDate: today.addingTimeInterval(600), priority: 5),
            ReminderRecord(id: "a", title: "Önce", dueDate: today.addingTimeInterval(-86_400 * 2), priority: 1),
            ReminderRecord(id: "d", title: "Düşük", dueDate: today.addingTimeInterval(1_200), priority: 9)
        ])
        let capability = RemindersCapability(source: source, clock: { today })

        let result = try await capability.invoke(method: "today", arguments: .object([:]))

        XCTAssertEqual(result["status"], .string("ok"))
        guard case .array(let items)? = result["items"] else { return XCTFail("items") }
        XCTAssertEqual(items.compactMap { $0["id"]?.stringValue }, ["a", "b", "d", "c"])
        XCTAssertEqual(items.compactMap { $0["priority"]?.stringValue }, ["high", "medium", "low", "none"])
        XCTAssertEqual(items[1]["dueText"], .string(L10n.tr("Bugün")))
        XCTAssertEqual(items[3]["dueText"], .string(""))
        XCTAssertEqual(items[0]["priorityLabel"], .string(L10n.tr("Yüksek")))
    }

    // MARK: Table rows

    func testNextMeetingMigrationCopiesLookAheadAndJoinEarly() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "nextMeeting"))
        XCTAssertEqual(entry.target, .package(WidgetPackageID(rawValue: "app.macmaxxing.next-meeting"), bundled: false))
        let preference = WidgetPreferences(
            refreshIntervalSeconds: 20, maximumRows: 3,
            booleanOptions: ["showEnded": true, "showMeetingService": false, "oneClickJoin": false],
            integerOptions: ["lookAheadHours": 48, "joinEarlyMinutes": 10]
        )

        let settings = entry.packageSettings(from: preference)

        XCTAssertEqual(settings, [
            "showEnded": .bool(true), "showMeetingService": .bool(false), "oneClickJoin": .bool(false),
            "lookAheadHours": .number(48), "joinEarlyMinutes": .number(10),
            "maximumRows": .number(3), "refreshIntervalSeconds": .number(20)
        ])
        XCTAssertEqual(entry.preference(WidgetPreferences(), writingBack: settings).integer("lookAheadHours", default: 0), 48)
        XCTAssertEqual(entry.preference(WidgetPreferences(), writingBack: settings).integer("joinEarlyMinutes", default: 0), 10)
        // Never changed: only the refresh interval is carried; the package defaults apply.
        XCTAssertEqual(entry.packageSettings(from: WidgetPreferences(refreshIntervalSeconds: 30, maximumRows: 5)), ["refreshIntervalSeconds": .number(30)])

        let defaults = try PackageTestSupport.envelope("app.macmaxxing.next-meeting").manifest.defaultSettings
        XCTAssertEqual(defaults["lookAheadHours"], .number(24))
        XCTAssertEqual(defaults["joinEarlyMinutes"], .number(5))
        XCTAssertEqual(defaults["showEnded"], .bool(false))
        XCTAssertEqual(defaults["oneClickJoin"], .bool(true))
    }

    func testCalendarAndRemindersRowsKeepRowCountAndRefreshInterval() throws {
        for (legacy, id) in [("calendar", "calendar"), ("reminders", "reminders")] {
            let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: legacy))
            XCTAssertEqual(entry.target, .package(WidgetPackageID(rawValue: "app.macmaxxing.\(id)"), bundled: false))
            let settings = entry.packageSettings(from: WidgetPreferences(refreshIntervalSeconds: 60, maximumRows: 3))
            XCTAssertEqual(settings, ["maximumRows": .number(3), "refreshIntervalSeconds": .number(60)])
            let manifest = try PackageTestSupport.envelope("app.macmaxxing.\(id)").manifest
            XCTAssertEqual(manifest.capabilities.map(\.name), [id == "calendar" ? "calendar.events" : "reminders.list"])
            XCTAssertEqual(manifest.defaultSettings["maximumRows"], .number(6))
            XCTAssertEqual(manifest.version, id == "calendar" ? "2.1.0" : "2.0.0")
        }
        XCTAssertTrue(
            ["calendar", "reminders", "nextMeeting"].allSatisfy { PackageMigrationTable.entry(forLegacy: $0)?.packageID != nil }
        )
    }

    func testPlanningCapabilitiesDeclareTheirPermissionAndVisibilityRules() {
        XCTAssertEqual(CalendarEventsCapability.permission, .calendar)
        XCTAssertEqual(RemindersCapability.permission, .reminders)
        XCTAssertTrue(CalendarEventsCapability.runsOnlyWhileDashboardVisible)
        XCTAssertTrue(RemindersCapability.runsOnlyWhileDashboardVisible)
        XCTAssertEqual(CalendarEventsCapability.userActionMethods, ["join", "openPrivacySettings"])
        XCTAssertEqual(RemindersCapability.userActionMethods, ["requestAccess"])
    }
}

// MARK: - Render matrix (W5)

@MainActor
extension PackageRenderMatrixTests {
    func testCalendar() throws { try assertPackageRenders("app.macmaxxing.calendar") }
    func testReminders() throws { try assertPackageRenders("app.macmaxxing.reminders") }
    func testNextMeeting() throws { try assertPackageRenders("app.macmaxxing.next-meeting") }
}
