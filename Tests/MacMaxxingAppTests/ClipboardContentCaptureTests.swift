import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class ClipboardContentCaptureTests: LocalizedTestCase {
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var ranOnMain = false
        let release = DispatchSemaphore(value: 0)
        let blocked: Int
        init(blocked: Int = 1) { self.blocked = blocked }
        var calls: Int { lock.withLock { count } }
        var mainThread: Bool { lock.withLock { ranOnMain } }
        func enter() throws {
            let call = lock.withLock { count += 1; ranOnMain = ranOnMain || Thread.isMainThread; return count }
            if call == blocked, release.wait(timeout: .now() + 5) != .success { throw CocoaError(.fileReadUnknown) }
        }
    }

    private struct Fixture {
        let store: ClipboardHistoryStore
        let board: NSPasteboard
        let disk: HistoryPersistenceStore
        let worker: HistoryPersistenceCoordinator
    }

    private func fixture(contentWorker: ClipboardContentCaptureWorker = .init(),
                         sourceBudget: Int = 512 * 1_024 * 1_024,
                         _ body: @MainActor (Fixture) async throws -> Void) async throws {
        let name = "clipboard-content-" + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: name))
        let board = NSPasteboard(name: .init(name))
        let disk = HistoryPersistenceStore(fileURL: root.appendingPathComponent("history.json"))
        let worker = HistoryPersistenceCoordinator(store: disk)
        let store = ClipboardHistoryStore(pasteboard: board, persistenceCoordinator: worker, pinDefaults: defaults,
            contentWorker: contentWorker, maximumQueuedImageBytes: sourceBudget, frontmostAppID: { nil })
        defer { defaults.removePersistentDomain(forName: name); board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
        do { try await body(.init(store: store, board: board, disk: disk, worker: worker)) }
        catch { await store.drainImageCaptures(); _ = await store.flush(); throw error }
        await store.drainImageCaptures()
        _ = await store.flush()
    }

    private func put(_ text: String, _ board: NSPasteboard) {
        board.clearContents(); XCTAssertTrue(board.setString(text, forType: .string))
    }
    private func large(_ suffix: String = "") -> String { "  Ö😀\n\t" + String(repeating: "content ", count: 12_000) + suffix }
    private func started(_ gate: Gate, call: Int = 1) async throws {
        for _ in 0..<500 { if gate.calls >= call { return }; try await Task.sleep(for: .milliseconds(2)) }
        throw NSError(domain: "ClipboardContentGateTimeout", code: 1)
    }

    func testLargeTextRunsOffMainAndKeepsExactObservedCopyBehindNewerText() async throws {
        let gate = Gate(); defer { gate.release.signal() }
        try await fixture(contentWorker: .init(beforeMetadata: { try gate.enter() })) { f in
            let text = large()
            put(text, f.board); XCTAssertFalse(f.store.poll())
            try await started(gate)
            XCTAssertFalse(gate.mainThread)
            XCTAssertTrue(f.store.hasPendingCaptures)
            put("newer", f.board); XCTAssertTrue(f.store.poll())
            XCTAssertEqual(f.store.snapshot().items.first?.title, "newer")
            gate.release.signal()
            let saved = await f.store.flush(); XCTAssertTrue(saved)
            XCTAssertFalse(f.store.hasPendingCaptures)
            let entries = f.disk.load().clipboardEntries
            XCTAssertEqual(entries.compactMap(\.payload.text), ["newer", text])
            let captured = try XCTUnwrap(entries.last)
            let collapsed = text.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            XCTAssertEqual(captured.item.title, "\(collapsed.prefix(61))...")
            XCTAssertEqual(captured.item.detail, "\(text.count) karakter")
            XCTAssertEqual(captured.item.searchText, text)
            XCTAssertEqual(captured.item.deduplicationKey, "text:" + text)
            XCTAssertEqual(f.board.string(forType: .string), "newer")
        }
    }

    func testRapidLargeCopiesRetainEachOwnedSnapshotAndChronology() async throws {
        let gate = Gate(); defer { gate.release.signal() }
        try await fixture(contentWorker: .init(beforeMetadata: { try gate.enter() })) { f in
            let copies = [large("first"), large("second"), large("third")]
            put(copies[0], f.board); _ = f.store.poll(); try await started(gate)
            put(copies[1], f.board); _ = f.store.poll()
            put(copies[2], f.board); _ = f.store.poll()
            gate.release.signal()
            _ = await f.store.flush()
            XCTAssertEqual(gate.calls, 3)
            XCTAssertEqual(f.disk.load().clipboardEntries.compactMap(\.payload.text), Array(copies.reversed()))
        }
    }

    func testLargeFileGroupPreservesPathsAndExactMetadata() async throws {
        try await fixture { f in
            let urls = (0..<40).map { URL(fileURLWithPath: "/fixture/F\($0) Ö.txt") }
            f.board.clearContents(); XCTAssertTrue(f.board.writeObjects(urls as [NSURL]))
            XCTAssertFalse(f.store.poll())
            _ = await f.store.flush()
            let entry = try XCTUnwrap(f.disk.load().clipboardEntries.first)
            XCTAssertEqual(entry.payload.filePaths, urls.map(\.path))
            XCTAssertEqual(entry.item.title, "F0 Ö.txt ve 39 dosya daha")
            XCTAssertEqual(entry.item.detail, urls[0].path)
            XCTAssertEqual(entry.item.searchText, urls.map(\.path).joined(separator: " "))
            XCTAssertEqual(entry.item.deduplicationKey, "files:" + urls.map(\.path).joined(separator: "\u{1f}"))
        }
    }

    func testClearCancelsOldAndQueuedLargeCopiesButFreshCopyIsRecorded() async throws {
        let gate = Gate(); defer { gate.release.signal() }
        try await fixture(contentWorker: .init(beforeMetadata: { try gate.enter() })) { f in
            put(large("old"), f.board); _ = f.store.poll(); try await started(gate)
            put(large("queued"), f.board); _ = f.store.poll()
            f.store.clear()
            let fresh = large("fresh")
            put(fresh, f.board); _ = f.store.poll()
            gate.release.signal()
            _ = await f.store.flush()
            XCTAssertEqual(gate.calls, 2)
            XCTAssertEqual(f.disk.load().clipboardEntries.compactMap(\.payload.text), [fresh])
        }
    }

    func testDeletePreventsDelayedDuplicateFromResurrectingRecord() async throws {
        let gate = Gate(blocked: 2); defer { gate.release.signal() }
        try await fixture(contentWorker: .init(beforeMetadata: { try gate.enter() })) { f in
            let text = large()
            put(text, f.board); _ = f.store.poll(); _ = await f.store.flush()
            let id = try XCTUnwrap(f.store.snapshot().items.first?.id)
            put(text, f.board); _ = f.store.poll(); try await started(gate, call: 2)
            f.store.deleteItem(id: id)
            gate.release.signal()
            _ = await f.store.flush()
            XCTAssertTrue(f.store.snapshot().items.isEmpty)
            XCTAssertTrue(f.disk.load().clipboardEntries.isEmpty)
        }
    }

    func testStalePlanRecomputesAfterPinAndNewCopyWithoutEvictingPin() async throws {
        let gate = Gate(); defer { gate.release.signal() }
        try await fixture(contentWorker: .init(beforePlan: { try gate.enter() })) { f in
            var prefs = LegacyTestDefaults.clipboardHistory; prefs.maximumRows = 2
            f.store.updatePreferences(prefs)
            put("keep", f.board); _ = f.store.poll()
            let id = try XCTUnwrap(f.store.snapshot().items.first?.id)
            put(large(), f.board); _ = f.store.poll(); try await started(gate)
            f.store.togglePin(id: id)
            put("newer", f.board); _ = f.store.poll()
            gate.release.signal()
            _ = await f.store.flush()
            XCTAssertGreaterThanOrEqual(gate.calls, 2)
            XCTAssertTrue(f.store.isPinned(id: id))
            XCTAssertEqual(f.store.snapshot().items.map(\.title), ["keep", "newer"])
        }
    }

    func testQueueRefusalPreservesOriginalPasteboardAndPinnedHistory() async throws {
        let gate = Gate(); defer { gate.release.signal() }
        let first = large("accepted")
        try await fixture(contentWorker: .init(beforeMetadata: { try gate.enter() }), sourceBudget: first.utf8.count) { f in
            put("pin", f.board); _ = f.store.poll()
            let id = try XCTUnwrap(f.store.snapshot().items.first?.id); f.store.togglePin(id: id)
            put(first, f.board); _ = f.store.poll(); try await started(gate)
            var issues = 0; f.store.onCaptureIssue = { _ in issues += 1 }
            let rejected = large("refused")
            put(rejected, f.board); _ = f.store.poll()
            XCTAssertEqual(issues, 1)
            XCTAssertEqual(f.board.string(forType: .string), rejected)
            XCTAssertTrue(f.store.isPinned(id: id))
            gate.release.signal()
            _ = await f.store.flush()
            XCTAssertEqual(f.disk.load().clipboardEntries.compactMap(\.payload.text), ["pin", first])
        }
    }

    func testPreparedMutationRetainsExactCostAndCannotCrossCoordinatorOwner() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-prepared-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = HistoryPersistenceStore(fileURL: root.appendingPathComponent("history.json"))
        let owner = HistoryPersistenceCoordinator(store: disk)
        let other = HistoryPersistenceCoordinator(read: { .init(data: .empty, isAvailable: false) }, write: { _ in false })
        let worker = ClipboardContentCaptureWorker()
        let capture = try await worker.metadata(.text(large("\"\\\n")))
        let planned = try await worker.plan(capture, state: .init(), payloads: [:], copiedAt: Date(),
            capacity: 100, pins: [], costs: [:], coordinator: owner)
        let plan = try XCTUnwrap(planned)
        XCTAssertThrowsError(try other.trySubmit(plan.mutation))
        XCTAssertEqual(other.pendingClipboardBudget.count, 0)
        try owner.trySubmit(plan.mutation)
        let result = await owner.flushLatest()
        XCTAssertTrue(result.isSaved)
        let entry = try XCTUnwrap(result.data.clipboardEntries.first)
        XCTAssertEqual(plan.costs[entry.item.id], try HistoryEncodingBudget.entryEncodedSize(entry))
        XCTAssertEqual(disk.load().clipboardEntries.first?.payload.text, large("\"\\\n"))
    }
}
