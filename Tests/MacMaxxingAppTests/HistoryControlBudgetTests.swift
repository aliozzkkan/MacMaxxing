import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryControlBudgetTests: XCTestCase {
    private final class Disk: @unchecked Sendable {
        private let lock = NSLock()
        private var readable = false
        private var data = PersistedHistoryData.empty
        func read() -> HistoryPersistenceStore.LoadResult {
            lock.withLock { .init(data: data, isAvailable: readable) }
        }
        func write(_ value: PersistedHistoryData) -> Bool { lock.withLock { data = value }; return true }
        func allowRead() { lock.withLock { readable = true } }
    }

    private func makeWorker(_ disk: Disk, count: Int = 4, bytes: Int = 4_096) -> HistoryPersistenceCoordinator {
        HistoryPersistenceCoordinator(read: { disk.read() }, write: { disk.write($0) },
                                      availability: { _ in .present }, retryDelay: 30, saveDelay: 30,
                                      maximumPendingCommandCount: count, maximumPendingControlBytes: bytes)
    }
    private func shot(_ name: String) -> ScreenshotHistoryItem {
        .init(id: name, name: name + ".png", path: "/fixture/" + name,
              modifiedAt: Date(timeIntervalSince1970: 100))
    }

    func testColdScreenCommandsHaveHardLimitWithoutDroppingAcceptedOrder() async throws {
        let disk = Disk(), worker = makeWorker(disk)
        let first = shot("first"), next = shot("next")
        try worker.trySubmit(.mergeScreenshots(.init(items: [first])))
        try worker.trySubmit(.deleteScreenshot(first.path))
        try worker.trySubmit(.mergeScreenshots(.init(items: [next])))
        let revision = try worker.trySubmit(.deleteScreenshot(next.path))
        XCTAssertEqual(worker.pendingCommandBudget.count, 4)
        XCTAssertThrowsError(try worker.trySubmit(.mergeScreenshots(.init(items: [first]))))
        XCTAssertTrue(worker.isCurrent(revision))
        disk.allowRead()
        let result = await worker.flushLatest()
        XCTAssertTrue(result.isSaved)
        XCTAssertTrue(result.data.screenshots.isEmpty)
        XCTAssertEqual(worker.pendingCommandBudget.count, 0)
        XCTAssertEqual(worker.pendingCommandBudget.controlBytes, 0)
    }

    func testControlByteLimitRejectsBeforeRetainingLongPaths() async throws {
        let disk = Disk(), worker = makeWorker(disk, bytes: 128)
        let revision = try worker.trySubmit(.deleteScreenshot("a"))
        XCTAssertThrowsError(try worker.trySubmit(.deleteScreenshot(String(repeating: "x", count: 64))))
        XCTAssertEqual(worker.pendingCommandBudget.count, 1)
        XCTAssertEqual(worker.pendingCommandBudget.controlBytes, 65)
        XCTAssertTrue(worker.isCurrent(revision))
        disk.allowRead()
        _ = await worker.flushLatest()
        XCTAssertNoThrow(try worker.trySubmit(.deleteScreenshot(String(repeating: "x", count: 64))))
    }

    func testZeroRetentionNeverConsumesCommandCapacity() throws {
        let disk = Disk(), worker = makeWorker(disk, count: 1)
        try worker.trySubmit(.deleteScreenshot("a"))
        for _ in 0..<1_000 {
            try worker.trySubmit(.clipboardPolicy(retentionHours: 0, pins: ["pin"], now: Date()))
        }
        XCTAssertEqual(worker.pendingCommandBudget.count, 1)
    }

    func testClearReleasesClipboardControlBudgetButKeepsScreenshots() async throws {
        let disk = Disk(), worker = makeWorker(disk, count: 2)
        let first = shot("first")
        try worker.trySubmit(.mergeScreenshots(.init(items: [first])))
        try worker.trySubmit(.deleteClipboard(ids: ["id"], keys: [String(repeating: "a", count: 200)]))
        let before = worker.pendingCommandBudget.controlBytes
        try worker.trySubmit(.clearClipboard)
        XCTAssertEqual(worker.pendingCommandBudget.count, 2)
        XCTAssertLessThan(worker.pendingCommandBudget.controlBytes, before)
        disk.allowRead()
        let result = await worker.flushLatest()
        XCTAssertEqual(result.data.screenshots, [first])
    }

    func testRejectedClearCannotDiscardAlreadyAcceptedScreenshotCommands() async throws {
        let disk = Disk(), worker = makeWorker(disk, count: 1)
        let first = shot("first")
        let revision = try worker.trySubmit(.mergeScreenshots(.init(items: [first])))
        XCTAssertThrowsError(try worker.trySubmit(.clearClipboard))
        XCTAssertTrue(worker.isCurrent(revision))
        XCTAssertEqual(worker.pendingCommandBudget.count, 1)
        disk.allowRead()
        let result = await worker.flushLatest()
        XCTAssertEqual(result.data.screenshots, [first])
    }

    func testPinsAndScreenshotMetadataCountTowardControlBudget() throws {
        let disk = Disk(), worker = makeWorker(disk, bytes: 128)
        XCTAssertThrowsError(try worker.trySubmit(.clipboardPolicy(retentionHours: 1,
                                                                 pins: [String(repeating: "p", count: 65)], now: Date())))
        XCTAssertThrowsError(try worker.trySubmit(.mergeScreenshots(.init(items: [shot("long-name")]))))
        XCTAssertEqual(worker.pendingCommandBudget.count, 0)
    }

    func testReservedDeletionSurvivesFullQueueAndUnavailableFolder() async throws {
        let disk = Disk()
        let worker = HistoryPersistenceCoordinator(read: { disk.read() }, write: { disk.write($0) },
            availability: { _ in .unavailable }, retryDelay: 30, saveDelay: 30, maximumPendingCommandCount: 2)
        let first = shot("first")
        try worker.trySubmit(.mergeScreenshots(.init(items: [first])))
        let ticket = try worker.reserveScreenshotDeletion(path: first.path)
        XCTAssertEqual(worker.pendingCommandBudget.count, 2)
        XCTAssertThrowsError(try worker.trySubmit(.mergeScreenshots(.init(items: [shot("second")]))))
        disk.allowRead()
        let duringMove = await worker.flushLatest()
        XCTAssertFalse(duringMove.isSaved)
        XCTAssertEqual(duringMove.data.screenshots, [first])
        XCTAssertNotNil(worker.commitScreenshotDeletion(ticket))
        let completed = await worker.flushLatest()
        XCTAssertTrue(completed.isSaved)
        XCTAssertTrue(completed.data.screenshots.isEmpty)
        XCTAssertNil(worker.commitScreenshotDeletion(ticket))
        XCTAssertEqual(worker.pendingCommandBudget.count, 0)
    }

    func testCancelledMoveReleasesReservationAndRetainsOriginalHistory() async throws {
        let disk = Disk(), worker = makeWorker(disk, count: 1)
        let ticket = try worker.reserveScreenshotDeletion(path: shot("first").path)
        XCTAssertThrowsError(try worker.reserveScreenshotDeletion(path: shot("second").path))
        worker.cancelScreenshotDeletion(ticket)
        worker.cancelScreenshotDeletion(ticket)
        XCTAssertEqual(worker.pendingCommandBudget.controlBytes, 0)
        let first = shot("first")
        try worker.trySubmit(.mergeScreenshots(.init(items: [first])))
        disk.allowRead()
        let result = await worker.flushLatest()
        XCTAssertTrue(result.isSaved)
        XCTAssertEqual(result.data.screenshots, [first])
    }

    func testReservationInvalidatesSavedResultBeforeMoveCompletes() async throws {
        let disk = Disk(), worker = makeWorker(disk)
        disk.allowRead()
        let saved = await worker.flushLatest()
        XCTAssertTrue(saved.isSaved)
        XCTAssertTrue(worker.isCurrent(saved.revision))
        let ticket = try worker.reserveScreenshotDeletion(path: shot("first").path)
        XCTAssertFalse(worker.isCurrent(saved.revision))
        let pending = await worker.flushLatest()
        XCTAssertFalse(pending.isSaved)
        worker.cancelScreenshotDeletion(ticket)
        XCTAssertTrue(worker.isCurrent(saved.revision))
    }

    @MainActor
    func testRejectedDeletionPreservesVisibleCopyPinAndPasteboard() async throws {
        let disk = Disk(), worker = makeWorker(disk, count: 2)
        let name = "history-control-ui-" + UUID().uuidString
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: name))
        let board = NSPasteboard(name: .init(name))
        defer { defaults.removePersistentDomain(forName: name); board.releaseGlobally() }
        let store = ClipboardHistoryStore(pasteboard: board, persistenceCoordinator: worker,
                                          pinDefaults: defaults, frontmostAppID: { nil })
        var issues = 0
        store.onCaptureIssue = { _ in issues += 1 }
        board.clearContents()
        XCTAssertTrue(board.setString("keep this copy", forType: .string))
        XCTAssertTrue(store.poll())
        let id = try XCTUnwrap(store.snapshot().items.first?.id)
        store.togglePin(id: id)
        let first = shot("first")
        try worker.trySubmit(.mergeScreenshots(.init(items: [first])))
        store.deleteItem(id: id)
        XCTAssertEqual(issues, 1)
        XCTAssertEqual(store.snapshot().items.first?.id, id)
        XCTAssertTrue(store.isPinned(id: id))
        XCTAssertEqual(board.string(forType: .string), "keep this copy")
        disk.allowRead()
        let saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.snapshot().items.first?.id, id)
        XCTAssertTrue(store.isPinned(id: id))
    }
}
