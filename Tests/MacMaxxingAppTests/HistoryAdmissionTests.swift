import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryAdmissionTests: LocalizedTestCase {
    private func entry(_ id: String, bytes: Int = 200, date: TimeInterval = 100,
                       image: Bool = true) -> PersistedClipboardEntry {
        let payload = image ? PersistedClipboardPayload.image(Data(repeating: 255, count: bytes))
            : .text(String(repeating: "x", count: bytes))
        return .init(item: .init(id: id, kind: image ? .image : .text, title: id, detail: nil,
                                searchText: nil, copiedAt: Date(timeIntervalSince1970: date),
                                deduplicationKey: "key:" + id), payload: payload)
    }

    private func size(_ entries: [PersistedClipboardEntry], shots: [ScreenshotHistoryItem] = []) throws -> Int {
        try HistoryEncodingBudget.encodedSize(of: .init(clipboardEntries: entries, screenshots: shots))
    }

    private func fit(_ entries: [PersistedClipboardEntry], incoming: PersistedClipboardEntry,
                     limit: Int, pins: Set<String> = [], delayed: Bool = false,
                     shots: [ScreenshotHistoryItem] = []) throws -> [PersistedClipboardEntry] {
        try HistoryAdmissionPolicy.fittingClipboard(entries, screenshots: shots, incoming: incoming,
                                                   pins: pins, orderedByCopyTime: delayed, maximumBytes: limit)
    }

    func testExactJSONLimitAndBase64PaddingIncludeScreenshotMetadata() throws {
        let incoming = entry("new", bytes: 301)
        let shot = ScreenshotHistoryItem(id: "shot", name: "Ö \" shot.png", path: "/tmp/a\\b.png",
                                        modifiedAt: Date(timeIntervalSince1970: 100))
        let limit = try size([incoming], shots: [shot])
        XCTAssertEqual(try fit([incoming], incoming: incoming, limit: limit, shots: [shot]), [incoming])
        XCTAssertThrowsError(try fit([incoming], incoming: incoming, limit: limit - 1, shots: [shot]))
    }

    func testOldestUnpinnedLeavesBeforeNewerCopiesOrPinsRegardlessOfRowOrder() throws {
        let old = entry("old", date: 10), newer = entry("newer", date: 20)
        let pinned = entry("pin", date: 1), incoming = entry("incoming", date: 30)
        let result = try fit([pinned, newer, old, incoming], incoming: incoming,
                             limit: size([pinned, newer, incoming]), pins: [pinned.item.deduplicationKey])
        XCTAssertEqual(result.map(\.item.id), ["pin", "newer", "incoming"])
    }

    func testProtectedCopiesThatCannotFitRejectAtomically() throws {
        let pinned = entry("pin"), incoming = entry("new")
        let candidate = [pinned, incoming]
        XCTAssertThrowsError(try fit(candidate, incoming: incoming, limit: size([incoming]),
                                    pins: [pinned.item.deduplicationKey]))
        XCTAssertEqual(candidate, [pinned, incoming])
    }

    func testDelayedOldImageCannotDisplaceNewerOrdinaryCopies() throws {
        let newer = entry("newer", date: 30), incoming = entry("late", date: 20)
        XCTAssertThrowsError(try fit([newer, incoming], incoming: incoming,
                                    limit: size([incoming]), delayed: true))
        let old = entry("old", date: 10)
        XCTAssertEqual(try fit([newer, incoming, old], incoming: incoming,
                               limit: size([newer, incoming]), delayed: true), [newer, incoming])
    }

    func testTextAndFilePathsUseEscapedUTF8BudgetToo() throws {
        let incoming = PersistedClipboardEntry(item: .init(id: "text", kind: .text, title: "😀",
            detail: nil, searchText: "\n\"\\", copiedAt: Date(timeIntervalSince1970: 100),
            deduplicationKey: "text"), payload: .text(String(repeating: "\n\"\\日本語", count: 20)))
        let file = PersistedClipboardEntry(item: .init(id: "file", kind: .file, title: "file",
            detail: nil, searchText: nil, copiedAt: Date(timeIntervalSince1970: 10),
            deduplicationKey: "file"), payload: .files(["/tmp/😀\n\"\\file"]))
        XCTAssertEqual(try fit([incoming, file], incoming: incoming, limit: size([incoming])), [incoming])
        XCTAssertThrowsError(try fit([incoming], incoming: incoming, limit: size([incoming]) - 1))
    }

    func testCachedEntryBudgetMatchesFullEncoderIncludingCommasAndScreenshotSection() throws {
        let entries = [entry("a", bytes: 301), entry("b", bytes: 120, image: false)]
        let shot = ScreenshotHistoryItem(id: "shot", name: "shot", path: "/tmp/shot", modifiedAt: Date())
        let data = PersistedHistoryData(clipboardEntries: entries, screenshots: [shot])
        let costs = try Dictionary(uniqueKeysWithValues: entries.map { ($0.item.id, try HistoryEncodingBudget.entryEncodedSize($0)) })
        let bytes = try HistoryEncodingBudget.encodedSize(of: data)
        XCTAssertEqual(try HistoryAdmissionPolicy.encodedSize(of: data, knownCosts: costs, maximumBytes: bytes), bytes)
        XCTAssertThrowsError(try HistoryAdmissionPolicy.encodedSize(of: data, knownCosts: costs, maximumBytes: bytes - 1))
    }

    func testReplacedPayloadWithSameIdentityUpdatesBudgetBeforeNextPinnedCopy() async throws {
        let large = entry("same", bytes: 300), small = entry("same", bytes: 1)
        let next = entry("next", bytes: 200)
        let limit = try size([small, next])
        let disk = Disk(), worker = coordinator(disk, limit: limit)
        try worker.trySubmit(.recordClipboard(large, capacity: 100, pins: []))
        let first = await worker.flush()
        XCTAssertTrue(first.isSaved)
        try worker.trySubmit(.recordClipboard(small, capacity: 100, pins: [small.item.deduplicationKey]))
        try worker.trySubmit(.recordClipboard(next, capacity: 100, pins: [small.item.deduplicationKey]))
        let result = await worker.flush()
        XCTAssertTrue(result.isSaved)
        XCTAssertEqual(result.data.clipboardEntries, [small, next])
        XCTAssertTrue(result.rejectedClipboard.isEmpty)
        XCTAssertEqual(result.clipboardEntryCosts[small.item.id], try HistoryEncodingBudget.entryEncodedSize(small))
    }

    func testRealWriterSharesLimitAndReopensTrimmedHistory() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-admission-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let old = entry("old", date: 10), incoming = entry("new", date: 20)
        let limit = try size([incoming])
        let url = root.appendingPathComponent("history.json")
        let disk = HistoryPersistenceStore(fileURL: url, maximumEncodedBytes: limit)
        XCTAssertTrue(disk.save(.init(clipboardEntries: [old], screenshots: [])))
        let worker = HistoryPersistenceCoordinator(store: disk)
        try worker.trySubmit(.recordClipboard(incoming, capacity: 100, pins: []))
        let update = await worker.flush()
        XCTAssertTrue(update.isSaved)
        XCTAssertEqual(update.data.clipboardEntries.map(\.item.id), ["new"])
        XCTAssertEqual(disk.load().clipboardEntries.map(\.item.id), ["new"])
        XCTAssertLessThanOrEqual(try Data(contentsOf: url).count, limit)
    }

    func testColdRecoveryTrimsOldOrdinaryEntriesAndReportsPinnedRejection() async throws {
        let old = entry("old", date: 10), incoming = entry("new", date: 20)
        for pinned in [false, true] {
            let disk = Disk(.init(clipboardEntries: [old], screenshots: []), readable: false)
            let worker = coordinator(disk, limit: try max(size([incoming]), size([old.searchableEntry])))
            let revision = try worker.trySubmit(.recordClipboard(incoming, capacity: 100,
                                                                pins: pinned ? [old.item.deduplicationKey] : []))
            let flushResult1 = await worker.flush()
            XCTAssertFalse(flushResult1.isLoaded)
            disk.allowRead()
            let result = await worker.flush()
            XCTAssertTrue(result.isSaved)
            XCTAssertEqual(result.data.clipboardEntries.map(\.item.id), pinned ? ["old"] : ["new"])
            XCTAssertEqual(result.rejectedClipboard.map(\.revision), pinned ? [revision] : [])
            XCTAssertEqual(result.rejectedClipboard.map(\.id), pinned ? ["new"] : [])
        }
    }

    func testPendingQuotaRejectsBeforeRevisionAllocationAndRetainsAcceptedCopies() async throws {
        let disk = Disk(readable: false)
        let first = entry("one"), second = entry("two"), third = entry("end")
        let worker = coordinator(disk, pendingBytes: try size([first]) + size([second]), pendingCount: 2)
        let revision = try worker.trySubmit(.recordClipboard(first, capacity: 100, pins: []))
        try worker.trySubmit(.recordClipboard(second, capacity: 100, pins: []))
        let failed = await worker.flush()
        XCTAssertFalse(failed.isLoaded)
        XCTAssertEqual(worker.pendingClipboardBudget.count, 2)
        XCTAssertThrowsError(try worker.trySubmit(.recordClipboard(third, capacity: 100, pins: [])))
        XCTAssertTrue(worker.isCurrent(revision + 1))
        disk.allowRead()
        let result = await worker.flush()
        XCTAssertTrue(result.isSaved)
        XCTAssertEqual(result.data.clipboardEntries.map(\.item.id), ["two", "one"])
        XCTAssertEqual(worker.pendingClipboardBudget.count, 0)
        XCTAssertEqual(worker.pendingClipboardBudget.bytes, 0)
    }

    func testPendingByteQuotaIncludesEncodedPayloadNotOnlyRecordCount() async throws {
        let disk = Disk(readable: false), first = entry("one"), next = entry("two")
        let worker = coordinator(disk, pendingBytes: try size([first]) + size([next]) - 1)
        try worker.trySubmit(.recordClipboard(first, capacity: 100, pins: []))
        let flushResult2 = await worker.flush()
        XCTAssertFalse(flushResult2.isLoaded)
        XCTAssertThrowsError(try worker.trySubmit(.recordClipboard(next, capacity: 100, pins: [])))
        XCTAssertEqual(worker.pendingClipboardBudget.bytes, try size([first]))
        disk.allowRead()
        let flushResult3 = await worker.flush()
        XCTAssertEqual(flushResult3.data.clipboardEntries.map(\.item.id), ["one"])
    }

    func testClearFreesQuotaWhileColdAndPreservesScreenshotCommands() async throws {
        let disk = Disk(.init(clipboardEntries: [entry("old")], screenshots: []), readable: false)
        let worker = coordinator(disk, pendingCount: 1)
        let shot = ScreenshotHistoryItem(id: "shot", name: "shot", path: "/fixture/shot", modifiedAt: Date())
        try worker.trySubmit(.recordClipboard(entry("before"), capacity: 100, pins: []))
        worker.submit(.mergeScreenshots(.init(items: [shot])))
        let flushResult4 = await worker.flush()
        XCTAssertFalse(flushResult4.isLoaded)
        worker.submit(.clearClipboard)
        XCTAssertEqual(worker.pendingClipboardBudget.count, 0)
        try worker.trySubmit(.recordClipboard(entry("after"), capacity: 100, pins: []))
        disk.allowRead()
        let result = await worker.flush()
        XCTAssertEqual(result.data.clipboardEntries.map(\.item.id), ["after"])
        XCTAssertEqual(result.data.screenshots.map(\.id), ["shot"])
    }

    func testDeleteAndRetentionStillWorkAtPendingQuota() async throws {
        let disk = Disk(readable: false)
        let worker = coordinator(disk, pendingCount: 1)
        let first = entry("first", date: 10)
        try worker.trySubmit(.recordClipboard(first, capacity: 100, pins: []))
        let flushResult5 = await worker.flush()
        XCTAssertFalse(flushResult5.isLoaded)
        worker.submit(.clipboardPolicy(retentionHours: 1, pins: [], now: Date(timeIntervalSince1970: 10_000)))
        worker.submit(.deleteClipboard(ids: [first.item.id], keys: [first.item.deduplicationKey]))
        disk.allowRead()
        let result = await worker.flush()
        XCTAssertTrue(result.isSaved)
        XCTAssertTrue(result.data.clipboardEntries.isEmpty)
    }

    func testBlockedStartupReservesBytesBeforeAnyPayloadCanReachWorker() async throws {
        let started = expectation(description: "Cold read blocked")
        let release = DispatchSemaphore(value: 0)
        let disk = Disk()
        let worker = HistoryPersistenceCoordinator(read: {
            started.fulfill()
            _ = release.wait(timeout: .now() + 3)
            return disk.read()
        }, write: { disk.write($0) }, availability: { _ in .present }, saveDelay: 30,
            maximumPendingClipboardCount: 2)
        worker.observe { _ in }
        await fulfillment(of: [started], timeout: 1)
        do {
            try worker.trySubmit(.recordClipboard(entry("one"), capacity: 100, pins: []))
            try worker.trySubmit(.recordClipboard(entry("two"), capacity: 100, pins: []))
            XCTAssertEqual(worker.pendingClipboardBudget.count, 2)
            XCTAssertThrowsError(try worker.trySubmit(.recordClipboard(entry("extra"), capacity: 100, pins: [])))
        } catch {
            release.signal()
            _ = await worker.flush()
            throw error
        }
        release.signal()
        let result = await worker.flush()
        XCTAssertEqual(result.data.clipboardEntries.map(\.item.id), ["two", "one"])
        XCTAssertTrue(result.isSaved)
    }

    func testScreenshotMergeCannotOverflowClipboardOrRemovePinnedPayload() async throws {
        let pin = entry("pin")
        let oldShot = ScreenshotHistoryItem(id: "old", name: "old.png", path: "/tmp/old.png",
                                           modifiedAt: Date(timeIntervalSince1970: 1))
        let newShot = ScreenshotHistoryItem(id: "new", name: "new.png", path: "/tmp/new.png",
                                           modifiedAt: Date(timeIntervalSince1970: 2))
        let disk = Disk()
        let limit = try size([pin], shots: [newShot])
        let worker = coordinator(disk, limit: limit)
        try worker.trySubmit(.recordClipboard(pin, capacity: 100, pins: [pin.item.deduplicationKey]))
        worker.submit(.mergeScreenshots(.init(items: [newShot, oldShot])))
        let result = await worker.flush()
        XCTAssertTrue(result.isSaved)
        XCTAssertEqual(result.data.clipboardEntries, [pin])
        XCTAssertEqual(result.data.screenshots, [newShot])
        XCTAssertLessThanOrEqual(try size(result.data.clipboardEntries, shots: result.data.screenshots), limit)
    }

    func testBudgetWarningsAreTranslatedInAllSupportedLanguages() {
        defer { L10n.setLanguageOverride(nil) }
        let history = HistoryAdmissionFailure.historyLimit.localizedDescription
        let pending = HistoryAdmissionFailure.pendingLimit.localizedDescription
        let preserved = L10n.tr("İçerik pano geçmişine eklenemedi. Panodaki içerik ve önceki kayıtlar korunuyor.")
        for code in ["en", "de", "fr", "es", "it", "nl", "pl", "pt-BR", "ru", "uk", "ja", "ko", "zh-Hans", "zh-Hant", "ar"] {
            L10n.setLanguageOverride(code)
            XCTAssertNotEqual(HistoryAdmissionFailure.historyLimit.localizedDescription, history, code)
            XCTAssertNotEqual(HistoryAdmissionFailure.pendingLimit.localizedDescription, pending, code)
            XCTAssertNotEqual(L10n.tr("İçerik pano geçmişine eklenemedi. Panodaki içerik ve önceki kayıtlar korunuyor."), preserved, code)
        }
    }

    @MainActor
    func testRejectedTextPreservesPasteboardPreviousSnapshotAndPin() async throws {
        let disk = Disk(.init(clipboardEntries: [entry("pin", image: false)], screenshots: []))
        let worker = coordinator(disk, limit: 1_000)
        let (store, board, defaults, suite) = try clipboard(worker)
        defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
        let flushResult6 = await store.flush()
        XCTAssertTrue(flushResult6)
        let id = try XCTUnwrap(store.snapshot().items.first?.id)
        store.togglePin(id: id)
        let before = store.snapshot()
        let issues = Issues()
        store.onCaptureIssue = { _ in issues.count += 1 }
        let text = String(repeating: "large\n", count: 1_000)
        board.clearContents(); board.setString(text, forType: .string)
        XCTAssertFalse(store.poll())
        XCTAssertEqual(store.snapshot(), before)
        XCTAssertTrue(store.isPinned(id: id))
        XCTAssertEqual(board.string(forType: .string), text)
        XCTAssertEqual(issues.count, 1)
        let flushResult7 = await store.flush()
        XCTAssertTrue(flushResult7)
        XCTAssertEqual(disk.snapshot.clipboardEntries.map(\.item.id), ["pin"])
    }

    @MainActor
    func testColdStoreQuotaRejectsBeforeUIAndClearAllowsNewCopy() async throws {
        let disk = Disk(readable: false), worker = coordinator(disk, pendingCount: 1)
        let (store, board, defaults, suite) = try clipboard(worker)
        defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
        let issues = Issues()
        store.onCaptureIssue = { _ in issues.count += 1 }
        board.clearContents(); board.setString("first", forType: .string)
        XCTAssertTrue(store.poll())
        let flushResult8 = await store.flush()
        XCTAssertFalse(flushResult8)
        board.clearContents(); board.setString("second", forType: .string)
        XCTAssertFalse(store.poll())
        XCTAssertEqual(store.snapshot().items.map(\.title), ["first"])
        XCTAssertEqual(board.string(forType: .string), "second")
        XCTAssertEqual(issues.count, 1)
        store.clear()
        board.clearContents(); board.setString("after clear", forType: .string)
        XCTAssertTrue(store.poll())
        disk.allowRead()
        let flushResult9 = await store.flush()
        XCTAssertTrue(flushResult9)
        XCTAssertEqual(store.snapshot().items.map(\.title), ["after clear"])
    }

    @MainActor
    func testColdPinnedBaselineRejectionIsReportedOnceAndPreservesClipboard() async throws {
        let pin = entry("pin", bytes: 350, image: false)
        let disk = Disk(.init(clipboardEntries: [pin], screenshots: []), readable: false)
        let worker = coordinator(disk, limit: 1_000)
        let (store, board, defaults, suite) = try clipboard(worker, pins: [pin.item.deduplicationKey])
        defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
        let issues = Issues()
        store.onCaptureIssue = { _ in issues.count += 1 }
        let text = String(repeating: "n", count: 150)
        board.clearContents(); board.setString(text, forType: .string)
        XCTAssertTrue(store.poll())
        let flushResult10 = await store.flush()
        XCTAssertFalse(flushResult10)
        disk.allowRead()
        let flushResult11 = await store.flush()
        XCTAssertTrue(flushResult11)
        XCTAssertEqual(store.snapshot().items.map(\.id), ["pin"])
        XCTAssertTrue(store.isPinned(id: "pin"))
        XCTAssertEqual(board.string(forType: .string), text)
        XCTAssertEqual(issues.count, 1)
        let flushResult12 = await store.flush()
        XCTAssertTrue(flushResult12)
        XCTAssertEqual(issues.count, 1)
    }

    @MainActor
    func testNewSmallCopyDoesNotRescanSixteenMiBOldTextOnUIActor() async throws {
        let old = entry("large", bytes: 16 * 1_024 * 1_024, image: false)
        let disk = Disk(.init(clipboardEntries: [old], screenshots: []))
        let worker = coordinator(disk)
        let (store, board, defaults, suite) = try clipboard(worker)
        defer { board.releaseGlobally(); defaults.removePersistentDomain(forName: suite) }
        let loaded = await store.flush()
        XCTAssertTrue(loaded)
        board.clearContents(); board.setString("small", forType: .string)
        let started = Date()
        XCTAssertTrue(store.poll())
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        XCTAssertEqual(store.snapshot().items.map(\.title), ["small", "large"])
        let saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertEqual(disk.snapshot.clipboardEntries.map(\.item.title), ["small", "large"])
    }

    private func coordinator(_ disk: Disk, limit: Int = HistoryPersistenceStore.maximumFileBytes,
                             pendingBytes: Int = HistoryPersistenceStore.maximumFileBytes,
                             pendingCount: Int = 100) -> HistoryPersistenceCoordinator {
        disk.enforceLimit(limit)
        return .init(read: { disk.read() }, write: { disk.write($0) }, availability: { _ in .present },
              retryDelay: 30, saveDelay: 30, maximumEncodedBytes: limit,
              maximumPendingClipboardBytes: pendingBytes, maximumPendingClipboardCount: pendingCount)
    }

    @MainActor
    private func clipboard(_ worker: HistoryPersistenceCoordinator, pins: [String] = []) throws
        -> (ClipboardHistoryStore, NSPasteboard, UserDefaults, String) {
        let suite = "history-budget-" + UUID().uuidString
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defaults.set(pins, forKey: "clipboardPinnedKeys.v1")
        let board = NSPasteboard(name: .init(suite))
        return (ClipboardHistoryStore(pasteboard: board, persistenceCoordinator: worker,
                                      pinDefaults: defaults, frontmostAppID: { nil }), board, defaults, suite)
    }

    @MainActor private final class Issues { var count = 0 }
    private final class Disk: @unchecked Sendable {
        private let lock = NSLock()
        private var readable: Bool
        private var data: PersistedHistoryData
        private var maximumBytes = HistoryPersistenceStore.maximumFileBytes
        init(_ data: PersistedHistoryData = .empty, readable: Bool = true) {
            self.data = data; self.readable = readable
        }
        func allowRead() { lock.withLock { readable = true } }
        func enforceLimit(_ bytes: Int) { lock.withLock { maximumBytes = bytes } }
        func read() -> HistoryPersistenceStore.LoadResult { lock.withLock { .init(data: data, isAvailable: readable) } }
        func write(_ value: PersistedHistoryData) -> Bool {
            lock.withLock {
                guard (try? HistoryEncodingBudget.encodedSize(of: value, maximumBytes: maximumBytes)) != nil else { return false }
                data = value
                return true
            }
        }
        var snapshot: PersistedHistoryData { lock.withLock { data } }
    }
}

private extension PersistedClipboardEntry {
    var searchableEntry: PersistedClipboardEntry { .init(item: searchableItem, payload: payload) }
}
