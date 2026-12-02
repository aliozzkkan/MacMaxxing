import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Enerji paketi: etkinlik kapısı, ortak çalan-medya sağlayıcısı ve akış durumu.
final class SystemActivityGateTests: XCTestCase {
    func testGateTracksReasonsAndNotifiesObservers() {
        let gate = SystemActivityGate(observesWorkspace: false)
        final class Log: @unchecked Sendable {
            let lock = NSLock()
            var values: [Bool] = []
            func add(_ v: Bool) { lock.withLock { values.append(v) } }
        }
        let log = Log()
        let token = gate.addObserver { log.add($0) }
        XCTAssertTrue(gate.isActive)
        gate.set(.displaySleep, inactive: true)
        gate.set(.sessionInactive, inactive: true)
        XCTAssertFalse(gate.isActive)
        gate.set(.displaySleep, inactive: false)
        XCTAssertFalse(gate.isActive, "Oturum hâlâ etkin değil")
        gate.set(.sessionInactive, inactive: false)
        XCTAssertTrue(gate.isActive)
        XCTAssertEqual(log.values, [false, true])
        token.cancel()
        gate.set(.systemSleep, inactive: true)
        XCTAssertEqual(log.values, [false, true])
    }

    func testWorkspaceNotificationsDriveGate() {
        let center = NotificationCenter()
        let gate = SystemActivityGate(notificationCenter: center)
        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        XCTAssertFalse(gate.isActive)
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        XCTAssertTrue(gate.isActive)
        center.post(name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        XCTAssertFalse(gate.isActive)
        center.post(name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        XCTAssertTrue(gate.isActive)
    }

    func testWaitUntilActiveResumesOnWake() async {
        let gate = SystemActivityGate(observesWorkspace: false)
        gate.set(.displaySleep, inactive: true)
        let waiter = Task { await gate.waitUntilActive(); return true }
        try? await Task.sleep(for: .milliseconds(50))
        gate.set(.displaySleep, inactive: false)
        let finished = await waiter.value
        XCTAssertTrue(finished)
    }

    func testWaitUntilActiveReturnsOnCancellation() async {
        let gate = SystemActivityGate(observesWorkspace: false)
        gate.set(.systemSleep, inactive: true)
        let waiter = Task { await gate.waitUntilActive() }
        try? await Task.sleep(for: .milliseconds(50))
        waiter.cancel()
        await waiter.value
        XCTAssertFalse(gate.isActive)
    }

    func testSleepWhileActiveEndsEarlyOnWake() async throws {
        let gate = SystemActivityGate(observesWorkspace: false)
        let started = Date()
        let sleeper = Task { try await Task.sleepWhileActive(for: .seconds(30), gate: gate) }
        try await Task.sleep(for: .milliseconds(80))
        gate.set(.displaySleep, inactive: true)
        gate.set(.displaySleep, inactive: false)
        try await sleeper.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }
}

final class NowPlayingStreamStateTests: XCTestCase {
    private func msg(_ payload: String, diff: Bool = false) -> Data {
        Data("{\"type\":\"data\",\"diff\":\(diff),\"payload\":\(payload)}".utf8)
    }

    func testMergesDiffAndInterpolatesElapsedTime() {
        var state = NowPlayingStreamState()
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertTrue(state.apply(line: msg("""
        {"bundleIdentifier":"com.apple.Music","playing":true,"title":"Şarkı","artist":"Sanatçı",
         "durationMicros":200000000,"elapsedTimeMicros":10000000,"timestampEpochMicros":1000000000,"playbackRate":1}
        """), now: t0))
        let snapshot = state.snapshot(now: t0.addingTimeInterval(5), appNameForBundleID: { _ in "Müzik" })
        XCTAssertEqual(snapshot?.state, .playing)
        XCTAssertEqual(snapshot?.title, "Şarkı")
        XCTAssertEqual(snapshot?.appName, "Müzik")
        XCTAssertEqual(snapshot?.duration, 200)
        XCTAssertEqual(snapshot?.elapsedTime ?? 0, 15, accuracy: 0.001)

        // Duraklatma: yalnızca değişen anahtarlar gelir, süre artık ilerlemez.
        XCTAssertTrue(state.apply(line: msg("{\"playing\":false,\"elapsedTimeMicros\":15000000}", diff: true), now: t0.addingTimeInterval(5)))
        let paused = state.snapshot(now: t0.addingTimeInterval(60))
        XCTAssertEqual(paused?.state, .paused)
        XCTAssertEqual(paused?.title, "Şarkı")
        XCTAssertEqual(paused?.elapsedTime ?? 0, 15, accuracy: 0.001)
    }

    func testNullRemovesKeyAndEmptyPayloadClearsSession() {
        var state = NowPlayingStreamState()
        state.apply(line: msg("{\"playing\":true,\"title\":\"A\",\"artist\":\"B\"}"))
        state.apply(line: msg("{\"artist\":null}", diff: true))
        XCTAssertNil(state.snapshot()?.artist)
        XCTAssertEqual(state.snapshot()?.title, "A")
        state.apply(line: msg("{}"))
        XCTAssertNil(state.snapshot())
        XCTAssertTrue(state.hasReceivedData)
    }

    func testPositionJumpCountsAsChangeButTickDoesNot() {
        var state = NowPlayingStreamState()
        state.apply(line: msg("{\"playing\":true,\"title\":\"A\",\"elapsedTimeMicros\":1000000,\"timestampEpochMicros\":5}"))
        XCTAssertFalse(state.apply(line: msg("{\"title\":\"A\"}", diff: true)))
        XCTAssertTrue(state.apply(line: msg("{\"elapsedTimeMicros\":90000000}", diff: true)))
    }

    func testIgnoresGarbageLines() {
        var state = NowPlayingStreamState()
        XCTAssertFalse(state.apply(line: Data("not json".utf8)))
        XCTAssertFalse(state.hasReceivedData)
    }
}

final class SharedNowPlayingProviderTests: XCTestCase {
    private final class FakeStream: NowPlayingStreamHandle, @unchecked Sendable {
        let lock = NSLock()
        var stopped = false
        func stop() { lock.withLock { stopped = true } }
    }

    private final class Harness: @unchecked Sendable {
        let lock = NSLock()
        var now = Date(timeIntervalSince1970: 10_000)
        var onLine: (@Sendable (Data) -> Void)?
        var onExit: (@Sendable () -> Void)?
        var launches = 0
        var streamAvailable = true
        var polls = 0
        var enrichments = 0
        var fallbackReads = 0
        var handles: [FakeStream] = []
        var retries: [@Sendable () -> Void] = []

        func dependencies() -> SharedNowPlayingProvider.Dependencies {
            .init(
                launchStream: { [self] line, exit in
                    lock.withLock {
                        launches += 1
                        guard streamAvailable else { return nil }
                        onLine = line
                        onExit = exit
                        let handle = FakeStream()
                        handles.append(handle)
                        return handle
                    }
                },
                pollRead: { [self] in
                    lock.withLock { polls += 1 }
                    return NowPlayingSnapshot(state: .playing, title: "Yoklama", artist: nil, appName: "Music")
                },
                enrichment: { [self] live in
                    lock.withLock { enrichments += 1 }
                    return NowPlayingSnapshot(state: live.state, title: live.title, artist: live.artist, appName: live.appName, queueItems: [])
                },
                fallbackRead: { [self] in
                    lock.withLock { fallbackReads += 1 }
                    return nil
                },
                appName: { $0 == "com.apple.Music" ? "Music" : nil },
                now: { [self] in lock.withLock { now } },
                scheduleRetry: { [self] _, work in lock.withLock { retries.append(work) } }
            )
        }

        func advance(_ seconds: TimeInterval) { lock.withLock { now = now.addingTimeInterval(seconds) } }
        func send(_ payload: String, diff: Bool = false) {
            let data = Data("{\"type\":\"data\",\"diff\":\(diff),\"payload\":\(payload)}".utf8)
            onLine?(data)
        }
    }

    private let playing = """
    {"bundleIdentifier":"com.apple.Music","playing":true,"title":"Şarkı","artist":"Sanatçı","elapsedTimeMicros":0,"timestampEpochMicros":10000000000,"playbackRate":1}
    """

    private func makeProvider(_ harness: Harness) -> (SharedNowPlayingProvider, SystemActivityGate) {
        let gate = SystemActivityGate(observesWorkspace: false)
        return (SharedNowPlayingProvider(dependencies: harness.dependencies(), gate: gate), gate)
    }

    func testPollingIsCoalescedUntilStreamHasData() {
        let harness = Harness()
        let (provider, _) = makeProvider(harness)
        XCTAssertEqual(provider.read()?.title, "Yoklama")
        XCTAssertEqual(provider.read()?.title, "Yoklama")
        XCTAssertEqual(harness.polls, 1, "Akış verisi yokken art arda okumalar tek yoklamaya indirgenir")
        harness.advance(2)
        _ = provider.read()
        XCTAssertEqual(harness.polls, 2)
        _ = provider.read(forceFresh: true)
        XCTAssertEqual(harness.polls, 3)
        XCTAssertEqual(harness.launches, 1)
    }

    func testStreamServesReadsWithoutPolling() {
        let harness = Harness()
        let (provider, _) = makeProvider(harness)
        _ = provider.read()
        harness.send(playing)
        harness.advance(7)
        let snapshot = provider.read()
        XCTAssertEqual(snapshot?.title, "Şarkı")
        XCTAssertEqual(snapshot?.appName, "Music")
        XCTAssertEqual(snapshot?.elapsedTime ?? 0, 7, accuracy: 0.01)
        XCTAssertEqual(harness.polls, 1, "Akıştan sonra yoklama yapılmaz")
        XCTAssertTrue(provider.isStreaming)
    }

    func testEnrichmentOnlyWhenPanelVisibleAndTrackChanged() {
        let harness = Harness()
        let (provider, _) = makeProvider(harness)
        _ = provider.read()
        harness.send(playing)
        _ = provider.read()
        XCTAssertEqual(harness.enrichments, 0, "Panel kapalıyken AppleScript zenginleştirmesi yok")
        provider.setPanelVisible(true)
        _ = provider.read()
        _ = provider.read()
        XCTAssertEqual(harness.enrichments, 1, "Aynı parça için bir kez")
        harness.advance(25)
        _ = provider.read()
        XCTAssertEqual(harness.enrichments, 2, "20 sn sonra tazelenir")
        harness.send("{\"title\":\"Başka\"}", diff: true)
        _ = provider.read()
        XCTAssertEqual(harness.enrichments, 3, "Parça değişince yeniden")
        provider.setPanelVisible(false)
        harness.send("{\"title\":\"Üçüncü\"}", diff: true)
        _ = provider.read()
        XCTAssertEqual(harness.enrichments, 3)
    }

    func testIdleFallbackReadsOnlyWhilePanelVisibleAndRateLimited() {
        let harness = Harness()
        let (provider, _) = makeProvider(harness)
        _ = provider.read()
        harness.send("{}")
        XCTAssertNil(provider.read())
        XCTAssertEqual(harness.fallbackReads, 0)
        provider.setPanelVisible(true)
        _ = provider.read()
        _ = provider.read()
        XCTAssertEqual(harness.fallbackReads, 1)
        harness.advance(11)
        _ = provider.read()
        XCTAssertEqual(harness.fallbackReads, 2)
    }

    func testSleepStopsStreamAndWakeRestartsIt() {
        let harness = Harness()
        let (provider, gate) = makeProvider(harness)
        _ = provider.read()
        XCTAssertEqual(harness.launches, 1)
        gate.set(.displaySleep, inactive: true)
        XCTAssertTrue(harness.handles[0].stopped)
        _ = provider.read()
        XCTAssertEqual(harness.launches, 1, "Uykudayken yeniden başlatılmaz")
        gate.set(.displaySleep, inactive: false)
        XCTAssertEqual(harness.launches, 2, "Uyanışta hemen yeniden başlar")
    }

    func testRepeatedStreamFailuresFallBackToPolling() {
        let harness = Harness()
        harness.streamAvailable = false
        let (provider, _) = makeProvider(harness)
        for _ in 0..<5 {
            harness.advance(2)
            XCTAssertEqual(provider.read()?.title, "Yoklama")
        }
        XCTAssertEqual(harness.launches, SharedNowPlayingProvider.maximumStreamFailures,
                       "Üç başarısızlıktan sonra akış denenmez")
        harness.advance(601)
        _ = provider.read()
        XCTAssertEqual(harness.launches, SharedNowPlayingProvider.maximumStreamFailures + 1)
    }

    func testChangeNotificationWakesSleepers() async throws {
        let harness = Harness()
        let (provider, _) = makeProvider(harness)
        _ = provider.read()
        let started = Date()
        let sleeper = Task { try await provider.sleepUntilChange(for: .seconds(30)) }
        try await Task.sleep(for: .milliseconds(80))
        harness.send(playing)
        try await sleeper.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }
}

final class ScreenshotFolderWatcherTests: XCTestCase {
    func testFolderChangeFiresSignalAndLeaseControlsWatching() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("mm-watch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let watcher = ScreenshotFolderWatcher(resolveDirectory: { directory })
        XCTAssertFalse(watcher.isWatching)
        XCTAssertEqual(watcher.fallbackInterval, ScreenshotFolderWatcher.fallbackInterval)

        let lease = watcher.retain()
        XCTAssertTrue(watcher.isWatching)
        XCTAssertEqual(watcher.fallbackInterval, ScreenshotFolderWatcher.watchedFallbackInterval)

        let generation = watcher.signal.currentGeneration
        let waiter = Task { await watcher.signal.wait(after: generation) }
        try await Task.sleep(for: .milliseconds(100))
        try Data("x".utf8).write(to: directory.appendingPathComponent("Screenshot 1.png"))
        let started = Date()
        await waiter.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "Klasör değişikliği yoklamasız algılanmalı")

        lease.end()
        XCTAssertFalse(watcher.isWatching)
    }

    func testMissingFolderFallsBackToShortPolling() {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)", isDirectory: true)
        let watcher = ScreenshotFolderWatcher(resolveDirectory: { missing })
        let lease = watcher.retain()
        XCTAssertFalse(watcher.isWatching)
        XCTAssertEqual(watcher.fallbackInterval, .seconds(5))
        lease.end()
    }

    func testChangeSignalSleepEndsOnFire() async throws {
        let signal = ChangeSignal()
        let gate = SystemActivityGate(observesWorkspace: false)
        let started = Date()
        let sleeper = Task { try await signal.sleep(for: .seconds(30), gate: gate) }
        try await Task.sleep(for: .milliseconds(80))
        signal.fire()
        try await sleeper.value
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
    }
}

@MainActor
final class SharedPasteboardTickerTests: XCTestCase {
    func testSingleTimerSharedAndStoppedWithLastSubscriber() {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("mm-test-\(UUID().uuidString)"))
        let gate = SystemActivityGate(observesWorkspace: false)
        let ticker = SharedPasteboardTicker(pasteboard: pasteboard, gate: gate)
        var first = 0, second = 0
        let a = ticker.subscribe { first += 1 }
        let b = ticker.subscribe { second += 1 }
        XCTAssertTrue(ticker.isRunning)
        XCTAssertEqual(ticker.subscriberCount, 2)
        ticker.tick()
        XCTAssertEqual([first, second], [1, 1])
        a.cancel()
        XCTAssertTrue(ticker.isRunning)
        b.cancel()
        XCTAssertFalse(ticker.isRunning)
    }

    func testTimerPausesWhileInactiveAndTicksOnWake() async throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("mm-test-\(UUID().uuidString)"))
        let gate = SystemActivityGate(observesWorkspace: false)
        let ticker = SharedPasteboardTicker(pasteboard: pasteboard, gate: gate)
        var ticks = 0
        let subscription = ticker.subscribe { ticks += 1 }
        gate.set(.displaySleep, inactive: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(ticker.isRunning)
        gate.set(.displaySleep, inactive: false)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(ticker.isRunning)
        XCTAssertGreaterThanOrEqual(ticks, 1, "Uyanışta hemen bir tur")
        subscription.cancel()
    }
}

final class LocalServersScanTests: XCTestCase {
    func testListeningPIDsAreUniqueAndOrdered() {
        let output = "p101\ncnode\nn*:3000\np202\ncpython\nn127.0.0.1:8000\np101\nn[::1]:3001\n"
        XCTAssertEqual(LocalServersCapability.listeningPIDs(lsofOutput: output), [101, 202])
        XCTAssertEqual(LocalServersCapability.listeningPIDs(lsofOutput: ""), [])
    }
}

final class PausablePeriodicScheduleTests: XCTestCase {
    func testPausedScheduleYieldsOnlyStart() {
        let start = Date(timeIntervalSince1970: 100)
        let schedule = PausablePeriodicSchedule(interval: 1, isPaused: true)
        let dates = Array(schedule.entries(from: start, mode: .normal).prefix(5))
        XCTAssertEqual(dates, [start])
    }

    func testRunningScheduleTicksAndEndsAfterDeadline() {
        let start = Date(timeIntervalSince1970: 100)
        let running = Array(PausablePeriodicSchedule(interval: 1).entries(from: start, mode: .normal).prefix(3))
        XCTAssertEqual(running, [start, start.addingTimeInterval(1), start.addingTimeInterval(2)])
        let bounded = Array(PausablePeriodicSchedule(interval: 1, end: start.addingTimeInterval(3))
            .entries(from: start, mode: .normal))
        XCTAssertEqual(bounded.count, 5, "Bitişten sonra bir tik daha (0 gösterimi için), sonra durur")
        XCTAssertLessThanOrEqual(bounded.last!, start.addingTimeInterval(4))
    }
}

@MainActor
final class ArtworkAmbientImageTests: XCTestCase {
    func testRendersDownsampledBlurAndCachesPerArtwork() throws {
        let artwork = NSImage(size: NSSize(width: 600, height: 400), flipped: false) { rect in
            NSColor.systemPink.setFill(); rect.fill()
            NSColor.systemBlue.setFill(); NSRect(x: 0, y: 0, width: 300, height: 400).fill()
            return true
        }
        let first = try XCTUnwrap(ArtworkAmbientImage.image(for: artwork))
        XCTAssertLessThanOrEqual(max(first.size.width, first.size.height), ArtworkAmbientImage.sourceEdge)
        XCTAssertTrue(first === ArtworkAmbientImage.image(for: artwork), "Aynı kapak için önbellekten döner")
    }
}
