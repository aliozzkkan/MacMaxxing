import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class ScreenshotScanRecoveryTests: LocalizedTestCase {
    func testRealDeniedMissingAndNonDirectoryAreNotEmptySuccessAndRecoveryRestoresReady() throws {
        let (directory, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        XCTAssertEqual(ScreenshotHistoryReader.read(defaults: defaults).scanStatus, .ready)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        let denied = ScreenshotHistoryReader.read(defaults: defaults)
        XCTAssertEqual(denied.scanStatus, .unavailable(directoryPath: directory.path, reason: .permissionDenied))
        XCTAssertTrue(denied.items.isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let file = directory.appendingPathComponent("Screenshot retained.png")
        try Data("fixture".utf8).write(to: file)
        let recovered = ScreenshotHistoryReader.read(defaults: defaults)
        XCTAssertEqual(recovered.scanStatus, .ready)
        XCTAssertEqual(recovered.items.map { URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path },
                       [file.resolvingSymlinksInPath().path])
        let missing = directory.appendingPathComponent("offline-volume")
        defaults.set(missing.path, forKey: "location")
        XCTAssertEqual(ScreenshotHistoryReader.read(defaults: defaults).scanStatus,
                       .unavailable(directoryPath: missing.path, reason: .missing))
        defaults.set(file.path, forKey: "location")
        XCTAssertEqual(ScreenshotHistoryReader.read(defaults: defaults).scanStatus,
                       .unavailable(directoryPath: file.path, reason: .readFailed))
    }

    func testFailureLoadingDeleteAndRecoveryPreserveHistoryAndCarryStatus() {
        let old = item("old"), other = item("other"), new = item("new", date: 3)
        var state = ScreenshotHistoryState(items: [old, other])
        let failure = ScreenshotScanStatus.unavailable(directoryPath: "/Volumes/Offline", reason: .missing)
        state.merge(ScreenshotHistorySnapshot(items: [new], scanStatus: failure))
        XCTAssertEqual(Set(state.items.map(\.id)), Set([old.id, other.id]))
        XCTAssertEqual(state.snapshot().scanStatus, failure)
        state.delete(id: old.id)
        XCTAssertEqual(state.snapshot().scanStatus, failure)
        state.merge(ScreenshotHistorySnapshot(items: [], scanStatus: .loading))
        XCTAssertEqual(state.items, [other])
        state.merge(ScreenshotHistorySnapshot(items: [new]))
        XCTAssertEqual(state.items, [new, other])
        XCTAssertEqual(state.snapshot().scanStatus, .ready)
    }

    func testLateFailureCannotReplaceRecoveryAndLateScanCannotRestoreDeletedItem() {
        let existing = item("existing")
        var state = ScreenshotHistoryState()
        XCTAssertTrue(state.merge(.init(items: [existing], scanStartedAtUptime: 20)))
        XCTAssertFalse(state.merge(.init(items: [], scanStatus: .unavailable(directoryPath: "/denied", reason: .permissionDenied), scanStartedAtUptime: 10)))
        XCTAssertEqual(state.snapshot().scanStatus, .ready)
        XCTAssertEqual(state.items, [existing])
        state.delete(id: existing.id)
        state.discardScansStarted(before: 30)
        XCTAssertFalse(state.merge(.init(items: [existing], scanStartedAtUptime: 25)))
        XCTAssertTrue(state.items.isEmpty)
        XCTAssertFalse(state.merge(.init(items: [existing], scanStartedAtUptime: .infinity)))
        XCTAssertTrue(state.items.isEmpty)
        XCTAssertTrue(state.merge(.init(items: [item("new")], scanStartedAtUptime: 31)))
        XCTAssertEqual(state.items.map(\.id), ["new"])
    }

    @MainActor
    func testInitialDeniedPollRetainsInitialFlagUntilFirstSuccessfulBaseline() async {
        let snapshots = ScanSequence([
            .init(items: [], scanStatus: .unavailable(directoryPath: "/denied", reason: .permissionDenied)),
            .init(items: [item("existing")]), .init(items: [item("new")])
        ])
        let done = expectation(description: "denial then baseline then new scan")
        let poller = ScreenshotHistoryPoller { snapshots.next() }
        var flags: [Bool] = []
        poller.start { snapshot, initial in
            flags.append(initial)
            if flags.count == 1 { XCTAssertFalse(snapshot.scanStatus.isReady) }
            if flags.count < 3 { poller.poll() }
            else { poller.stop(); done.fulfill() }
        }
        await fulfillment(of: [done], timeout: 3)
        poller.stop()
        XCTAssertEqual(flags, [true, true, false])
    }

    @MainActor
    func testShelfDeniedBootstrapKeepsPendingPathsAndRecoveredOldFilesDoNotAllPopup() throws {
        let (directory, defaults, suite) = try fixture()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: directory) }
        let pending = item(directory.appendingPathComponent("Screenshot pending.png").path)
        let existing = item(directory.appendingPathComponent("Screenshot existing.png").path)
        defaults.set([pending.path], forKey: "screenshotShelf.pendingPaths")
        let shelf = ScreenshotShelfController(defaults: defaults)
        defer { shelf.close() }
        shelf.configure(enabled: true, initialSnapshot: .init(items: [], scanStatus: .unavailable(directoryPath: directory.path, reason: .permissionDenied)))
        XCTAssertEqual(defaults.stringArray(forKey: "screenshotShelf.pendingPaths"), [pending.path])
        shelf.ingest(.init(items: [pending, existing]))
        XCTAssertEqual(defaults.stringArray(forKey: "screenshotShelf.pendingPaths"), [pending.path])
        shelf.ingest(.init(items: [], scanStatus: .unavailable(directoryPath: directory.path, reason: .missing)))
        XCTAssertEqual(defaults.stringArray(forKey: "screenshotShelf.pendingPaths"), [pending.path])
    }

    private func item(_ path: String, date: TimeInterval = 1) -> ScreenshotHistoryItem {
        .init(id: path, name: URL(fileURLWithPath: path).lastPathComponent, path: path, modifiedAt: Date(timeIntervalSince1970: date))
    }
    private func fixture() throws -> (URL, UserDefaults, String) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("MacMaxxing-scan-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "MacMaxxingTests.scan.\(UUID())"
        let defaults = InMemoryTestDefaults(suiteName: suite)!
        defaults.set(directory.path, forKey: "location")
        return (directory, defaults, suite)
    }
}

private final class ScanSequence: @unchecked Sendable {
    private let lock = NSLock()
    private var snapshots: [ScreenshotHistorySnapshot]
    init(_ snapshots: [ScreenshotHistorySnapshot]) { self.snapshots = snapshots }
    func next() -> ScreenshotHistorySnapshot {
        lock.lock(); defer { lock.unlock() }
        return snapshots.count > 1 ? snapshots.removeFirst() : snapshots[0]
    }
}
