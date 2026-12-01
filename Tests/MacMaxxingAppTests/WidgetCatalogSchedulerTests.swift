import Foundation
@testable import MacMaxxingApp
import XCTest

private actor RecordingRefresher: WidgetCatalogRefreshing {
    private(set) var indexRefreshes = 0
    private(set) var revocationRefreshes = 0
    func refreshIndex() async -> CatalogRefreshResult { indexRefreshes += 1; return .notModified }
    func refreshRevocations() async -> CatalogRefreshResult { revocationRefreshes += 1; return .notModified }
}

/// Every `sleep` call records its duration and suspends until the test fires it.
private actor FakeSleeper {
    private(set) var durations: [TimeInterval] = []
    private var waiters: [CheckedContinuation<Void, Error>] = []

    func sleep(_ seconds: TimeInterval) async throws {
        durations.append(seconds)
        try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func fireAll() {
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }

    func cancelAll() {
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: CancellationError()) }
    }
}

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.lock(); defer { lock.unlock() }; return current }
    func advance(_ seconds: TimeInterval) { lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock() }
}

@MainActor
final class WidgetCatalogSchedulerTests: XCTestCase {
    private func waitUntil(_ description: String, _ condition: @escaping () async -> Bool) async throws {
        for _ in 0..<500 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(description)")
    }

    private func makeScheduler(
        refresher: RecordingRefresher, sleeper: FakeSleeper, clock: MutableClock
    ) -> WidgetCatalogScheduler {
        WidgetCatalogScheduler(client: refresher, clock: { clock.now }, sleep: { try await sleeper.sleep($0) })
    }

    func testFirstCheckRunsTenSecondsAfterStart() async throws {
        let refresher = RecordingRefresher(), sleeper = FakeSleeper(), clock = MutableClock()
        let scheduler = makeScheduler(refresher: refresher, sleeper: sleeper, clock: clock)

        scheduler.start()
        try await waitUntil("both loops sleeping") { await sleeper.durations.count == 2 }
        let initialDurations = await sleeper.durations
        XCTAssertEqual(initialDurations, [10, 10])
        let indexBefore = await refresher.indexRefreshes
        let revocationsBefore = await refresher.revocationRefreshes
        XCTAssertEqual(indexBefore, 0)
        XCTAssertEqual(revocationsBefore, 0)

        await sleeper.fireAll()
        try await waitUntil("first checks") {
            let index = await refresher.indexRefreshes
            let revocations = await refresher.revocationRefreshes
            return index == 1 && revocations == 1
        }

        scheduler.stop()
        await sleeper.cancelAll()
    }

    func testIndexRefreshesEvery6HoursAndRevocationsEveryHour() async throws {
        let refresher = RecordingRefresher(), sleeper = FakeSleeper(), clock = MutableClock()
        let scheduler = makeScheduler(refresher: refresher, sleeper: sleeper, clock: clock)

        scheduler.start()
        try await waitUntil("initial sleeps") { await sleeper.durations.count == 2 }
        await sleeper.fireAll()
        try await waitUntil("interval sleeps") { await sleeper.durations.count == 4 }
        let intervals = await sleeper.durations.suffix(2).sorted()
        XCTAssertEqual(intervals, [3_600, 21_600])

        await sleeper.fireAll()
        try await waitUntil("second checks") {
            let index = await refresher.indexRefreshes
            let revocations = await refresher.revocationRefreshes
            return index == 2 && revocations == 2
        }
        try await waitUntil("second interval sleeps") { await sleeper.durations.count == 6 }
        let secondIntervals = await sleeper.durations.suffix(2).sorted()
        XCTAssertEqual(secondIntervals, [3_600, 21_600])

        scheduler.stop()
        await sleeper.cancelAll()
    }

    func testActivationRefreshesOnlyWhenLastCheckOlderThanOneHour() async throws {
        let refresher = RecordingRefresher(), sleeper = FakeSleeper(), clock = MutableClock()
        let scheduler = makeScheduler(refresher: refresher, sleeper: sleeper, clock: clock)
        scheduler.start()
        try await waitUntil("initial sleeps") { await sleeper.durations.count == 2 }
        await sleeper.fireAll()
        try await waitUntil("first checks") {
            let index = await refresher.indexRefreshes
            let revocations = await refresher.revocationRefreshes
            return index == 1 && revocations == 1
        }

        clock.advance(30 * 60)
        scheduler.applicationDidBecomeActive()
        XCTAssertNil(scheduler.activationTask)
        let indexSoon = await refresher.indexRefreshes
        XCTAssertEqual(indexSoon, 1)

        clock.advance(31 * 60)
        scheduler.applicationDidBecomeActive()
        await scheduler.activationTask?.value
        let indexLater = await refresher.indexRefreshes
        let revocationsLater = await refresher.revocationRefreshes
        XCTAssertEqual(indexLater, 2)
        XCTAssertEqual(revocationsLater, 2)

        scheduler.stop()
        await sleeper.cancelAll()
    }
}
