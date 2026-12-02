import Foundation
import MacMaxxingCore
@testable import MacMaxxingWidgetRuntime
import XCTest

final class WidgetMemoryWatchdogTests: XCTestCase {
    private let mebibyte: UInt64 = 1_048_576

    private func instance(_ name: String) -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "community.example.\(name)")))
    }

    private func makeWatchdog(
        _ sampler: ScriptedSampler, clock: FakeClock = FakeClock(Date(timeIntervalSince1970: 1_000_000))
    ) -> (WidgetMemoryWatchdog, LockedBox<[[WidgetInstanceID]]>) {
        let exceeded = LockedBox<[[WidgetInstanceID]]>([])
        // A long interval keeps the tests deterministic: they rely on the check made when a call ends.
        let watchdog = WidgetMemoryWatchdog(sampler: sampler, interval: .seconds(3600), clock: { clock.now })
        watchdog.onExceeded = { ids in exceeded.mutate { $0.append(ids) } }
        return (watchdog, exceeded)
    }

    /// The footprint is the whole app's, so one growth past the limit is only a strike: the panel or
    /// another part of the app may have grown while this call ran. A second strike in the window blames.
    func testOneGrowthPastLimitIsAStrikeAndASecondOneBlames() {
        let sampler = ScriptedSampler()
        let clock = FakeClock(Date(timeIntervalSince1970: 1_000_000))
        let (watchdog, exceeded) = makeWatchdog(sampler, clock: clock)
        let id = instance("grower")

        watchdog.callWillBegin(id)
        sampler.set(200 * mebibyte)
        watchdog.callDidEnd(id)
        XCTAssertTrue(exceeded.value.isEmpty, "a single growth is not attributable")
        XCTAssertEqual(watchdog.peakGrowthBytes, 200 * mebibyte)

        clock.advance(60)
        watchdog.callWillBegin(id)
        sampler.set(400 * mebibyte)
        watchdog.callDidEnd(id)
        XCTAssertEqual(exceeded.value, [[id]])
    }

    func testStrikeExpiresAfterTheWindow() {
        let sampler = ScriptedSampler()
        let clock = FakeClock(Date(timeIntervalSince1970: 1_000_000))
        let (watchdog, exceeded) = makeWatchdog(sampler, clock: clock)
        let id = instance("rare")

        watchdog.callWillBegin(id)
        sampler.set(200 * mebibyte)
        watchdog.callDidEnd(id)
        clock.advance(WidgetMemoryWatchdog.defaultStrikeWindow + 1)
        watchdog.callWillBegin(id)
        sampler.set(400 * mebibyte)
        watchdog.callDidEnd(id)

        XCTAssertTrue(exceeded.value.isEmpty)
    }

    func testGrowthPastTheHardLimitBlamesAtOnce() {
        let sampler = ScriptedSampler()
        let (watchdog, exceeded) = makeWatchdog(sampler)
        let id = instance("bomb")

        watchdog.callWillBegin(id)
        sampler.set(600 * mebibyte)
        watchdog.callDidEnd(id)

        XCTAssertEqual(exceeded.value, [[id]])
    }

    /// Five widgets were suspended in the same second: growth that several running calls span
    /// cannot be one script's doing, so nobody is blamed or given a strike.
    func testGrowthSpannedByConcurrentCallsBlamesNobody() {
        let sampler = ScriptedSampler()
        let (watchdog, exceeded) = makeWatchdog(sampler)
        let first = instance("first")
        let second = instance("second")

        for _ in 0..<3 {
            watchdog.callWillBegin(first)
            watchdog.callWillBegin(second)
            sampler.set(sampler.footprintBytes() + 600 * mebibyte)
            watchdog.callDidEnd(second)
            watchdog.callDidEnd(first)
        }

        XCTAssertTrue(exceeded.value.isEmpty)
    }

    func testGrowthUnderLimitIsIgnored() {
        let sampler = ScriptedSampler()
        let (watchdog, exceeded) = makeWatchdog(sampler)
        let id = instance("small")

        watchdog.callWillBegin(id)
        sampler.set(100 * mebibyte)
        watchdog.callDidEnd(id)

        XCTAssertTrue(exceeded.value.isEmpty)
    }

    func testWatchdogBlamesOnlyInstancesExecutingDuringGrowth() {
        let sampler = ScriptedSampler()
        let (watchdog, exceeded) = makeWatchdog(sampler)
        let early = instance("early")
        let late = instance("late")

        watchdog.callWillBegin(early)
        sampler.set(600 * mebibyte)
        watchdog.callWillBegin(late) // began after the growth happened
        watchdog.callDidEnd(late)
        watchdog.callDidEnd(early)

        XCTAssertEqual(exceeded.value, [[early]])
    }

    func testIdleWatchdogNeverSamples() async {
        let sampler = ScriptedSampler()
        let watchdog = WidgetMemoryWatchdog(sampler: sampler, interval: .milliseconds(10))
        let id = instance("idle")

        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(sampler.readCount, 0)

        watchdog.callWillBegin(id)
        watchdog.callDidEnd(id)
        let afterCall = sampler.readCount
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(sampler.readCount, afterCall, "no timer runs once the call has ended")
    }

    func testTimerSamplesWhileCallIsRunning() async {
        let sampler = ScriptedSampler()
        let exceeded = LockedBox<[[WidgetInstanceID]]>([])
        let watchdog = WidgetMemoryWatchdog(sampler: sampler, interval: .milliseconds(10))
        watchdog.onExceeded = { ids in exceeded.mutate { $0.append(ids) } }
        let id = instance("long")

        watchdog.callWillBegin(id)
        sampler.set(600 * mebibyte)
        for _ in 0..<100 where exceeded.value.isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        watchdog.callDidEnd(id)

        XCTAssertEqual(exceeded.value.first, [id])
    }
}
