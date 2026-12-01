import Foundation
@testable import MacMaxxingApp
import XCTest

@MainActor
final class AudioOutputVolumeTests: XCTestCase {
    private let headphones = AudioOutputIdentity(object: 10, uid: "headphones")
    private let speakers = AudioOutputIdentity(object: 20, uid: "speakers")

    private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Audio operation did not reach its expected state")
    }

    private func safetyFixture(_ body: @MainActor (AudioOutputSafety, AudioVolumeProbe, UserDefaults, AudioOutputVolumeWorker) async throws -> Void) async throws {
        let name = "audio-safety-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: name))
        defaults.set(true, forKey: "lowerVolumeOnOutputDisconnect.v1")
        let probe = AudioVolumeProbe(device: headphones, percent: 75)
        probe.available = [headphones.object, speakers.object]
        let worker = AudioOutputVolumeWorker(backend: probe.backend)
        let safety = AudioOutputSafety(defaults: defaults, worker: worker, readState: {
            guard !probe.stateUnavailable, let current = probe.current else { return nil }
            return AudioOutputSafety.OutputState(current: current, available: probe.available)
        })
        defer { safety.shutdown(); probe.release.signal(); defaults.removePersistentDomain(forName: name) }
        try await body(safety, probe, defaults, worker)
        await worker.drain()
    }

    func testDisconnectCapRunsOffMainAndDoesNotRepeatDuringSlowRead() async throws {
        try await safetyFixture { safety, probe, _, worker in
            safety.poll()
            probe.current = speakers; probe.percent = 80; probe.available = [speakers.object]
            probe.blockNextRead = true
            safety.poll()
            try await waitFor { probe.readStarted }
            // These run on the UI actor while the volume read is still blocked.
            for _ in 0..<10 { safety.poll() }
            XCTAssertTrue(probe.writes.isEmpty)
            XCTAssertFalse(probe.readOnMain)
            probe.release.signal()
            await worker.drain()
            try await waitFor { probe.writes.count == 1 }
            XCTAssertEqual(probe.writes, [.init(device: speakers, percent: 25)])
            XCTAssertFalse(probe.writeOnMain)
        }
    }

    func testManualSwitchAndInitialObservationDoNotLowerVolume() async throws {
        try await safetyFixture { safety, probe, _, worker in
            safety.poll()
            probe.current = speakers; probe.percent = 80
            safety.poll() // Headphones remain available: this is a manual switch.
            await worker.drain()
            XCTAssertTrue(probe.writes.isEmpty)
        }
    }

    func testLateDisconnectReadCannotWriteToAnotherOutput() async throws {
        try await safetyFixture { safety, probe, _, worker in
            safety.poll()
            probe.current = speakers; probe.percent = 80; probe.available = [speakers.object]
            probe.blockNextRead = true; safety.poll()
            try await waitFor { probe.readStarted }
            probe.current = headphones; probe.percent = 60; probe.available = [headphones.object, speakers.object]
            safety.poll()
            probe.release.signal()
            await worker.drain()
            try await waitFor { probe.readFinished }
            XCTAssertTrue(probe.writes.isEmpty)
            XCTAssertEqual(probe.percent, 60)
        }
    }

    func testDisablingSafetyWhileReadWaitsCancelsTheCap() async throws {
        try await safetyFixture { safety, probe, defaults, worker in
            safety.poll()
            probe.current = speakers; probe.percent = 80; probe.available = [speakers.object]
            probe.blockNextRead = true; safety.poll()
            try await waitFor { probe.readStarted }
            defaults.set(false, forKey: "lowerVolumeOnOutputDisconnect.v1")
            safety.configure()
            probe.release.signal()
            await worker.drain()
            try await waitFor { probe.readFinished }
            XCTAssertFalse(safety.isEnabled)
            XCTAssertTrue(probe.writes.isEmpty)
        }
    }

    func testShutdownAndFailedOutputObservationInvalidatePendingCap() async throws {
        for shutdown in [false, true] {
            try await safetyFixture { safety, probe, _, worker in
                safety.poll()
                probe.current = speakers; probe.percent = 80; probe.available = [speakers.object]
                probe.blockNextRead = true; safety.poll()
                try await waitFor { probe.readStarted }
                if shutdown { safety.shutdown() } else { probe.stateUnavailable = true; safety.poll() }
                probe.release.signal()
                await worker.drain()
                try await waitFor { probe.readFinished }
                XCTAssertTrue(probe.writes.isEmpty)
            }
        }
    }

    func testCapNeverRaisesQuietOrUnreadableOutput() async throws {
        for value: Int? in [0, 15, 25, nil] {
            let probe = AudioVolumeProbe(device: speakers, percent: value)
            let worker = AudioOutputVolumeWorker(backend: probe.backend)
            worker.submit(.cap(speakers, 25))
            await worker.drain()
            XCTAssertTrue(probe.writes.isEmpty)
            XCTAssertEqual(probe.percent, value)
        }
    }

    func testCapRechecksVolumeSoNewQuietSettingIsNotRaised() async throws {
        let probe = AudioVolumeProbe(device: speakers, percent: 80)
        probe.blockNextRead = true
        let worker = AudioOutputVolumeWorker(backend: probe.backend)
        worker.submit(.cap(speakers, 25))
        try await waitFor { probe.readStarted }
        probe.percent = 10
        probe.release.signal()
        await worker.drain()
        XCTAssertEqual(probe.percent, 10)
        XCTAssertTrue(probe.writes.isEmpty)
    }

    func testSlowInitialRefreshCannotOverwriteRapidSonyButtonActions() async throws {
        let probe = AudioVolumeProbe(device: speakers, percent: 80)
        probe.blockNextRead = true
        let worker = AudioOutputVolumeWorker(backend: probe.backend)
        let model = SystemOutputVolumeModel(worker: worker, currentDevice: { probe.current })
        let refresh = Task { await model.refresh() }
        try await waitFor { probe.readStarted }
        model.change(by: 10); model.change(by: 10)
        XCTAssertNil(model.percent) // Do not invent a volume before the real baseline loads.
        XCTAssertTrue(probe.writes.isEmpty)
        probe.release.signal()
        await refresh.value
        await worker.drain()
        try await waitFor { model.percent == 100 }
        XCTAssertEqual(probe.writes.map(\.percent), [90, 100])
        XCTAssertFalse(probe.readOnMain)
        XCTAssertFalse(probe.writeOnMain)
    }

    func testButtonOrderPreservesClampingAtBothVolumeBoundaries() async throws {
        for initial in [95, 5] {
            let probe = AudioVolumeProbe(device: speakers, percent: initial)
            let worker = AudioOutputVolumeWorker(backend: probe.backend)
            let model = SystemOutputVolumeModel(worker: worker, currentDevice: { probe.current })
            await model.refresh()
            model.change(by: initial == 95 ? 10 : -10)
            model.change(by: initial == 95 ? -10 : 10)
            await worker.drain()
            let expected = initial == 95 ? 90 : 10
            try await waitFor { model.percent == expected }
            XCTAssertEqual(probe.writes.map(\.percent), initial == 95 ? [100, 90] : [0, 10])
        }
    }

    func testSliderKeepsOnlyLatestPendingValueAndReadDoesNotWrite() async throws {
        let probe = AudioVolumeProbe(device: speakers, percent: 40)
        probe.blockNextRead = true
        let worker = AudioOutputVolumeWorker(backend: probe.backend)
        let model = SystemOutputVolumeModel(worker: worker, currentDevice: { probe.current })
        let refresh = Task { await model.refresh() }
        try await waitFor { probe.readStarted }
        for value in 1...92 { model.set(value) }
        XCTAssertEqual(model.percent, 92)
        probe.release.signal()
        await refresh.value; await worker.drain()
        try await waitFor { model.percent == 92 }
        XCTAssertEqual(probe.writes.map(\.percent), [92])
        await model.refresh()
        XCTAssertEqual(probe.writes.count, 1)
    }

    func testSliderDoesNotCoalesceAcrossAButtonIntent() async throws {
        let probe = AudioVolumeProbe(device: speakers, percent: 40)
        probe.blockNextRead = true
        let worker = AudioOutputVolumeWorker(backend: probe.backend)
        let model = SystemOutputVolumeModel(worker: worker, currentDevice: { probe.current })
        let refresh = Task { await model.refresh() }
        try await waitFor { probe.readStarted }
        model.set(70); model.change(by: 10); model.set(20)
        probe.release.signal(); await refresh.value; await worker.drain()
        try await waitFor { model.percent == 20 }
        XCTAssertEqual(probe.writes.map(\.percent), [70, 80, 20])
    }

    func testCancelledRefreshAndReusedDeviceIDCannotApplyOldResults() async throws {
        let probe = AudioVolumeProbe(device: speakers, percent: 80)
        probe.blockNextRead = true
        let worker = AudioOutputVolumeWorker(backend: probe.backend)
        let model = SystemOutputVolumeModel(worker: worker, currentDevice: { probe.current })
        let refresh = Task { await model.refresh() }
        try await waitFor { probe.readStarted }
        refresh.cancel()
        model.change(by: 10)
        let replacement = AudioOutputIdentity(object: speakers.object, uid: "different-device")
        probe.current = replacement; probe.percent = 30
        model.set(35)
        probe.release.signal(); await refresh.value; await worker.drain()
        try await waitFor { model.percent == 35 }
        XCTAssertEqual(probe.writes, [.init(device: replacement, percent: 35)])
    }

    func testMissingReadKeepsLegacyBaselineAndExplicitValuesAreBounded() async throws {
        let probe = AudioVolumeProbe(device: speakers, percent: nil)
        let worker = AudioOutputVolumeWorker(backend: probe.backend)
        let model = SystemOutputVolumeModel(worker: worker, currentDevice: { probe.current })
        await model.refresh()
        XCTAssertNil(model.percent)
        model.change(by: 10)
        await worker.drain()
        try await waitFor { model.percent == 60 }
        model.set(-100); await worker.drain()
        model.set(200); await worker.drain()
        try await waitFor { model.percent == 100 }
        XCTAssertEqual(probe.writes.map(\.percent), [60, 0, 100])
    }

    func testNativeWriterRejectsCancelledAndNoncurrentDeviceWithoutWriting() {
        let nonexistent = AudioOutputIdentity(object: 0, uid: "not-a-live-output")
        XCTAssertFalse(AudioOutputVolumeIO.write(nonexistent, percent: 90, onlyLower: false, isAllowed: { false }))
        XCTAssertFalse(AudioOutputVolumeIO.write(nonexistent, percent: 90, onlyLower: false, isAllowed: { true }))
    }

    func testNativeChannelTargetsKeepBalanceAndNeverRaiseAnyChannelDuringSafetyCap() throws {
        let lowered = try XCTUnwrap(AudioOutputVolumeIO.targets(for: [0.8, 0.4, 0], percent: 25, onlyLower: true))
        XCTAssertEqual(lowered[0], 0.25, accuracy: 0.0001)
        XCTAssertEqual(lowered[1], 0.125, accuracy: 0.0001)
        XCTAssertEqual(lowered[2], 0)
        XCTAssertEqual(AudioOutputVolumeIO.targets(for: [0.1, 0.05, 0], percent: 25, onlyLower: true), [0.1, 0.05, 0])
        XCTAssertEqual(AudioOutputVolumeIO.targets(for: [0, 0], percent: 25, onlyLower: true), [0, 0])
        let changed = try XCTUnwrap(AudioOutputVolumeIO.targets(for: [0.8, 0.4], percent: 50, onlyLower: false))
        XCTAssertEqual(changed[0], 0.5, accuracy: 0.0001)
        XCTAssertEqual(changed[1], 0.25, accuracy: 0.0001)
    }

    func testNativeChannelTargetsRejectInvalidLevelsAndBoundExplicitVolume() {
        for invalid: [Float] in [[], [.nan], [.infinity], [-0.1], [1.1]] {
            XCTAssertNil(AudioOutputVolumeIO.targets(for: invalid, percent: 50, onlyLower: false))
        }
        XCTAssertEqual(AudioOutputVolumeIO.targets(for: [0.5, 0.25], percent: Int.min, onlyLower: false), [0, 0])
        XCTAssertEqual(AudioOutputVolumeIO.targets(for: [0.5, 0.25], percent: Int.max, onlyLower: false), [1, 0.5])
    }

    func testRejectedDeviceWriteRestoresActualVolumeInsteadOfShowingRequestedValue() async throws {
        let probe = AudioVolumeProbe(device: speakers, percent: 40)
        let worker = AudioOutputVolumeWorker(backend: .init(currentDevice: { probe.current },
            read: { _ in probe.percent }, write: { _, _, _, _ in false }))
        let model = SystemOutputVolumeModel(worker: worker, currentDevice: { probe.current })
        await model.refresh()
        model.set(80)
        XCTAssertEqual(model.percent, 80)
        await worker.drain()
        try await waitFor { model.percent == 40 }
        XCTAssertTrue(probe.writes.isEmpty)
    }
}

private final class AudioVolumeProbe: @unchecked Sendable {
    struct Write: Equatable { let device: AudioOutputIdentity; let percent: Int }
    private let lock = NSLock()
    private var storedCurrent: AudioOutputIdentity?
    private var storedPercent: Int?
    private var storedAvailable: Set<UInt32> = []
    private var storedStateUnavailable = false
    private var shouldBlock = false
    private var started = false
    private var finished = false
    private var readsMain = false
    private var writesMain = false
    private var recordedWrites: [Write] = []
    let release = DispatchSemaphore(value: 0)
    init(device: AudioOutputIdentity, percent: Int?) { storedCurrent = device; storedPercent = percent }
    var current: AudioOutputIdentity? { get { lock.withLock { storedCurrent } } set { lock.withLock { storedCurrent = newValue } } }
    var percent: Int? { get { lock.withLock { storedPercent } } set { lock.withLock { storedPercent = newValue } } }
    var available: Set<UInt32> { get { lock.withLock { storedAvailable } } set { lock.withLock { storedAvailable = newValue } } }
    var stateUnavailable: Bool { get { lock.withLock { storedStateUnavailable } } set { lock.withLock { storedStateUnavailable = newValue } } }
    var blockNextRead: Bool { get { lock.withLock { shouldBlock } } set { lock.withLock { shouldBlock = newValue } } }
    var readStarted: Bool { lock.withLock { started } }
    var readFinished: Bool { lock.withLock { finished } }
    var readOnMain: Bool { lock.withLock { readsMain } }
    var writeOnMain: Bool { lock.withLock { writesMain } }
    var writes: [Write] { lock.withLock { recordedWrites } }
    var backend: AudioOutputVolumeBackend {
        .init(currentDevice: { self.current }, read: { self.read($0) }, write: { self.write($0, $1, $2, $3) })
    }
    private func read(_ device: AudioOutputIdentity) -> Int? {
        let (block, value) = lock.withLock {
            readsMain = readsMain || Thread.isMainThread
            let block = shouldBlock; shouldBlock = false
            if block { started = true }
            return (block, storedCurrent == device ? storedPercent : nil)
        }
        if block { _ = release.wait(timeout: .now() + 3) }
        lock.withLock { finished = true }
        return value
    }
    private func write(_ device: AudioOutputIdentity, _ value: Int, _ onlyLower: Bool,
                       _ allowed: @Sendable () -> Bool) -> Bool {
        guard allowed() else { return false }
        return lock.withLock {
            writesMain = writesMain || Thread.isMainThread
            guard storedCurrent == device, allowed() else { return false }
            if onlyLower, let actual = storedPercent, actual <= value { return true }
            storedPercent = value; recordedWrites.append(.init(device: device, percent: value))
            return true
        }
    }
}
