import Foundation
import MacMaxxingCore
@testable import MacMaxxingWidgetRuntime
import XCTest

final class WidgetMemoryWatchdogTests: XCTestCase {
    private let mebibyte: UInt64 = 1_048_576

    private func instance(_ name: String) -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(), widget: .package(WidgetPackageID(rawValue: "community.example.\(name)")))
    }

    private func makeWatchdog(_ sampler: ScriptedSampler) -> (WidgetMemoryWatchdog, LockedBox<[[WidgetInstanceID]]>) {
        let exceeded = LockedBox<[[WidgetInstanceID]]>([])
        // A long interval keeps the tests deterministic: they rely on the check made when a call ends.
        let watchdog = WidgetMemoryWatchdog(sampler: sampler, interval: .seconds(3600))
        watchdog.onExceeded = { ids in exceeded.mutate { $0.append(ids) } }
        return (watchdog, exceeded)
    }

    func testWatchdogSuspendsWidgetWhoseCallGrowsFootprintPastLimit() {
        let sampler = ScriptedSampler()
        let (watchdog, exceeded) = makeWatchdog(sampler)
        let id = instance("grower")

        watchdog.callWillBegin(id)
        sampler.set(200 * mebibyte)
        watchdog.callDidEnd(id)

        XCTAssertEqual(exceeded.value, [[id]])
        XCTAssertEqual(watchdog.peakGrowthBytes, 200 * mebibyte)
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
        sampler.set(200 * mebibyte)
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
        sampler.set(300 * mebibyte)
        for _ in 0..<100 where exceeded.value.isEmpty {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        watchdog.callDidEnd(id)

        XCTAssertEqual(exceeded.value.first, [id])
    }
}
