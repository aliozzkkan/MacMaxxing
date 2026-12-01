import EventKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

enum CalendarAccessStatus: String, Sendable {
    case ok
    case needsAccess
    case denied
}

struct CalendarEventRecord: Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    /// `RRGGBB` of the event's calendar.
    let colorHex: String?
    let meetingURL: URL?
}

/// The calendar store behind `calendar.events`. Tests inject a fake; no test touches EventKit.
protocol CalendarEventSource: Sendable {
    func accessStatus() -> CalendarAccessStatus
    func requestAccess() async -> CalendarAccessStatus
    /// Events overlapping `from..<to`.
    func events(from: Date, to: Date) async -> [CalendarEventRecord]
    /// Calls `handler` whenever the store's events change; `nil` stops observing. Default: never.
    func setChangeHandler(_ handler: (@Sendable () -> Void)?)
}

extension CalendarEventSource {
    func setChangeHandler(_ handler: (@Sendable () -> Void)?) {}
}

/// `calendar.events` — upcoming calendar events and joining their meeting link.
///
/// Methods:
/// - `upcoming({hours: 1...168 (default 24), includeEnded: Bool (default false)})` →
///   `{status: "ok" | "needsAccess" | "denied", events: [{id, title, start, end, timeRange,
///   calendarColor, meetingURL?, service?}]}`. `start`/`end` are epoch seconds. Without access the
///   call answers with the status and no events; it never throws for a missing permission.
///   `includeEnded` also returns today's events that already ended.
/// - `requestAccess()` → `{status}`; shows the system prompt when access was never asked.
/// - `join({id})` → `{opened: Bool}`: opens the event's meeting link (`userActionMethods`).
/// - `openPrivacySettings()` → `{opened: Bool}`: opens System Settings > Privacy > Calendars
///   (`userActionMethods`), for the denied state.
///
/// Events: `changed` `{}` when the calendar store reports a change (EKEventStoreChanged).
final class CalendarEventsCapability: WidgetCapability, @unchecked Sendable {
    static let name = "calendar.events"
    static let version = 1
    static let permission: WidgetPackageCapability? = .calendar
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = ["join", "openPrivacySettings"]
    static let hoursRange = 1...168

    private let source: any CalendarEventSource
    private let opener: any ExternalURLOpening
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var joinLinks: [String: URL] = [:]
    private let relay = CapabilityEventRelay()
    static let privacySettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")

    init(
        source: any CalendarEventSource = EventKitCalendarSource(),
        opener: any ExternalURLOpening = WorkspaceURLOpener(),
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.source = source
        self.opener = opener
        self.clock = clock
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    func start() async {
        let relay = self.relay
        source.setChangeHandler { relay.emit(Self.name, "changed", .object([:])) }
    }

    func stop() async {
        source.setChangeHandler(nil)
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "upcoming":
            let hours = try OfficialStatusJSON.clampedInteger(arguments, key: "hours", default: 24, range: Self.hoursRange)
            let includeEnded = try OfficialStatusJSON.bool(arguments, key: "includeEnded", default: false)
            return await upcoming(hours: hours, includeEnded: includeEnded)
        case "requestAccess":
            let status = await source.requestAccess()
            return .object(["status": .string(status.rawValue)])
        case "join":
            let id = try OfficialStatusJSON.requiredString(arguments, key: "id")
            guard let url = lock.withLock({ joinLinks[id] }) else { throw OfficialStatusCapabilityError.unknownItem }
            let opened = await opener.open(url)
            return .object(["opened": .bool(opened)])
        case "openPrivacySettings":
            guard let url = Self.privacySettingsURL else { return .object(["opened": .bool(false)]) }
            return .object(["opened": .bool(await opener.open(url))])
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    /// The access status and the typed events behind `upcoming`, for the host-side native details.
    /// Never exposed through the capability bridge.
    struct Snapshot: Equatable, Sendable {
        let status: CalendarAccessStatus
        let events: [CalendarEventRecord]
    }

    func latestSnapshot(hours: Int = 24, includeEnded: Bool = false) async -> Snapshot {
        let status = source.accessStatus()
        guard status == .ok else { return Snapshot(status: status, events: []) }
        let now = clock()
        let windowStart = includeEnded ? Calendar.current.startOfDay(for: now) : now
        let windowEnd = now.addingTimeInterval(Double(hours) * 3_600)
        let records = await source.events(from: windowStart, to: windowEnd)
            .filter { !$0.isAllDay && $0.start < windowEnd && (includeEnded || $0.end > now) }
            .sorted { $0.start < $1.start }
        lock.withLock {
            joinLinks = Dictionary(
                records.compactMap { record in record.meetingURL.map { (record.id, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        }
        return Snapshot(status: .ok, events: records)
    }

    private func upcoming(hours: Int, includeEnded: Bool) async -> JSONValue {
        let snapshot = await latestSnapshot(hours: hours, includeEnded: includeEnded)
        guard snapshot.status == .ok else {
            return .object(["status": .string(snapshot.status.rawValue), "events": .array([])])
        }
        return .object([
            "status": .string("ok"),
            "events": .array(snapshot.events.map(Self.value))
        ])
    }

    static func value(_ record: CalendarEventRecord) -> JSONValue {
        var fields: [String: JSONValue] = [
            "id": .string(record.id),
            "title": .string(record.title),
            "start": OfficialStatusJSON.number(record.start),
            "end": OfficialStatusJSON.number(record.end),
            "timeRange": .string(timeRange(start: record.start, end: record.end)),
            "calendarColor": .string(record.colorHex ?? "")
        ]
        if let url = record.meetingURL {
            fields["meetingURL"] = .string(url.absoluteString)
            if let service = service(for: url) { fields["service"] = .string(service) }
        }
        return .object(fields)
    }

    static func timeRange(start: Date, end: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.currentLocale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return "\(formatter.string(from: start)) – \(formatter.string(from: end))"
    }

    /// A brand name for the known meeting hosts, else the bare host.
    static func service(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        if host == "meet.google.com" { return "Google Meet" }
        if host == "zoom.us" || host.hasSuffix(".zoom.us") { return "Zoom" }
        if host == "teams.microsoft.com" { return "Microsoft Teams" }
        if host == "webex.com" || host.hasSuffix(".webex.com") { return "Webex" }
        if host.hasPrefix("discord") { return "Discord" }
        return host
    }
}

/// EventKit-backed source. The system prompt is shown by `requestAccess` only.
final class EventKitCalendarSource: CalendarEventSource, @unchecked Sendable {
    private let store = EKEventStore()
    private let observerLock = NSLock()
    private var observer: (any NSObjectProtocol)?

    func setChangeHandler(_ handler: (@Sendable () -> Void)?) {
        let token = handler.map { handler in
            NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: nil) { _ in handler() }
        }
        let old = observerLock.withLock { () -> (any NSObjectProtocol)? in
            let previous = observer
            observer = token
            return previous
        }
        if let old { NotificationCenter.default.removeObserver(old) }
    }

    func accessStatus() -> CalendarAccessStatus {
        Self.status(EKEventStore.authorizationStatus(for: .event))
    }

    func requestAccess() async -> CalendarAccessStatus {
        let current = EKEventStore.authorizationStatus(for: .event)
        if current == .notDetermined || current == .writeOnly {
            _ = try? await store.requestFullAccessToEvents()
        }
        return accessStatus()
    }

    func events(from: Date, to: Date) async -> [CalendarEventRecord] {
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: predicate).map { event in
            let start = event.startDate ?? from
            return CalendarEventRecord(
                id: "\(event.eventIdentifier ?? event.calendarItemIdentifier)@\(Int(start.timeIntervalSince1970))",
                title: event.title ?? "",
                start: start,
                end: event.endDate ?? start,
                isAllDay: event.isAllDay,
                colorHex: event.calendar.flatMap { Self.hex($0.cgColor) },
                meetingURL: MeetingURLDetector.firstURL(in: [event.url?.absoluteString, event.location, event.notes])
            )
        }
    }

    static func status(_ status: EKAuthorizationStatus) -> CalendarAccessStatus {
        switch status {
        case .fullAccess: return .ok
        case .notDetermined, .writeOnly: return .needsAccess
        default: return .denied
        }
    }

    private static func hex(_ color: CGColor) -> String? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let rgb = color.converted(to: space, intent: .defaultIntent, options: nil),
              let c = rgb.components, c.count >= 3 else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(c[0]), byte(c[1]), byte(c[2]))
    }
}
