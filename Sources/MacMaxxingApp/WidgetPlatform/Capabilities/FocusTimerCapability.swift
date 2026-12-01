import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `focus.timer` — the app-wide Pomodoro timer (`FocusTimerService`).
///
/// Methods:
/// - `snapshot()` → `{phase: "focus"|"shortBreak"|"longBreak", runState: "idle"|"running"|"paused",
///   remainingSeconds, totalSeconds, endsAt (epoch seconds or null), progress (0…100 elapsed),
///   completedInCycle, completedToday, minutesToday, hourly: [{label: "09", value: n}] (hours with
///   finished sessions today up to the current hour), config: {focusMinutes, shortBreakMinutes,
///   longBreakMinutes, sessionsBeforeLongBreak, autoStartBreaks, notifications}}`.
/// - `start({minutes?})` starts a fresh focus interval (1…180 min, the configured length by default).
/// - `pause()`, `resume()` (continues a paused phase or starts the waiting one), `reset()`, `skip()`.
/// - `configure({focusMinutes?, shortBreakMinutes?, longBreakMinutes?, sessionsBeforeLongBreak?,
///   autoStartBreaks?, notifications?})`: saved by the service (it outlives the widget).
/// - Event `changed` (snapshot payload) on every state change.
/// The service keeps running when no widget uses the capability; the capability only mirrors it.
final class FocusTimerCapability: WidgetCapability, @unchecked Sendable {
    static let name = "focus.timer"
    static let version = 1
    static let permission: WidgetPackageCapability? = .notifications
    static let userActionMethods: Set<String> = ["start", "pause", "resume", "reset", "skip", "configure"]

    private let service: @MainActor () -> FocusTimerService
    private let lock = NSLock()
    private var events: (any WidgetCapabilityEventSink)?
    private var observerToken: UUID?

    init(service: @escaping @MainActor () -> FocusTimerService = { FocusTimerService.shared }) {
        self.service = service
    }

    func attach(events: any WidgetCapabilityEventSink) {
        lock.withLock { self.events = events }
    }

    func start() async {
        let alreadyObserving = lock.withLock { observerToken != nil }
        guard !alreadyObserving else { return }
        let service = self.service
        let token = await MainActor.run {
            service().addObserver { [weak self] in self?.emitChanged() }
        }
        lock.withLock { observerToken = token }
    }

    func stop() async {
        guard let token = lock.withLock({ () -> UUID? in
            defer { observerToken = nil }
            return observerToken
        }) else { return }
        let service = self.service
        await MainActor.run { service().removeObserver(token) }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        let service = self.service
        switch method {
        case "snapshot":
            break
        case "start":
            var minutes: Int?
            if let raw = arguments["minutes"], raw != .null {
                guard let number = raw.doubleValue, number.isFinite, number >= 1 else {
                    throw OfficialStatusCapabilityError.invalidArguments("minutes must be a number of at least 1")
                }
                minutes = Int(number.rounded())
            }
            await MainActor.run { service().start(minutes: minutes) }
        case "pause":
            await MainActor.run { service().pause() }
        case "resume":
            await MainActor.run { service().resume() }
        case "reset":
            await MainActor.run { service().reset() }
        case "skip":
            await MainActor.run { service().skip() }
        case "configure":
            guard case .object = arguments else {
                throw OfficialStatusCapabilityError.invalidArguments("configure expects an object")
            }
            await MainActor.run { service().configure(arguments) }
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
        return await MainActor.run { Self.payload(service().snapshot(), now: Date()) }
    }

    private func emitChanged() {
        let sink = lock.withLock { events }
        guard let sink else { return }
        let service = self.service
        Task { @MainActor in
            sink.emit(Self.name, event: "changed", payload: Self.payload(service().snapshot(), now: Date()))
        }
    }

    static func payload(_ snapshot: FocusTimerSnapshot, now: Date, hourlyLimit: Int = 8,
                        calendar: Calendar = .current) -> JSONValue {
        let phase: String = snapshot.phase.rawValue
        // Hours with finished sessions, up to the current hour; the last `hourlyLimit` are shown.
        // The same calendar the snapshot was bucketed with, so hours line up in every time zone.
        let currentHour = calendar.component(.hour, from: now)
        let firstHour = snapshot.hourlyToday.firstIndex { $0 > 0 }
        var hourly: [JSONValue] = []
        if let firstHour {
            let lastHour = max(currentHour, snapshot.hourlyToday.lastIndex { $0 > 0 } ?? currentHour)
            let from = max(firstHour, lastHour - hourlyLimit + 1)
            for hour in from...lastHour {
                hourly.append(.object([
                    "label": .string(String(format: "%02d", hour)),
                    "value": .number(Double(snapshot.hourlyToday[hour]))
                ]))
            }
        }
        return .object([
            "phase": .string(phase),
            "runState": .string(snapshot.runState.rawValue),
            "remainingSeconds": .number(Double(snapshot.remainingSeconds)),
            "totalSeconds": .number(Double(snapshot.totalSeconds)),
            "endsAt": snapshot.endsAt.map { .number($0.timeIntervalSince1970.rounded(.down)) } ?? .null,
            "progress": .number((snapshot.progress * 100).rounded()),
            "completedInCycle": .number(Double(snapshot.completedInCycle)),
            "completedToday": .number(Double(snapshot.completedToday)),
            "minutesToday": .number(Double(snapshot.minutesToday)),
            "hourly": .array(hourly),
            "config": snapshot.config.json
        ])
    }
}
