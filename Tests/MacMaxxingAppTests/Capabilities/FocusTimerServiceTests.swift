import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ value: Date) { self.value = value }
    var now: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
}

private final class MemorySessionStore: FocusSessionStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var records: [FocusSessionRecord]
    private(set) var saves = 0
    init(_ records: [FocusSessionRecord] = []) { self.records = records }
    func load() -> [FocusSessionRecord] { lock.withLock { records } }
    func save(_ records: [FocusSessionRecord]) {
        lock.withLock {
            self.records = records
            saves += 1
        }
    }
}

@MainActor
private final class Harness {
    let clock: TestClock
    let store: MemorySessionStore
    var savedConfig: JSONValue?
    var posted: [LiveActivity] = []
    var ended: [String] = []
    var notifications: [(String, String)] = []
    var calendar: Calendar
    private(set) var service: FocusTimerService!

    init(start: Date = Date(timeIntervalSince1970: 1_790_000_000), records: [FocusSessionRecord] = [], config: JSONValue? = nil) {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        calendar = utc
        clock = TestClock(start)
        store = MemorySessionStore(records)
        savedConfig = config
        service = FocusTimerService(
            now: { [clock] in clock.now },
            store: store,
            calendar: utc,
            loadConfig: { [unowned self] in self.savedConfig },
            saveConfig: { [unowned self] in self.savedConfig = $0 },
            postActivity: { [unowned self] in self.posted.append($0) },
            endActivity: { [unowned self] in self.ended.append($0) },
            notify: { [unowned self] title, body in self.notifications.append((title, body)) },
            schedulesTicker: false
        )
    }

    /// Moves the clock past the running phase and lets the service notice.
    func finishPhase() {
        clock.advance(Double(service.snapshot().remainingSeconds) + 1)
        service.tick()
    }
}

@MainActor
final class FocusTimerServiceTests: LocalizedTestCase {
    func testStartRunsAFocusIntervalAndPostsTheLiveActivity() {
        let h = Harness()
        XCTAssertEqual(h.service.snapshot().runState, .idle)
        XCTAssertEqual(h.service.snapshot().remainingSeconds, 25 * 60)

        h.service.start()
        let snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.runState, .running)
        XCTAssertEqual(snapshot.phase, .focus)
        XCTAssertEqual(snapshot.remainingSeconds, 25 * 60)
        XCTAssertEqual(snapshot.endsAt, h.clock.now.addingTimeInterval(25 * 60))

        let activity = h.posted.last
        XCTAssertEqual(activity?.id, "focus-timer")
        XCTAssertEqual(activity?.kind, .timers)
        XCTAssertEqual(activity?.priority, 15)
        XCTAssertEqual(activity?.leading, .symbol("timer"))
        XCTAssertEqual(activity?.trailing, .countdown(to: snapshot.endsAt!))
        XCTAssertNil(activity?.expiresAt)
        XCTAssertEqual(activity?.tint, FocusPhase.focus.tint)
        XCTAssertFalse(activity?.accessibilityLabel.isEmpty ?? true)
    }

    func testStartAcceptsACustomLengthAndClampsIt() {
        let h = Harness()
        h.service.start(minutes: 50)
        XCTAssertEqual(h.service.snapshot().totalSeconds, 50 * 60)
        h.service.start(minutes: 9_999)
        XCTAssertEqual(h.service.snapshot().totalSeconds, 180 * 60)
        h.service.start(minutes: 0)
        XCTAssertEqual(h.service.snapshot().totalSeconds, 60)
    }

    func testPauseKeepsTheRemainingTimeShowsItAsTextAndResumeContinues() {
        let h = Harness()
        h.service.start()
        h.clock.advance(10 * 60)
        h.service.pause()
        XCTAssertEqual(h.service.snapshot().runState, .paused)
        XCTAssertEqual(h.service.snapshot().remainingSeconds, 15 * 60)
        XCTAssertEqual(h.posted.last?.trailing, .text("15:00"), "a paused timer shows its remaining time")

        h.clock.advance(3_600)
        h.service.tick()
        XCTAssertEqual(h.service.snapshot().runState, .paused, "a paused timer never completes")
        XCTAssertEqual(h.service.snapshot().remainingSeconds, 15 * 60)

        let postedBefore = h.posted.count
        h.service.resume()
        XCTAssertEqual(h.service.snapshot().runState, .running)
        XCTAssertEqual(h.service.snapshot().endsAt, h.clock.now.addingTimeInterval(15 * 60))
        XCTAssertEqual(h.posted.count, postedBefore + 1)
    }

    func testTickBeforeTheEndDoesNothing() {
        let h = Harness()
        h.service.start()
        h.clock.advance(24 * 60)
        h.service.tick()
        XCTAssertEqual(h.service.snapshot().runState, .running)
        XCTAssertEqual(h.service.snapshot().phase, .focus)
        XCTAssertEqual(h.service.snapshot().completedToday, 0)
        XCTAssertTrue(h.notifications.isEmpty)
    }

    func testCompletedFocusIsRecordedNotifiedAndStartsTheShortBreak() {
        let h = Harness()
        h.service.start()
        h.finishPhase()
        let snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .shortBreak)
        XCTAssertEqual(snapshot.runState, .running, "breaks start by themselves by default")
        XCTAssertEqual(snapshot.totalSeconds, 5 * 60)
        XCTAssertEqual(snapshot.completedToday, 1)
        XCTAssertEqual(snapshot.minutesToday, 25)
        XCTAssertEqual(snapshot.completedInCycle, 1)
        XCTAssertEqual(h.notifications.count, 1)
        XCTAssertEqual(h.store.load().count, 1)
        XCTAssertEqual(h.posted.last?.tint, FocusPhase.shortBreak.tint)
    }

    func testBreakWaitsForTheUserWhenAutoStartIsOff() {
        let h = Harness(config: .object(["autoStartBreaks": .bool(false)]))
        h.service.start()
        h.finishPhase()
        var snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .shortBreak)
        XCTAssertEqual(snapshot.runState, .idle)
        XCTAssertNil(snapshot.endsAt)
        XCTAssertEqual(h.ended.last, "focus-timer")

        h.service.resume()
        snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.runState, .running)
        XCTAssertEqual(snapshot.remainingSeconds, 5 * 60)
    }

    func testFinishedBreakWaitsForTheNextFocus() {
        let h = Harness()
        h.service.start()
        h.finishPhase()
        h.finishPhase()
        let snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .focus)
        XCTAssertEqual(snapshot.runState, .idle)
        XCTAssertEqual(snapshot.remainingSeconds, 25 * 60)
        XCTAssertEqual(h.notifications.count, 2)
    }

    func testLongBreakAfterTheConfiguredSessionsThenTheCycleStartsOver() {
        let h = Harness(config: .object(["sessionsBeforeLongBreak": .number(2)]))
        h.service.start()
        h.finishPhase()
        XCTAssertEqual(h.service.snapshot().phase, .shortBreak)
        h.finishPhase()
        h.service.resume()
        XCTAssertEqual(h.service.snapshot().phase, .focus)
        h.finishPhase()
        var snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .longBreak)
        XCTAssertEqual(snapshot.totalSeconds, 15 * 60)
        XCTAssertEqual(snapshot.completedToday, 2)
        h.finishPhase()
        snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .focus)
        XCTAssertEqual(snapshot.completedInCycle, 0)
    }

    func testSkippedFocusIsNotCountedAndSkippedBreakReturnsToFocus() {
        let h = Harness()
        h.service.start()
        h.service.skip()
        var snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .shortBreak)
        XCTAssertEqual(snapshot.completedToday, 0)
        XCTAssertTrue(h.notifications.isEmpty, "a skip is not announced")
        XCTAssertTrue(h.store.load().isEmpty)

        h.service.skip()
        snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .focus)
        XCTAssertEqual(snapshot.runState, .idle)
    }

    func testResetReturnsToAFreshFocusButKeepsTodaysSessions() {
        let h = Harness()
        h.service.start()
        h.finishPhase()
        h.clock.advance(60)
        h.service.reset()
        let snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.phase, .focus)
        XCTAssertEqual(snapshot.runState, .idle)
        XCTAssertEqual(snapshot.completedInCycle, 0)
        XCTAssertEqual(snapshot.completedToday, 1)
        XCTAssertEqual(h.ended.last, "focus-timer")
    }

    func testResumeOnAnIdleFocusTimerStartsIt() {
        let h = Harness()
        h.service.resume()
        XCTAssertEqual(h.service.snapshot().runState, .running)
        XCTAssertEqual(h.service.snapshot().phase, .focus)
    }

    func testNotificationsCanBeSwitchedOff() {
        let h = Harness(config: .object(["notifications": .bool(false)]))
        h.service.start()
        h.finishPhase()
        XCTAssertTrue(h.notifications.isEmpty)
    }

    func testConfigureClampsPersistsAndResizesAnIdlePhase() {
        let h = Harness()
        h.service.configure(.object(["focusMinutes": .number(50), "shortBreakMinutes": .number(0), "sessionsBeforeLongBreak": .number(99)]))
        let config = h.service.config
        XCTAssertEqual(config.focusMinutes, 50)
        XCTAssertEqual(config.shortBreakMinutes, 1)
        XCTAssertEqual(config.sessionsBeforeLongBreak, 12)
        XCTAssertEqual(h.service.snapshot().remainingSeconds, 50 * 60, "an idle phase follows the new length")
        XCTAssertEqual(h.savedConfig?["focusMinutes"], .number(50))

        h.service.start()
        h.service.configure(.object(["focusMinutes": .number(10)]))
        XCTAssertEqual(h.service.snapshot().totalSeconds, 50 * 60, "a running phase keeps its length")
    }

    func testConfigIsReadBackFromTheSavedValue() {
        let h = Harness(config: .object(["focusMinutes": .number(40), "autoStartBreaks": .bool(false)]))
        XCTAssertEqual(h.service.config.focusMinutes, 40)
        XCTAssertFalse(h.service.config.autoStartBreaks)
        XCTAssertEqual(h.service.snapshot().remainingSeconds, 40 * 60)
    }

    func testTodaysSessionsPerHourComeOnlyFromRealRecords() {
        let start = Date(timeIntervalSince1970: 1_790_000_000) // 2026-09-21 14:13 UTC
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let noon = utc.date(bySettingHour: 9, minute: 5, second: 0, of: start)!
        let records = [
            FocusSessionRecord(endedAt: noon, minutes: 25),
            FocusSessionRecord(endedAt: noon.addingTimeInterval(1_800), minutes: 25),
            FocusSessionRecord(endedAt: noon.addingTimeInterval(3 * 3_600), minutes: 30),
            FocusSessionRecord(endedAt: start.addingTimeInterval(-2 * 86_400), minutes: 25)
        ]
        let h = Harness(start: start, records: records)
        let snapshot = h.service.snapshot()
        XCTAssertEqual(snapshot.completedToday, 3)
        XCTAssertEqual(snapshot.minutesToday, 80)
        XCTAssertEqual(snapshot.hourlyToday[9], 2)
        XCTAssertEqual(snapshot.hourlyToday[12], 1)
        XCTAssertEqual(snapshot.hourlyToday.reduce(0, +), 3)

        let payload = FocusTimerCapability.payload(snapshot, now: start, calendar: utc)
        guard case .array(let hourly)? = payload["hourly"] else { return XCTFail("no hourly") }
        XCTAssertEqual(hourly.first?["label"], .string("09"))
        XCTAssertEqual(hourly.first?["value"], .number(2))
        // Hours run up to the current hour (14:13 UTC), which has no session yet.
        XCTAssertEqual(hourly.last?["label"], .string("14"))
        XCTAssertEqual(hourly.last?["value"], .number(0))
    }

    func testNoSessionsMeansNoHourlyData() {
        let h = Harness()
        let payload = FocusTimerCapability.payload(h.service.snapshot(), now: h.clock.now, calendar: h.calendar)
        XCTAssertEqual(payload["hourly"], .array([]))
        XCTAssertEqual(payload["completedToday"], .number(0))
    }

    func testSessionsSurviveARestart() {
        let h = Harness()
        h.service.start()
        h.finishPhase()
        let restarted = Harness(start: h.clock.now, records: h.store.load())
        XCTAssertEqual(restarted.service.snapshot().completedToday, 1)
    }

    func testObserversAreToldAboutEveryChangeUntilRemoved() {
        let h = Harness()
        var count = 0
        let token = h.service.addObserver { count += 1 }
        h.service.start()
        h.service.pause()
        XCTAssertEqual(count, 2)
        h.service.removeObserver(token)
        h.service.resume()
        XCTAssertEqual(count, 2)
    }

    func testPrunedDropsOldAndFutureRecords() {
        let now = Date(timeIntervalSince1970: 1_790_000_000)
        let calendar = Calendar(identifier: .gregorian)
        let kept = FocusSessionRecord(endedAt: now.addingTimeInterval(-86_400), minutes: 25)
        let old = FocusSessionRecord(endedAt: now.addingTimeInterval(-90 * 86_400), minutes: 25)
        let future = FocusSessionRecord(endedAt: now.addingTimeInterval(7 * 86_400), minutes: 25)
        XCTAssertEqual(FocusTimerService.pruned([kept, old, future], now: now, calendar: calendar), [kept])
    }

    func testFileStoreRoundTripsInAnIsolatedDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("focus-timer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileFocusSessionStore(url: directory.appendingPathComponent("sessions.json"))
        XCTAssertTrue(store.load().isEmpty)
        let records = [FocusSessionRecord(endedAt: Date(timeIntervalSince1970: 1_790_000_000), minutes: 25)]
        store.save(records)
        XCTAssertEqual(store.load(), records)
        let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent("sessions.json").path)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o600)
    }

    // MARK: Capability

    func testCapabilityDrivesTheServiceAndReportsTheSnapshot() async throws {
        let h = Harness()
        let service = h.service!
        let capability = FocusTimerCapability(service: { service })
        XCTAssertEqual(FocusTimerCapability.name, "focus.timer")
        XCTAssertEqual(FocusTimerCapability.permission, .notifications)

        let started = try await capability.invoke(method: "start", arguments: .object(["minutes": .number(30)]))
        XCTAssertEqual(started["runState"], .string("running"))
        XCTAssertEqual(started["totalSeconds"], .number(1_800))
        XCTAssertEqual(started["phase"], .string("focus"))

        let paused = try await capability.invoke(method: "pause", arguments: .null)
        XCTAssertEqual(paused["runState"], .string("paused"))
        let resumed = try await capability.invoke(method: "resume", arguments: .null)
        XCTAssertEqual(resumed["runState"], .string("running"))
        let skipped = try await capability.invoke(method: "skip", arguments: .null)
        XCTAssertEqual(skipped["phase"], .string("shortBreak"))
        let reset = try await capability.invoke(method: "reset", arguments: .null)
        XCTAssertEqual(reset["runState"], .string("idle"))
        XCTAssertEqual(reset["phase"], .string("focus"))

        let configured = try await capability.invoke(method: "configure", arguments: .object(["focusMinutes": .number(45)]))
        XCTAssertEqual(configured["totalSeconds"], .number(45 * 60))
        XCTAssertEqual(configured["config"]?["focusMinutes"], .number(45))
    }

    func testCapabilityRejectsBadArguments() async {
        let h = Harness()
        let service = h.service!
        let capability = FocusTimerCapability(service: { service })
        do {
            _ = try await capability.invoke(method: "start", arguments: .object(["minutes": .string("x")]))
            XCTFail("a non-numeric length must throw")
        } catch {}
        do {
            _ = try await capability.invoke(method: "configure", arguments: .null)
            XCTFail("configure needs an object")
        } catch {}
        do {
            _ = try await capability.invoke(method: "explode", arguments: .null)
            XCTFail("unknown method must throw")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .unknownMethod("explode"))
        } catch {
            XCTFail("unexpected \(error)")
        }
    }
}
