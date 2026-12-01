import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class InternetSpeedTestServiceTests: LocalizedTestCase {
    private func fixture() -> (InternetSpeedTestService, SpeedMeasurementGate, URL) {
        let gate = SpeedMeasurementGate()
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("speed-session-" + UUID().uuidString).appendingPathComponent("result.json")
        return (InternetSpeedTestService(measure: { try await gate.measure($0) }, storageURL: file), gate, file)
    }

    private func result(_ speed: Double = 80) -> InternetSpeedMeasurement {
        .init(downloadMbps: speed, source: "fixture", bytesDownloaded: 1_024, durationSeconds: 1)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<1_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw NSError(domain: "SpeedMeasurementFixtureTimeout", code: 1)
    }

    func testOldProgressAndURLCancellationCannotStopReplacement() async throws {
        let (service, gate, file) = fixture()
        defer { gate.finishAll(); try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        service.start()
        try await wait { gate.requests.count == 1 }
        service.cancel()
        service.start()
        try await wait { gate.requests.count == 2 }
        gate.requests[1].progress(25)
        gate.requests[0].progress(73)
        XCTAssertEqual(service.currentDownloadMbps, 25)
        gate.finish(0, .failure(URLError(.cancelled)))
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(service.isTesting)
        XCTAssertNil(service.lastError)
        XCTAssertEqual(service.currentDownloadMbps, 25)
        gate.finish(1, .success(result()))
        try await wait { !service.isTesting }
        XCTAssertEqual(service.latestMeasurement?.downloadMbps, 80)
    }

    func testLateSuccessDoesNotPublishOrPersistOldMeasurement() async throws {
        let (service, gate, file) = fixture()
        defer { gate.finishAll(); try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        service.start()
        try await wait { gate.requests.count == 1 }
        service.cancel(); service.start()
        try await wait { gate.requests.count == 2 }
        gate.finish(0, .success(result(999)))
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertTrue(service.isTesting)
        XCTAssertNil(service.latestMeasurement)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        gate.finish(1, .success(result(42)))
        try await wait { !service.isTesting }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        let saved = try decoder.decode(InternetSpeedMeasurement.self, from: Data(contentsOf: file))
        XCTAssertEqual(saved.downloadMbps, 42)
    }

    func testOldNetworkFailureDoesNotReplaceCurrentFailureOrNotifications() async throws {
        let (service, gate, _) = fixture()
        defer { gate.finishAll() }
        var changes = 0
        service.onStateChange = { changes += 1 }
        service.start()
        try await wait { gate.requests.count == 1 }
        service.cancel(); service.start()
        try await wait { gate.requests.count == 2 }
        gate.finish(1, .failure(URLError(.notConnectedToInternet)))
        try await wait { !service.isTesting }
        let error = service.lastError
        let before = changes
        gate.finish(0, .failure(URLError(.timedOut)))
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertNotNil(error)
        XCTAssertEqual(service.lastError, error)
        XCTAssertEqual(changes, before)
    }

    func testCancelNotifiesAndRejectsLateProgressFailureAndSuccess() async throws {
        let completions: [Result<InternetSpeedMeasurement, Error>] = [.success(result()), .failure(URLError(.timedOut))]
        for completion in completions {
            let (service, gate, file) = fixture()
            defer { gate.finishAll(); try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            var changes = 0
            service.onStateChange = { changes += 1 }
            service.start()
            try await wait { gate.requests.count == 1 }
            service.cancel()
            XCTAssertEqual(changes, 2)
            gate.requests[0].progress(999)
            gate.finish(0, completion)
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertFalse(service.isTesting)
            XCTAssertNil(service.currentDownloadMbps)
            XCTAssertNil(service.lastError)
            XCTAssertNil(service.latestMeasurement)
            XCTAssertEqual(changes, 2)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }

    func testCurrentCancellationReleasesBusyWithoutAnError() async throws {
        for error in [CancellationError() as Error, URLError(.cancelled)] {
            let (service, gate, _) = fixture()
            defer { gate.finishAll() }
            service.start()
            try await wait { gate.requests.count == 1 }
            gate.finish(0, .failure(error))
            try await wait { !service.isTesting }
            XCTAssertNil(service.lastError)
            service.start()
            try await wait { gate.requests.count == 2 }
            service.cancel()
        }
    }

    func testStateCallbackCanCancelAndRestartBeforeFirstTaskRuns() async throws {
        let (service, gate, _) = fixture()
        defer { gate.finishAll() }
        var replaced = false
        service.onStateChange = {
            if service.isTesting, !replaced {
                replaced = true
                service.cancel()
                service.start()
            }
        }
        service.start()
        try await wait { gate.requests.count == 1 }
        XCTAssertTrue(replaced)
        XCTAssertTrue(service.isTesting)
        service.cancel()
        gate.finishAll()
        try await Task.sleep(for: .milliseconds(10))
        XCTAssertEqual(gate.requests.count, 1)
        XCTAssertFalse(service.isTesting)
    }

    func testRepeatedStartDoesNotCreateConcurrentMeasurement() async throws {
        let (service, gate, _) = fixture()
        defer { gate.finishAll() }
        service.start(); service.start(); service.start()
        try await wait { gate.requests.count == 1 }
        service.start()
        XCTAssertEqual(gate.requests.count, 1)
        service.cancel()
    }

    func testInvalidProgressAndMeasurementCannotReachUIOrDisk() async throws {
        let (service, gate, file) = fixture()
        defer { gate.finishAll(); try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        service.start()
        try await wait { gate.requests.count == 1 }
        gate.requests[0].progress(20)
        for value in [Double.nan, .infinity, -.infinity, 0, -1] { gate.requests[0].progress(value) }
        XCTAssertEqual(service.currentDownloadMbps, 20)
        gate.finish(0, .success(result(.infinity)))
        try await wait { !service.isTesting }
        XCTAssertNotNil(service.lastError)
        XCTAssertNil(service.latestMeasurement)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testLastSuccessfulMeasurementSurvivesFailureAndRestart() async throws {
        let (service, gate, file) = fixture()
        defer { gate.finishAll(); try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        service.start()
        try await wait { gate.requests.count == 1 }
        gate.finish(0, .success(result(51)))
        try await wait { !service.isTesting }
        let original = try Data(contentsOf: file)
        service.start()
        try await wait { gate.requests.count == 2 }
        gate.finish(1, .failure(URLError(.notConnectedToInternet)))
        try await wait { !service.isTesting }
        XCTAssertEqual(service.latestMeasurement?.downloadMbps, 51)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(InternetSpeedTestService(storageURL: file).latestMeasurement?.downloadMbps, 51)
    }

    func testOversizedOrInvalidCachedMeasurementIsNotLoadedOrOverwritten() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("speed-cache-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        for bytes in [Data(repeating: 65, count: 1_024 * 1_024 + 1), Data("{\"downloadMbps\":-1}".utf8)] {
            try bytes.write(to: file)
            XCTAssertNil(InternetSpeedTestService(storageURL: file).latestMeasurement)
            XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
}

@MainActor
private final class SpeedMeasurementGate {
    struct Request {
        let progress: @MainActor (Double) -> Void
        var continuation: CheckedContinuation<InternetSpeedMeasurement, Error>?
    }
    private(set) var requests: [Request] = []
    func measure(_ progress: @escaping @MainActor (Double) -> Void) async throws -> InternetSpeedMeasurement {
        try await withCheckedThrowingContinuation { requests.append(.init(progress: progress, continuation: $0)) }
    }
    func finish(_ index: Int, _ result: Result<InternetSpeedMeasurement, Error>) {
        let continuation = requests[index].continuation
        requests[index].continuation = nil
        continuation?.resume(with: result)
    }
    func finishAll() {
        for index in requests.indices { finish(index, .failure(CancellationError())) }
    }
}
