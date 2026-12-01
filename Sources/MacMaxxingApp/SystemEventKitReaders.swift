import AppKit
import EventKit
import Foundation
import MacMaxxingCore

/// Bridges a callback-based permission prompt to the synchronous widget readers.
///
/// Readers that pass `requestPermission: true` only run inside
/// `WidgetRefreshBoundary` detached tasks (see `AppRefreshSnapshot.read` in
/// main.swift), never on the main thread, so the bounded wait cannot freeze the
/// UI while a system prompt is open. Main-thread callers must use
/// `requestPermission: false`, which never waits.
enum PermissionPromptWaiter {
    static let defaultTimeoutSeconds: TimeInterval = 20

    /// Returns `true` when `request` signalled completion before the timeout.
    @discardableResult
    static func wait(
        timeoutSeconds: TimeInterval = defaultTimeoutSeconds,
        request: (@escaping @Sendable () -> Void) -> Void
    ) -> Bool {
        let semaphore = DispatchSemaphore(value: 0)
        request { semaphore.signal() }
        return semaphore.wait(timeout: .now() + timeoutSeconds) == .success
    }

    /// Debug guard for the permission-request paths: blocking the main thread
    /// on a system prompt would deadlock or freeze the app.
    static func assertOffMainThread() {
        assert(!Thread.isMainThread, "Permission prompts must not block the main thread")
    }
}

enum SystemCalendarReader {
    static func read(requestPermission: Bool = false, lookAheadHours: Int = 24, now: Date = Date()) -> CalendarSnapshot {
        let store = EKEventStore()
        let status = EKEventStore.authorizationStatus(for: .event)

        if needsFullAccessRequest(status), requestPermission {
            requestFullCalendarAccess(store)
        }

        let latestStatus = EKEventStore.authorizationStatus(for: .event)
        guard latestStatus == .fullAccess else {
            return CalendarSnapshot(status: .needsPermission, events: [])
        }

        let start = Calendar.current.startOfDay(for: now)
        let todayEnd = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? now
        let end = max(todayEnd, now.addingTimeInterval(Double(min(max(lookAheadHours, 1), 168)) * 3600))
        let events = fetchEvents(store: store, start: start, end: end)

        return snapshot(events: Array(events), now: now)
    }

    /// Verilen aralıktaki etkinlikler (ay görünümü). İzin ASLA istenmez.
    static func readRange(from start: Date, to end: Date, now: Date = Date()) -> CalendarSnapshot {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            return CalendarSnapshot(status: .needsPermission, events: [])
        }
        let events = fetchEvents(store: EKEventStore(), start: start, end: end)
        return CalendarSnapshot(status: .available, events: [], meetingEvents: events)
    }

    private static func fetchEvents(store: EKEventStore, start: Date, end: Date) -> [CalendarEvent] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate)
            .filter { !$0.isAllDay }
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                CalendarEvent(
                    title: event.title,
                    timeRange: timeRange(for: event),
                    startDate: event.startDate,
                    endDate: event.endDate,
                    meetingURL: MeetingURLDetector.firstURL(in: [
                        event.url?.absoluteString,
                        event.location,
                        event.notes
                    ]),
                    calendarColorHex: colorHex(for: event)
                )
            }
    }

    static func needsFullAccessRequest(_ status: EKAuthorizationStatus) -> Bool {
        status == .notDetermined || status == .writeOnly
    }

    static func snapshot(events: [CalendarEvent], now: Date, calendar: Calendar = .current) -> CalendarSnapshot {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        let sorted = events.sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
        let today = sorted.filter { ($0.startDate ?? .distantPast) < end && ($0.endDate ?? .distantFuture) > start }
        return CalendarSnapshot(status: .available, events: Array(today.prefix(3)), meetingEvents: sorted)
    }

    private static func requestFullCalendarAccess(_ store: EKEventStore) {
        PermissionPromptWaiter.assertOffMainThread()
        // The package targets macOS 14+, so the full-access API is always available.
        PermissionPromptWaiter.wait { done in
            store.requestFullAccessToEvents { _, _ in
                done()
            }
        }
    }

    private static func colorHex(for event: EKEvent) -> String? {
        guard let cgColor = event.calendar?.cgColor,
              let color = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB)
        else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(color.redComponent), byte(color.greenComponent), byte(color.blueComponent))
    }

    private static func timeRange(for event: EKEvent) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: event.startDate)
    }
}

enum SystemReminderReader {
    static func read(requestPermission: Bool = false) -> ReminderSnapshot {
        let store = EKEventStore()
        let status = EKEventStore.authorizationStatus(for: .reminder)

        if status == .notDetermined, requestPermission {
            requestFullReminderAccess(store)
        }

        let latestStatus = EKEventStore.authorizationStatus(for: .reminder)
        guard latestStatus == .fullAccess else {
            return ReminderSnapshot(status: .needsPermission, items: [])
        }

        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: endOfToday(), calendars: nil)
        return fetch { completion in
            let request = store.fetchReminders(matching: predicate) { result in
                completion(result.map { reminders in
                    reminders.prefix(3).map { ReminderItem(title: $0.title, dueText: dueText(for: $0)) }
                })
            }
            return { store.cancelFetchRequest(request) }
        }
    }

    static func fetch(
        timeoutSeconds: TimeInterval = 10,
        start: (@escaping ([ReminderItem]?) -> Void) -> (() -> Void)
    ) -> ReminderSnapshot {
        let semaphore = DispatchSemaphore(value: 0)
        let result = ReminderFetchResult()
        let cancel = start { items in
            result.complete(items)
            semaphore.signal()
        }
        guard semaphore.wait(timeout: .now() + timeoutSeconds) == .success else {
            _ = result.close()
            cancel()
            return .init(status: .unavailable, items: [])
        }
        guard let items = result.close() else { return .init(status: .unavailable, items: []) }
        return .init(status: .available, items: items)
    }

    private static func requestFullReminderAccess(_ store: EKEventStore) {
        PermissionPromptWaiter.assertOffMainThread()
        PermissionPromptWaiter.wait { done in
            store.requestFullAccessToReminders { _, _ in
                done()
            }
        }
    }

    private static func endOfToday() -> Date {
        let start = Calendar.current.startOfDay(for: Date())
        return Calendar.current.date(byAdding: .day, value: 1, to: start) ?? Date()
    }

    private static func dueText(for reminder: EKReminder) -> String? {
        guard let components = reminder.dueDateComponents else {
            return nil
        }

        if Calendar.current.isDateInToday(components.date ?? Date.distantPast) {
            return L10n.tr("Bugün")
        }

        return components.date.map {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .none
            return formatter.string(from: $0)
        }
    }
}

private final class ReminderFetchResult: @unchecked Sendable {
    private let lock = NSLock()
    private var active = true
    private var items: [ReminderItem]?

    func complete(_ items: [ReminderItem]?) {
        lock.lock()
        defer { lock.unlock() }
        if active { self.items = items }
    }

    func close() -> [ReminderItem]? {
        lock.lock()
        defer { lock.unlock() }
        active = false
        return items
    }
}
