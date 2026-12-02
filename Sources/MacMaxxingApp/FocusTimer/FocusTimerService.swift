import Foundation
import MacMaxxingCore
import SwiftUI

/// Pomodoro phases. `focus` is the work interval; the two breaks follow it.
enum FocusPhase: String, Sendable, Equatable {
    case focus, shortBreak, longBreak

    var activitySymbol: String { self == .focus ? "timer" : "cup.and.saucer.fill" }

    var tint: Color {
        switch self {
        case .focus: return Color(red: 1.0, green: 0.42, blue: 0.30)
        case .shortBreak: return Color(red: 0.19, green: 0.82, blue: 0.45)
        case .longBreak: return Color(red: 0.25, green: 0.62, blue: 1.0)
        }
    }

    var title: String {
        switch self {
        case .focus: return L10n.tr("Odak")
        case .shortBreak: return L10n.tr("Kısa mola")
        case .longBreak: return L10n.tr("Uzun mola")
        }
    }
}

enum FocusRunState: String, Sendable, Equatable {
    case idle, running, paused
}

/// The user's timer settings. Kept by the service (not by a widget), so the timer works with no widget placed.
struct FocusTimerConfig: Equatable, Sendable {
    static let focusRange = 1...180
    static let shortBreakRange = 1...60
    static let longBreakRange = 1...90
    static let sessionsRange = 2...12

    var focusMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15
    var sessionsBeforeLongBreak = 4
    var autoStartBreaks = true
    var notifications = true

    init() {}

    init(config: JSONValue?) {
        var result = Self()
        result.apply(config)
        self = result
    }

    /// Merges the keys present in `config` (a missing or invalid key keeps the current value) and clamps.
    mutating func apply(_ config: JSONValue?) {
        func integer(_ key: String) -> Int? {
            guard let number = config?[key]?.doubleValue, number.isFinite else { return nil }
            return Int(number.rounded())
        }
        func flag(_ key: String) -> Bool? {
            if case .bool(let value)? = config?[key] { return value }
            return nil
        }
        focusMinutes = Self.clamp(integer("focusMinutes") ?? focusMinutes, Self.focusRange)
        shortBreakMinutes = Self.clamp(integer("shortBreakMinutes") ?? shortBreakMinutes, Self.shortBreakRange)
        longBreakMinutes = Self.clamp(integer("longBreakMinutes") ?? longBreakMinutes, Self.longBreakRange)
        sessionsBeforeLongBreak = Self.clamp(integer("sessionsBeforeLongBreak") ?? sessionsBeforeLongBreak, Self.sessionsRange)
        autoStartBreaks = flag("autoStartBreaks") ?? autoStartBreaks
        notifications = flag("notifications") ?? notifications
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    func minutes(for phase: FocusPhase) -> Int {
        switch phase {
        case .focus: return focusMinutes
        case .shortBreak: return shortBreakMinutes
        case .longBreak: return longBreakMinutes
        }
    }

    var json: JSONValue {
        .object([
            "focusMinutes": .number(Double(focusMinutes)),
            "shortBreakMinutes": .number(Double(shortBreakMinutes)),
            "longBreakMinutes": .number(Double(longBreakMinutes)),
            "sessionsBeforeLongBreak": .number(Double(sessionsBeforeLongBreak)),
            "autoStartBreaks": .bool(autoStartBreaks),
            "notifications": .bool(notifications)
        ])
    }
}

/// One completed focus session.
struct FocusSessionRecord: Codable, Equatable, Sendable {
    var endedAt: Date
    var minutes: Int
}

protocol FocusSessionStoring: Sendable {
    func load() -> [FocusSessionRecord]
    func save(_ records: [FocusSessionRecord])
}

/// Sessions as a small JSON file in Application Support, written with the app's private file writer.
final class FileFocusSessionStore: FocusSessionStoring, @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()

    init(url: URL) {
        self.url = url
    }

    static var defaultURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("MacMaxxing/FocusTimer/sessions.json")
    }

    func load() -> [FocusSessionRecord] {
        lock.withLock {
            guard let data = try? BoundedFileReader.read(url, maximumBytes: 1_024 * 1_024) else { return [] }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            return (try? decoder.decode([FocusSessionRecord].self, from: data)) ?? []
        }
    }

    func save(_ records: [FocusSessionRecord]) {
        lock.withLock {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            guard let data = try? encoder.encode(records) else { return }
            try? PrivateFileWriter.write(data, to: url)
        }
    }
}

/// What the timer looks like right now. `remainingSeconds` is exact for the instant it was read.
struct FocusTimerSnapshot: Equatable, Sendable {
    var phase: FocusPhase
    var runState: FocusRunState
    var totalSeconds: Int
    var remainingSeconds: Int
    var endsAt: Date?
    /// Focus sessions completed since the last long break.
    var completedInCycle: Int
    var completedToday: Int
    var minutesToday: Int
    /// Completed sessions per hour of today (24 entries, index = hour).
    var hourlyToday: [Int]
    var config: FocusTimerConfig

    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return min(max(1 - Double(remainingSeconds) / Double(totalSeconds), 0), 1)
    }
}

/// The Pomodoro state machine. App-wide: it keeps counting while the panel is closed and no widget is placed.
///
/// Time comes from the injected `now` clock; the real ticker only wakes the service up at the end of
/// the running phase (`tick()`), so tests drive it by advancing their clock and calling `tick()`.
@MainActor
final class FocusTimerService {
    static let activityID = "focus-timer"

    static let shared = FocusTimerService()

    private let now: @Sendable () -> Date
    private let store: any FocusSessionStoring
    private let calendar: Calendar
    private let loadConfig: @MainActor () -> JSONValue?
    private let saveConfig: @MainActor (JSONValue) -> Void
    private let postActivity: @MainActor (LiveActivity) -> Void
    private let endActivity: @MainActor (String) -> Void
    private let notify: @MainActor (_ title: String, _ body: String) -> Void
    private let schedulesTicker: Bool

    private(set) var config: FocusTimerConfig
    private(set) var phase: FocusPhase = .focus
    private(set) var runState: FocusRunState = .idle
    private var totalSeconds: Int
    private var pausedRemaining: Int
    private var endsAt: Date?
    private var completedInCycle = 0
    private var records: [FocusSessionRecord]
    private var ticker: Task<Void, Never>?
    private var observers: [UUID: @MainActor () -> Void] = [:]

    init(
        now: @escaping @Sendable () -> Date = Date.init,
        store: any FocusSessionStoring = FileFocusSessionStore(url: FileFocusSessionStore.defaultURL),
        calendar: Calendar = .current,
        loadConfig: @escaping @MainActor () -> JSONValue? = {
            CapabilityConfigStore(defaults: AppPreferences.shared).config(for: FocusTimerCapability.name)
        },
        saveConfig: @escaping @MainActor (JSONValue) -> Void = {
            CapabilityConfigStore(defaults: AppPreferences.shared).setConfig($0, for: FocusTimerCapability.name)
        },
        postActivity: @escaping @MainActor (LiveActivity) -> Void = { LiveActivityCenter.shared.post($0) },
        endActivity: @escaping @MainActor (String) -> Void = { LiveActivityCenter.shared.end(id: $0) },
        notify: @escaping @MainActor (String, String) -> Void = { title, body in
            FocusTimerNotifier.shared.send(title: title, body: body)
        },
        schedulesTicker: Bool = true
    ) {
        self.now = now
        self.store = store
        self.calendar = calendar
        self.loadConfig = loadConfig
        self.saveConfig = saveConfig
        self.postActivity = postActivity
        self.endActivity = endActivity
        self.notify = notify
        self.schedulesTicker = schedulesTicker
        let config = FocusTimerConfig(config: loadConfig())
        self.config = config
        self.totalSeconds = config.focusMinutes * 60
        self.pausedRemaining = config.focusMinutes * 60
        self.records = Self.pruned(store.load(), now: now(), calendar: calendar)
    }

    // MARK: Observation

    @discardableResult
    func addObserver(_ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    // MARK: Snapshot

    func snapshot() -> FocusTimerSnapshot {
        let current = now()
        let remaining: Int
        switch runState {
        case .idle: remaining = totalSeconds
        case .paused: remaining = pausedRemaining
        case .running: remaining = max(0, Int((endsAt ?? current).timeIntervalSince(current).rounded(.up)))
        }
        let today = todayRecords(at: current)
        var hourly = [Int](repeating: 0, count: 24)
        for record in today { hourly[calendar.component(.hour, from: record.endedAt)] += 1 }
        return FocusTimerSnapshot(
            phase: phase,
            runState: runState,
            totalSeconds: totalSeconds,
            remainingSeconds: remaining,
            endsAt: runState == .running ? endsAt : nil,
            completedInCycle: completedInCycle,
            completedToday: today.count,
            minutesToday: today.reduce(0) { $0 + $1.minutes },
            hourlyToday: hourly,
            config: config
        )
    }

    // MARK: Commands

    /// Starts a fresh focus interval of `minutes` (the configured length when nil).
    func start(minutes: Int? = nil) {
        let length = min(max(minutes ?? config.focusMinutes, 1), Self.maximumMinutes)
        phase = .focus
        totalSeconds = length * 60
        begin()
    }

    func pause() {
        guard runState == .running, let endsAt else { return }
        pausedRemaining = max(1, Int(endsAt.timeIntervalSince(now()).rounded(.up)))
        self.endsAt = nil
        runState = .paused
        changed()
    }

    /// Continues a paused phase, or starts the waiting phase of an idle timer.
    func resume() {
        switch runState {
        case .paused:
            endsAt = now().addingTimeInterval(Double(pausedRemaining))
            runState = .running
            changed()
        case .idle:
            begin()
        case .running:
            break
        }
    }

    /// Stops everything and returns to a fresh focus interval; today's finished sessions stay.
    func reset() {
        phase = .focus
        completedInCycle = 0
        prepare(phase: .focus)
        changed()
    }

    /// Ends the current phase early. A skipped focus interval does not count as a session.
    func skip() {
        advance(completed: false)
    }

    func configure(_ update: JSONValue) {
        var next = config
        next.apply(update)
        guard next != config else { return }
        config = next
        saveConfig(next.json)
        if runState == .idle {
            totalSeconds = next.minutes(for: phase) * 60
        }
        changed()
    }

    /// Called by the ticker at the end of the running phase; also by tests after moving their clock.
    func tick() {
        guard runState == .running, let endsAt, now() >= endsAt else { return }
        advance(completed: true)
    }

    // MARK: State machine

    static let maximumMinutes = 180

    private func begin() {
        runState = .running
        endsAt = now().addingTimeInterval(Double(totalSeconds))
        pausedRemaining = totalSeconds
        changed()
    }

    private func prepare(phase: FocusPhase) {
        self.phase = phase
        totalSeconds = config.minutes(for: phase) * 60
        pausedRemaining = totalSeconds
        endsAt = nil
        runState = .idle
    }

    private func advance(completed: Bool) {
        if completed { IslandFeedback.play(.timerEnd) }
        switch phase {
        case .focus:
            if completed {
                let minutes = max(1, Int((Double(totalSeconds) / 60).rounded()))
                records.append(FocusSessionRecord(endedAt: now(), minutes: minutes))
                records = Self.pruned(records, now: now(), calendar: calendar)
                store.save(records)
                completedInCycle += 1
            }
            let next: FocusPhase = completedInCycle >= config.sessionsBeforeLongBreak ? .longBreak : .shortBreak
            if completed, config.notifications {
                notify(
                    L10n.tr("Odak seansı tamamlandı"),
                    next == .longBreak ? L10n.tr("Uzun mola zamanı") : L10n.tr("Kısa mola zamanı")
                )
            }
            prepare(phase: next)
            if config.autoStartBreaks { begin() } else { changed() }
        case .shortBreak, .longBreak:
            if phase == .longBreak { completedInCycle = 0 }
            if completed, config.notifications {
                notify(L10n.tr("Mola bitti"), L10n.tr("Yeni bir odak seansına hazır mısın?"))
            }
            prepare(phase: .focus)
            changed()
        }
    }

    // MARK: Side effects

    private func changed() {
        syncActivity()
        scheduleTicker()
        for observer in observers.values { observer() }
    }

    private func syncActivity() {
        guard let activity = LiveActivityTimersSource.focusActivity(for: snapshot()) else {
            endActivity(Self.activityID)
            return
        }
        postActivity(activity)
    }

    private func scheduleTicker() {
        ticker?.cancel()
        ticker = nil
        guard schedulesTicker, runState == .running, let endsAt else { return }
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let wait = max(0.05, endsAt.timeIntervalSince(self.now()) + 0.05)
                try? await Task.sleep(for: .seconds(min(wait, 30)))
                guard !Task.isCancelled else { return }
                self.tick()
                if self.runState != .running || self.endsAt != endsAt { return }
            }
        }
    }

    // MARK: Records

    private func todayRecords(at date: Date) -> [FocusSessionRecord] {
        records.filter { calendar.isDate($0.endedAt, inSameDayAs: date) }
    }

    /// Keeps the last 60 days; future-dated entries (a clock change) are dropped.
    static func pruned(_ records: [FocusSessionRecord], now: Date, calendar: Calendar) -> [FocusSessionRecord] {
        let cutoff = calendar.date(byAdding: .day, value: -60, to: now) ?? now.addingTimeInterval(-60 * 86_400)
        return records.filter { $0.endedAt >= cutoff && $0.endedAt <= now.addingTimeInterval(60) }
    }
}

/// Phase-end notifications. Reuses the app's notification helper.
@MainActor
final class FocusTimerNotifier {
    static let shared = FocusTimerNotifier()
    private let service = AwakeNotificationService()

    func send(title: String, body: String) {
        service.send(title: title, body: body, identifier: "focus-timer-\(UUID().uuidString)")
    }
}
