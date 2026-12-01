import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Odak zamanlayıcısının hap içeriği ve evre sonu geçici duyurusu (saf mantık).
@MainActor
final class LiveActivityFocusTimerTests: LocalizedTestCase {
    private typealias S = LiveActivityTimersSource
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    private func snapshot(
        _ phase: FocusPhase, _ run: FocusRunState, remaining: Int = 600, endsAt: Date? = nil
    ) -> FocusTimerSnapshot {
        FocusTimerSnapshot(
            phase: phase, runState: run, totalSeconds: 1500, remainingSeconds: remaining, endsAt: endsAt,
            completedInCycle: 0, completedToday: 0, minutesToday: 0,
            hourlyToday: [Int](repeating: 0, count: 24), config: FocusTimerConfig()
        )
    }

    func testRunningFocusUsesTimerSymbolAndCountdown() {
        let end = t0.addingTimeInterval(600)
        let activity = S.focusActivity(for: snapshot(.focus, .running, endsAt: end))
        XCTAssertEqual(activity?.leading, .symbol("timer"))
        XCTAssertEqual(activity?.trailing, .countdown(to: end))
        XCTAssertEqual(activity?.kind, .timers)
        XCTAssertEqual(activity?.id, "focus-timer")
    }

    func testBreakUsesCupSymbolAndPhaseTint() {
        let activity = S.focusActivity(for: snapshot(.shortBreak, .running, endsAt: t0.addingTimeInterval(60)))
        XCTAssertEqual(activity?.leading, .symbol("cup.and.saucer.fill"))
        XCTAssertEqual(activity?.tint, FocusPhase.shortBreak.tint)
    }

    func testPausedShowsRemainingTextAndIdleShowsNothing() {
        XCTAssertEqual(S.focusActivity(for: snapshot(.focus, .paused, remaining: 125))?.trailing, .text("2:05"))
        XCTAssertNil(S.focusActivity(for: snapshot(.focus, .idle)))
        XCTAssertEqual(S.clockText(-5), "0:00")
    }

    func testNaturalFocusEndPostsTransientWithHigherPriority() {
        let prev = snapshot(.focus, .running, endsAt: t0)
        let cur = snapshot(.shortBreak, .running, endsAt: t0.addingTimeInterval(300))
        let transient = S.phaseEndTransient(previous: prev, current: cur, now: t0.addingTimeInterval(1))
        XCTAssertEqual(transient?.priority, 55)
        XCTAssertGreaterThan(transient?.priority ?? 0, 15)
        XCTAssertEqual(transient?.expiresAt, t0.addingTimeInterval(7))
        XCTAssertEqual(transient?.leading, .symbol("cup.and.saucer.fill"))
    }

    func testBreakEndAndSkipBehavior() {
        let breakRun = snapshot(.shortBreak, .running, endsAt: t0)
        let focusIdle = snapshot(.focus, .idle)
        XCTAssertNotNil(S.phaseEndTransient(previous: breakRun, current: focusIdle, now: t0.addingTimeInterval(1)))
        // Bitişten önce atlama: duyuru yok.
        XCTAssertNil(S.phaseEndTransient(previous: breakRun, current: focusIdle, now: t0.addingTimeInterval(-100)))
        // Evre aynı kaldı (ör. duraklatma).
        XCTAssertNil(S.phaseEndTransient(
            previous: breakRun, current: snapshot(.shortBreak, .paused), now: t0.addingTimeInterval(1)))
    }

    func testSourceObservesServiceAndPostsTransient() {
        let clock = TestNow(t0)
        let service = FocusTimerService(
            now: { clock.value },
            store: EmptyFocusStore(),
            loadConfig: { nil }, saveConfig: { _ in },
            postActivity: { _ in }, endActivity: { _ in }, notify: { _, _ in },
            schedulesTicker: false
        )
        let center = LiveActivityCenter()
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true))
        let source = LiveActivityTimersSource(
            center: center, awakeState: { .init() }, focusService: service, now: { clock.value }
        )
        source.start()
        service.start(minutes: 1)
        clock.value = t0.addingTimeInterval(61)
        service.tick()
        XCTAssertNotNil(center.activities[S.focusTransientID])
        source.stop()
        XCTAssertNil(center.activities[S.focusTransientID])
    }
}

private final class TestNow: @unchecked Sendable {
    var value: Date
    init(_ value: Date) { self.value = value }
}

private final class EmptyFocusStore: FocusSessionStoring, @unchecked Sendable {
    func load() -> [FocusSessionRecord] { [] }
    func save(_ records: [FocusSessionRecord]) {}
}
