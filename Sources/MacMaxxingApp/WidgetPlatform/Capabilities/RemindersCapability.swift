@preconcurrency import EventKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

struct ReminderRecord: Equatable, Sendable {
    let id: String
    let title: String
    let dueDate: Date?
    /// EventKit priority: 1...4 high, 5 medium, 6...9 low, 0 none.
    let priority: Int
}

/// The reminders store behind `reminders.list`. Tests inject a fake; no test touches EventKit.
protocol ReminderSource: Sendable {
    func accessStatus() -> CalendarAccessStatus
    func requestAccess() async -> CalendarAccessStatus
    /// Incomplete reminders due by the end of `day`'s calendar day (overdue ones included);
    /// nil when the store did not answer in time.
    func incompleteReminders(dueBeforeEndOf day: Date) async -> [ReminderRecord]?
}

/// `reminders.list` — today's open reminders.
///
/// Methods:
/// - `today()` → `{status: "ok" | "needsAccess" | "denied" | "unavailable", items: [{id, title,
///   dueText, priority: "high" | "medium" | "low" | "none", priorityLabel}]}`; at most 50 items,
///   ordered by due date. `unavailable` means the store did not answer in time.
/// - `requestAccess()` → `{status}`.
final class RemindersCapability: WidgetCapability, @unchecked Sendable {
    static let name = "reminders.list"
    static let version = 1
    static let permission: WidgetPackageCapability? = .reminders
    /// `requestAccess` shows a system prompt; `today` stays available to refresh timers.
    static let userActionMethods: Set<String> = ["requestAccess"]
    static let runsOnlyWhileDashboardVisible = true
    static let maximumItems = 50

    private let source: any ReminderSource
    private let clock: @Sendable () -> Date

    init(source: any ReminderSource = EventKitReminderSource(), clock: @escaping @Sendable () -> Date = Date.init) {
        self.source = source
        self.clock = clock
    }

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "today":
            return await today()
        case "requestAccess":
            return .object(["status": .string(await source.requestAccess().rawValue)])
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    /// The access status and the typed reminders behind `today`, for the host-side native detail.
    /// Never exposed through the capability bridge.
    struct Snapshot: Equatable, Sendable {
        enum Status: String, Sendable { case ok, needsAccess, denied, unavailable }
        let status: Status
        let items: [ReminderRecord]
        let now: Date
    }

    func latestSnapshot() async -> Snapshot {
        let now = clock()
        let access = source.accessStatus()
        guard access == .ok else {
            return Snapshot(status: Snapshot.Status(rawValue: access.rawValue) ?? .denied, items: [], now: now)
        }
        guard let records = await source.incompleteReminders(dueBeforeEndOf: now) else {
            return Snapshot(status: .unavailable, items: [], now: now)
        }
        let sorted = records.sorted { lhs, rhs in
            switch (lhs.dueDate, rhs.dueDate) {
            case let (left?, right?) where left != right: return left < right
            case (nil, _?): return false
            case (_?, nil): return true
            default: return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        }
        return Snapshot(status: .ok, items: Array(sorted.prefix(Self.maximumItems)), now: now)
    }

    private func today() async -> JSONValue {
        let snapshot = await latestSnapshot()
        guard snapshot.status == .ok else {
            return .object(["status": .string(snapshot.status.rawValue), "items": .array([])])
        }
        return .object([
            "status": .string("ok"),
            "items": .array(snapshot.items.map { Self.value($0, now: snapshot.now) })
        ])
    }

    static func value(_ record: ReminderRecord, now: Date) -> JSONValue {
        let level = priority(record.priority)
        return .object([
            "id": .string(record.id),
            "title": .string(record.title),
            "dueText": .string(dueText(record.dueDate, now: now) ?? ""),
            "priority": .string(level.key),
            "priorityLabel": .string(level.label)
        ])
    }

    static func priority(_ value: Int) -> (key: String, label: String) {
        switch value {
        case 1...4: return ("high", L10n.tr("Yüksek"))
        case 5: return ("medium", L10n.tr("Orta"))
        case 6...9: return ("low", L10n.tr("Düşük"))
        default: return ("none", L10n.tr("Öncelik yok"))
        }
    }

    static func dueText(_ date: Date?, now: Date, calendar: Calendar = .current) -> String? {
        guard let date else { return nil }
        if calendar.isDate(date, inSameDayAs: now) { return L10n.tr("Bugün") }
        let formatter = DateFormatter()
        formatter.locale = L10n.currentLocale
        formatter.dateStyle = .short
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }
}

/// EventKit-backed source.
final class EventKitReminderSource: ReminderSource, @unchecked Sendable {
    private let store = EKEventStore()
    private let timeout: TimeInterval = 10

    func accessStatus() -> CalendarAccessStatus {
        EventKitCalendarSource.status(EKEventStore.authorizationStatus(for: .reminder))
    }

    func requestAccess() async -> CalendarAccessStatus {
        let current = EKEventStore.authorizationStatus(for: .reminder)
        if current == .notDetermined || current == .writeOnly {
            _ = try? await store.requestFullAccessToReminders()
        }
        return accessStatus()
    }

    func incompleteReminders(dueBeforeEndOf day: Date) async -> [ReminderRecord]? {
        let start = Calendar.current.startOfDay(for: day)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? day
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        let store = store
        let timeout = timeout
        return await withCheckedContinuation { (continuation: CheckedContinuation<[ReminderRecord]?, Never>) in
            let gate = ResumeOnce(continuation)
            let request = store.fetchReminders(matching: predicate) { reminders in
                gate.resume(reminders.map { items in
                    items.map { reminder in
                        ReminderRecord(
                            id: reminder.calendarItemIdentifier,
                            title: reminder.title ?? "",
                            dueDate: reminder.dueDateComponents?.date,
                            priority: reminder.priority
                        )
                    }
                })
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if gate.resume(nil) { store.cancelFetchRequest(request) }
            }
        }
    }
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[ReminderRecord]?, Never>?

    init(_ continuation: CheckedContinuation<[ReminderRecord]?, Never>) {
        self.continuation = continuation
    }

    /// True when this call resumed the continuation.
    @discardableResult
    func resume(_ value: [ReminderRecord]?) -> Bool {
        let pending = lock.withLock { () -> CheckedContinuation<[ReminderRecord]?, Never>? in
            defer { continuation = nil }
            return continuation
        }
        guard let pending else { return false }
        pending.resume(returning: value)
        return true
    }
}
