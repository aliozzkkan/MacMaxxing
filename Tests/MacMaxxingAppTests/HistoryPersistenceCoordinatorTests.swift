import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryPersistenceCoordinatorTests: XCTestCase {
    private final class MemoryDisk: @unchecked Sendable {
        private let lock = NSLock()
        var readable = true
        var failures = 0
        var writes = 0
        var reads = 0
        var data: PersistedHistoryData
        init(_ data: PersistedHistoryData = .empty) { self.data = data }
        func read() -> HistoryPersistenceStore.LoadResult {
            lock.withLock { reads += 1; return .init(data: data, isAvailable: readable) }
        }
        func write(_ data: PersistedHistoryData) -> Bool {
            lock.withLock {
                writes += 1
                if failures > 0 { failures -= 1; return false }
                self.data = data
                return true
            }
        }
        func configure(readable: Bool? = nil, failures: Int? = nil) {
            lock.withLock {
                if let readable { self.readable = readable }
                if let failures { self.failures = failures }
            }
        }
        var writeCount: Int { lock.withLock { writes } }
        var readCount: Int { lock.withLock { reads } }
        var snapshot: PersistedHistoryData { lock.withLock { data } }
    }

    private func coordinator(_ disk: MemoryDisk, saveDelay: Double = 0) -> HistoryPersistenceCoordinator {
        HistoryPersistenceCoordinator(read: { disk.read() }, write: { disk.write($0) },
                                      availability: { _ in .present }, retryDelay: 0.01, saveDelay: saveDelay)
    }

    private func entry(_ id: String, key: String? = nil, date: Date = Date()) -> PersistedClipboardEntry {
        .init(item: .init(id: id, kind: .text, title: id, detail: nil, searchText: id, copiedAt: date,
                         deduplicationKey: key ?? "text:" + id), payload: .text(id))
    }

    private var screenshot: ScreenshotHistoryItem {
        .init(id: "shot", name: "shot.png", path: "/fixture/shot.png", modifiedAt: Date())
    }

    func testUnavailableStartupKeepsPendingCopyAndBothOriginalSections() async {
        let disk = MemoryDisk(.init(clipboardEntries: [entry("old")], screenshots: [screenshot]))
        disk.configure(readable: false)
        let worker = coordinator(disk)
        worker.submit(.recordClipboard(entry("new"), capacity: 100, pins: []))
        let failed = await worker.flush()
        XCTAssertFalse(failed.isLoaded)
        XCTAssertFalse(failed.isSaved)
        XCTAssertEqual(disk.writeCount, 0)
        disk.configure(readable: true)
        let recovered = await worker.flush()
        XCTAssertTrue(recovered.isSaved)
        XCTAssertEqual(recovered.data.clipboardEntries.map(\.item.id), ["new", "old"])
        XCTAssertEqual(recovered.data.screenshots.map(\.id), ["shot"])
    }

    func testClosingFlushReturnsUnavailableStartupInsteadOfRetryingWithoutLimit() async {
        let disk = MemoryDisk()
        disk.configure(readable: false)
        let worker = coordinator(disk, saveDelay: 10)
        worker.submit(.recordClipboard(entry("pending"), capacity: 100, pins: []))
        let result = await worker.flushLatest()
        XCTAssertFalse(result.isLoaded)
        XCTAssertFalse(result.isSaved)
        XCTAssertEqual(disk.writeCount, 0)
    }

    func testClearDuringFailedStartupDoesNotResurrectOldCopiesOrClearScreenshots() async {
        let disk = MemoryDisk(.init(clipboardEntries: [entry("old")], screenshots: [screenshot]))
        disk.configure(readable: false)
        let worker = coordinator(disk)
        worker.submit(.recordClipboard(entry("before-clear"), capacity: 100, pins: []))
        worker.submit(.clearClipboard)
        worker.submit(.recordClipboard(entry("after-clear"), capacity: 100, pins: []))
        _ = await worker.flush()
        disk.configure(readable: true)
        let value = await worker.flush()
        XCTAssertEqual(value.data.clipboardEntries.map(\.item.id), ["after-clear"])
        XCTAssertEqual(value.data.screenshots.map(\.id), ["shot"])
    }

    func testDeleteOfCopyMadeBeforeRestoreAlsoRemovesItsOldDuplicate() async {
        let disk = MemoryDisk(.init(clipboardEntries: [entry("old-id", key: "same")], screenshots: []))
        disk.configure(readable: false)
        let worker = coordinator(disk)
        worker.submit(.recordClipboard(entry("new-id", key: "same"), capacity: 100, pins: []))
        worker.submit(.deleteClipboard(ids: ["new-id"], keys: ["same"]))
        _ = await worker.flush()
        disk.configure(readable: true)
        let value = await worker.flush()
        XCTAssertTrue(value.data.clipboardEntries.isEmpty)
    }

    func testFailedWriteAutomaticallyRetriesWithoutAnotherClipboardEvent() async throws {
        let disk = MemoryDisk()
        disk.configure(failures: 1)
        let worker = coordinator(disk)
        let persisted = expectation(description: "Retried pending content")
        let gate = Once()
        worker.observe { update in
            if update.isSaved && !update.data.clipboardEntries.isEmpty && gate.claim() { persisted.fulfill() }
        }
        worker.submit(.recordClipboard(entry("retry"), capacity: 100, pins: []))
        await fulfillment(of: [persisted], timeout: 2)
        XCTAssertGreaterThanOrEqual(disk.writeCount, 2)
        XCTAssertEqual(disk.snapshot.clipboardEntries.map(\.item.id), ["retry"])
    }

    func testFailedSnapshotIsReplacedByLatestEditsBeforeRetry() async {
        let disk = MemoryDisk()
        disk.configure(failures: 1)
        let worker = coordinator(disk, saveDelay: 10)
        worker.submit(.recordClipboard(entry("first"), capacity: 100, pins: []))
        let first = await worker.flush()
        XCTAssertFalse(first.isSaved)
        worker.submit(.clearClipboard)
        worker.submit(.recordClipboard(entry("latest"), capacity: 100, pins: []))
        let latest = await worker.flush()
        XCTAssertTrue(latest.isSaved)
        XCTAssertEqual(disk.snapshot.clipboardEntries.map(\.item.id), ["latest"])
    }

    func testInterleavedSectionsAndConcurrentSubmissionsDoNotLoseRecords() async {
        let disk = MemoryDisk()
        let worker = coordinator(disk, saveDelay: 10)
        let entries = (0..<50).map { entry("copy-\($0)") }
        await withTaskGroup(of: Void.self) { group in
            for entry in entries {
                group.addTask { worker.submit(.recordClipboard(entry, capacity: 100, pins: [])) }
            }
        }
        worker.submit(.mergeScreenshots(.init(items: [screenshot])))
        let value = await worker.flush()
        XCTAssertEqual(Set(value.data.clipboardEntries.map(\.item.id)), Set(entries.map(\.item.id)))
        XCTAssertEqual(value.data.screenshots.map(\.id), ["shot"])
        XCTAssertEqual(disk.writeCount, 1)
        worker.submit(.deleteScreenshot(screenshot.path))
        let deleted = await worker.flush()
        XCTAssertTrue(deleted.data.screenshots.isEmpty)
        XCTAssertEqual(deleted.data.clipboardEntries.count, 50)
    }

    func testUnchangedSnapshotDoesNotReadOrWriteWholeHistoryAgain() async {
        let shot = screenshot
        let disk = MemoryDisk(.init(clipboardEntries: [entry("old")], screenshots: [shot]))
        let worker = coordinator(disk)
        worker.submit(.mergeScreenshots(.init(items: [shot])))
        let value = await worker.flush()
        XCTAssertTrue(value.isSaved)
        XCTAssertEqual(disk.writeCount, 0)
        XCTAssertEqual(disk.readCount, 1)
    }

    func testReadPermissionRecoveryRetriesWithoutAnotherUserAction() async {
        let disk = MemoryDisk(.init(clipboardEntries: [entry("old")], screenshots: []))
        disk.configure(readable: false)
        let worker = coordinator(disk)
        worker.submit(.recordClipboard(entry("new"), capacity: 100, pins: []))
        let unavailable = await worker.flush()
        XCTAssertFalse(unavailable.isSaved)
        let recovered = expectation(description: "Read retry restores old and new copies")
        let gate = Once()
        worker.observe { update in
            if update.isSaved && update.data.clipboardEntries.count == 2 && gate.claim() { recovered.fulfill() }
        }
        disk.configure(readable: true)
        await fulfillment(of: [recovered], timeout: 2)
        XCTAssertEqual(Set(disk.snapshot.clipboardEntries.map(\.item.id)), ["old", "new"])
    }

    func testPolicyDuringUnavailableStartupPreservesPinsAndExpiresOnlyOldOrdinaryCopies() async {
        let now = Date()
        let old = now.addingTimeInterval(-3 * 3_600)
        let disk = MemoryDisk(.init(clipboardEntries: [entry("expired", date: old), entry("pinned", date: old)], screenshots: []))
        disk.configure(readable: false)
        let worker = coordinator(disk)
        worker.submit(.clipboardPolicy(retentionHours: 1, pins: ["text:pinned"], now: now))
        worker.submit(.recordClipboard(entry("new", date: now), capacity: 2, pins: ["text:pinned"]))
        _ = await worker.flush()
        disk.configure(readable: true)
        let value = await worker.flush()
        XCTAssertTrue(value.isSaved)
        XCTAssertEqual(value.data.clipboardEntries.map(\.item.id), ["pinned", "new"])
    }

    @MainActor
    func testSlowWriteKeepsUIResponsiveAndFlushDetectsEditsSubmittedWhileWriting() async {
        let started = expectation(description: "Writer started")
        let release = DispatchSemaphore(value: 0)
        let once = Once()
        let disk = MemoryDisk()
        let worker = HistoryPersistenceCoordinator(read: { disk.read() }, write: { value in
            if once.claim() {
                started.fulfill()
                _ = release.wait(timeout: .now() + 3)
            }
            return disk.write(value)
        }, availability: { _ in .present }, saveDelay: 10)
        worker.submit(.recordClipboard(entry("first"), capacity: 100, pins: []))
        let flushing = Task { await worker.flush() }
        await fulfillment(of: [started], timeout: 1)
        let responsive = expectation(description: "Main actor runs during blocked write")
        Task { @MainActor in responsive.fulfill() }
        await fulfillment(of: [responsive], timeout: 0.5)
        worker.submit(.clearClipboard)
        worker.submit(.recordClipboard(entry("last"), capacity: 100, pins: []))
        release.signal()
        let earlier = await flushing.value
        XCTAssertTrue(earlier.isSaved)
        XCTAssertFalse(worker.isCurrent(earlier.revision))
        let latest = await worker.flush()
        XCTAssertTrue(latest.isSaved)
        XCTAssertTrue(worker.isCurrent(latest.revision))
        XCTAssertEqual(disk.snapshot.clipboardEntries.map(\.item.id), ["last"])
    }

    func testClosingFlushIncludesClearSubmittedDuringSlowWrite() async {
        let started = expectation(description: "Closing write started")
        let release = DispatchSemaphore(value: 0)
        let once = Once()
        let disk = MemoryDisk()
        let worker = HistoryPersistenceCoordinator(read: { disk.read() }, write: { value in
            if once.claim() {
                started.fulfill()
                _ = release.wait(timeout: .now() + 3)
            }
            return disk.write(value)
        }, availability: { _ in .present }, saveDelay: 10)
        worker.submit(.recordClipboard(entry("private copy"), capacity: 100, pins: []))
        let closing = Task { await worker.flushLatest() }
        await fulfillment(of: [started], timeout: 1)
        worker.submit(.clearClipboard)
        release.signal()
        let result = await closing.value
        XCTAssertTrue(result.isSaved)
        XCTAssertTrue(worker.isCurrent(result.revision))
        XCTAssertTrue(disk.snapshot.clipboardEntries.isEmpty)
    }

    @MainActor
    func testSlowStartupAndLateRestoreKeepUIResponsiveAndRespectClear() async throws {
        let started = expectation(description: "Reader started")
        let gate = DispatchSemaphore(value: 0)
        let disk = MemoryDisk(.init(clipboardEntries: [entry("old")], screenshots: []))
        let worker = HistoryPersistenceCoordinator(read: {
            started.fulfill()
            _ = gate.wait(timeout: .now() + 3)
            return disk.read()
        }, write: { disk.write($0) }, availability: { _ in .present })
        let suite = "history-responsive-" + UUID().uuidString
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard(name: .init(suite))
        defer { board.releaseGlobally() }
        let store = ClipboardHistoryStore(pasteboard: board, persistenceCoordinator: worker,
                                          pinDefaults: defaults, frontmostAppID: { nil })
        await fulfillment(of: [started], timeout: 1)
        let responsive = expectation(description: "Main actor runs while disk is blocked")
        Task { @MainActor in responsive.fulfill() }
        await fulfillment(of: [responsive], timeout: 0.5)
        board.clearContents(); board.setString("before clear", forType: .string)
        XCTAssertTrue(store.poll())
        store.clear()
        board.clearContents(); board.setString("after clear", forType: .string)
        XCTAssertTrue(store.poll())
        XCTAssertEqual(store.snapshot().items.map(\.title), ["after clear"])
        gate.signal()
        let saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.snapshot().items.map(\.title), ["after clear"])
        XCTAssertEqual(disk.snapshot.clipboardEntries.map(\.item.title), ["after clear"])
    }

    @MainActor
    func testRealDeniedColdReadRecoversWithoutDiscardingOldHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-cold-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path); try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("history.json")
        let writer = HistoryPersistenceStore(fileURL: url)
        XCTAssertTrue(writer.save(.init(clipboardEntries: [entry("original")], screenshots: [])))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        let suite = "history-cold-" + UUID().uuidString
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let board = NSPasteboard(name: .init(suite))
        defer { board.releaseGlobally() }
        let store = ClipboardHistoryStore(pasteboard: board, persistenceStore: HistoryPersistenceStore(fileURL: url),
                                          pinDefaults: defaults, frontmostAppID: { nil })
        board.clearContents(); board.setString("new copy", forType: .string)
        XCTAssertTrue(store.poll())
        let failed = await store.flush()
        XCTAssertFalse(failed)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        let recovered = await store.flush()
        XCTAssertTrue(recovered)
        XCTAssertEqual(Set(writer.load().clipboardEntries.map(\.item.title)), ["original", "new copy"])
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var claimed = false
        func claim() -> Bool { lock.withLock { if claimed { return false }; claimed = true; return true } }
    }

    func testSubmitReportsRejectedMutationInsteadOfDroppingSilently() {
        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func add(_ value: String) { lock.withLock { items.append(value) } }
            var values: [String] { lock.withLock { items } }
        }
        let disk = MemoryDisk()
        let recorder = Recorder()
        let coordinator = HistoryPersistenceCoordinator(
            read: { disk.read() }, write: { disk.write($0) }, availability: { _ in .present },
            retryDelay: 0.01, saveDelay: 0, maximumEncodedBytes: 0,
            submissionFailureHandler: { _, error in recorder.add(String(describing: error)) })
        let revision = coordinator.submit(.recordClipboard(entry("a"), capacity: 10, pins: []))
        XCTAssertNil(revision)
        XCTAssertEqual(recorder.values, [String(describing: HistoryAdmissionFailure.historyLimit)])
    }
}
