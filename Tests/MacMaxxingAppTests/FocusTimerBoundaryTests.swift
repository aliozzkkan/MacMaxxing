import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Odak zamanlayıcısı: 0 sınırı, duraklatma/devam yuvarlaması ve (bellek içi varsayılanlarla)
/// yeniden başlatmada ayar kalıcılığı.
@MainActor
final class FocusTimerBoundaryTests: LocalizedTestCase {
    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Date(timeIntervalSince1970: 1_790_000_000)
        var now: Date { lock.withLock { value } }
        func advance(_ seconds: TimeInterval) { lock.withLock { value = value.addingTimeInterval(seconds) } }
    }

    private final class Store: FocusSessionStoring, @unchecked Sendable {
        private let lock = NSLock()
        private var records: [FocusSessionRecord] = []
        func load() -> [FocusSessionRecord] { lock.withLock { records } }
        func save(_ records: [FocusSessionRecord]) { lock.withLock { self.records = records } }
    }

    @MainActor private struct Rig {
        let clock = Clock()
        let store = Store()
        let defaults: UserDefaults
        let service: FocusTimerService

        init(defaults: UserDefaults, clock: Clock? = nil) {
            self.defaults = defaults
            let clock = clock ?? self.clock
            service = FocusTimerService(
                now: { clock.now },
                store: store,
                calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }(),
                loadConfig: { CapabilityConfigStore(defaults: defaults).config(for: FocusTimerCapability.name) },
                saveConfig: { CapabilityConfigStore(defaults: defaults).setConfig($0, for: FocusTimerCapability.name) },
                postActivity: { _ in },
                endActivity: { _ in },
                notify: { _, _ in },
                schedulesTicker: false
            )
        }
    }

    private func rig() throws -> Rig {
        Rig(defaults: try XCTUnwrap(InMemoryTestDefaults(suiteName: "FocusTimerBoundary.\(UUID().uuidString)")))
    }

    func testCountdownReachesZeroOnlyAtTheExactEndInstant() throws {
        let rig = try rig()
        let service = rig.service
        service.start(minutes: 1)
        rig.clock.advance(59.999)
        service.tick()
        XCTAssertEqual(service.snapshot().runState, .running, "bitişten 1 ms önce faz sürer")
        XCTAssertEqual(service.snapshot().remainingSeconds, 1, "kalan saniye yukarı yuvarlanır, 0 görünmez")
        XCTAssertEqual(service.snapshot().completedToday, 0)

        rig.clock.advance(0.001)
        service.tick()
        let snap = service.snapshot()
        XCTAssertEqual(snap.phase, .shortBreak, "tam bitiş anında odak tamamlanır")
        XCTAssertEqual(snap.completedToday, 1)
        XCTAssertEqual(snap.completedInCycle, 1)
        XCTAssertEqual(snap.totalSeconds, 5 * 60)
    }

    func testLateTickAfterEndCountsOneSessionAndNeverNegativeRemaining() throws {
        let rig = try rig()
        let service = rig.service
        service.start(minutes: 1)
        rig.clock.advance(3_600)   // uzun uyku sonrası gecikmiş tik
        XCTAssertEqual(service.snapshot().remainingSeconds, 0, "süre geçince negatif olmaz")
        XCTAssertEqual(service.snapshot().progress, 1, accuracy: 0.0001)
        service.tick()
        XCTAssertEqual(service.snapshot().completedToday, 1, "tek tik tek seans sayar")
        service.tick()
        XCTAssertEqual(service.snapshot().completedToday, 1, "tekrarlanan tik ikinci seans eklemez")
    }

    func testPauseNearTheEndKeepsAtLeastOneSecondAndResumeFinishesIt() throws {
        let rig = try rig()
        let service = rig.service
        service.start(minutes: 1)
        rig.clock.advance(59.6)
        service.pause()
        XCTAssertEqual(service.snapshot().runState, .paused)
        XCTAssertEqual(service.snapshot().remainingSeconds, 1)
        rig.clock.advance(10_000)   // duraklatılmışken zaman akmaz
        service.tick()
        XCTAssertEqual(service.snapshot().runState, .paused)
        XCTAssertEqual(service.snapshot().completedToday, 0)

        service.resume()
        rig.clock.advance(1)
        service.tick()
        XCTAssertEqual(service.snapshot().phase, .shortBreak)
        XCTAssertEqual(service.snapshot().completedToday, 1)
    }

    func testPauseWhenNotRunningAndResumeWhenRunningAreNoOps() throws {
        let service = try rig().service
        service.pause()
        XCTAssertEqual(service.snapshot().runState, .idle)
        service.start(minutes: 5)
        let endsAt = service.snapshot().endsAt
        service.resume()
        XCTAssertEqual(service.snapshot().endsAt, endsAt, "çalışırken devam bitişi değiştirmez")
    }

    func testSessionLengthFloorsAndCapsAtTheLimits() throws {
        let service = try rig().service
        service.start(minutes: 0)
        XCTAssertEqual(service.snapshot().totalSeconds, 60)
        service.start(minutes: -5)
        XCTAssertEqual(service.snapshot().totalSeconds, 60)
        service.start(minutes: 10_000)
        XCTAssertEqual(service.snapshot().totalSeconds, FocusTimerService.maximumMinutes * 60)
    }

    func testResetWhileRunningReturnsToIdleFocusAndDropsCycleProgress() throws {
        let rig = try rig()
        let service = rig.service
        service.start(minutes: 1)
        rig.clock.advance(60)
        service.tick()   // kısa mola otomatik başlar
        XCTAssertEqual(service.snapshot().completedInCycle, 1)
        service.reset()
        let snap = service.snapshot()
        XCTAssertEqual(snap.runState, .idle)
        XCTAssertEqual(snap.phase, .focus)
        XCTAssertEqual(snap.completedInCycle, 0)
        XCTAssertEqual(snap.completedToday, 1, "bugünkü tamamlanan seans korunur")
        XCTAssertEqual(snap.remainingSeconds, snap.totalSeconds)
        XCTAssertEqual(snap.progress, 0)
    }

    func testConfigurationSurvivesARelaunchThroughInMemoryDefaults() throws {
        let first = try rig()
        first.service.configure(.object([
            "focusMinutes": .number(50), "shortBreakMinutes": .number(10),
            "autoStartBreaks": .bool(false), "sessionsBeforeLongBreak": .number(3)
        ]))
        // Yeniden başlatma: aynı varsayılanlar, yeni servis.
        let relaunched = Rig(defaults: first.defaults)
        let config = relaunched.service.config
        XCTAssertEqual(config.focusMinutes, 50)
        XCTAssertEqual(config.shortBreakMinutes, 10)
        XCTAssertEqual(config.sessionsBeforeLongBreak, 3)
        XCTAssertFalse(config.autoStartBreaks)
        let snap = relaunched.service.snapshot()
        XCTAssertEqual(snap.runState, .idle, "çalışan zamanlayıcı yeniden başlatmada devam etmez")
        XCTAssertEqual(snap.totalSeconds, 50 * 60)
    }

    func testOutOfRangeConfigIsClampedOnLoad() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "FocusTimerBoundary.\(UUID().uuidString)"))
        CapabilityConfigStore(defaults: defaults).setConfig(
            .object(["focusMinutes": .number(9_999), "shortBreakMinutes": .number(0), "sessionsBeforeLongBreak": .number(1)]),
            for: FocusTimerCapability.name
        )
        let config = Rig(defaults: defaults).service.config
        XCTAssertEqual(config.focusMinutes, FocusTimerConfig.focusRange.upperBound)
        XCTAssertEqual(config.shortBreakMinutes, FocusTimerConfig.shortBreakRange.lowerBound)
        XCTAssertEqual(config.sessionsBeforeLongBreak, FocusTimerConfig.sessionsRange.lowerBound)
    }
}
