import AppKit
import CryptoKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class SecureShelfNoteWriterTests: LocalizedTestCase {
    private final class Gate: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        let semaphore = DispatchSemaphore(value: 0)
        func enter() {
            XCTAssertFalse(Thread.isMainThread)
            lock.lock(); count += 1; let first = count == 1; lock.unlock()
            if first { _ = semaphore.wait(timeout: .now() + 5) }
        }
        var calls: Int { lock.lock(); defer { lock.unlock() }; return count }
    }
    private final class Fault: @unchecked Sendable {
        private let lock = NSLock()
        private var fails = true
        private var calls = 0
        func check() throws {
            lock.lock(); calls += 1; let shouldFail = fails; lock.unlock()
            if shouldFail { throw CocoaError(.fileWriteNoPermission) }
        }
        func recover() { lock.lock(); fails = false; lock.unlock() }
        var attempts: Int { lock.lock(); defer { lock.unlock() }; return calls }
    }
    private final class ReadGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, Never>?
        private let content: Data
        init(_ content: Data) { self.content = content }
        var waiting: Bool { lock.lock(); defer { lock.unlock() }; return continuation != nil }
        func read() async -> Data {
            await withCheckedContinuation { continuation in
                lock.lock(); self.continuation = continuation; lock.unlock()
            }
        }
        func release() {
            lock.lock(); let pending = continuation; continuation = nil; lock.unlock()
            pending?.resume(returning: content)
        }
    }
    private struct Fixture: Sendable {
        let folder: URL
        let disk: SecureShelfStorage
        let key: SymmetricKey
        let entry: SecureShelfEntry
        init() throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("VaultNote-" + UUID().uuidString)
            disk = SecureShelfStorage(directory: folder)
            key = SymmetricKey(size: .bits256)
            try disk.prepare(key: key)
            entry = .init(id: UUID(), name: "original", kind: .note, byteCount: 8, createdAt: Date())
            try disk.save(.init(entry: entry, content: Data("original".utf8)), key: key)
        }
        func record(_ text: String) -> SecureShelfStorage.Record {
            .init(entry: .init(id: entry.id, name: text, kind: .note, byteCount: text.utf8.count, createdAt: entry.createdAt), content: Data(text.utf8))
        }
        func cleanup() { try? FileManager.default.removeItem(at: folder) }
    }
    @MainActor private func waitFor(_ predicate: () -> Bool) async throws {
        for _ in 0..<2_000 { if predicate() { return }; try await Task.sleep(for: .milliseconds(1)) }
        XCTFail("A note fixture did not reach the expected worker state")
        throw CancellationError()
    }

    @MainActor
    func testRapidTypingCoalescesLatestDraftAndCopyReadsItWithoutWaitingForDisk() async throws {
        let fixture = try Fixture()
        let gate = Gate()
        let writer = SecureShelfNoteWriter(storage: fixture.disk, beforeSeal: { gate.enter() })
        let board = NSPasteboard(name: .init("vault-note-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board, noteWriter: writer)
        defer { gate.semaphore.signal(); store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "first"))
        try await waitFor { gate.calls == 1 }
        for index in 0..<100 { XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "latest-\(index)")) }
        XCTAssertEqual(writer.pendingUsage.notes, 2)
        XCTAssertTrue(store.hasPendingNotes)
        XCTAssertEqual(try store.content(for: fixture.entry.id), Data("latest-99".utf8))
        store.copyNote(id: fixture.entry.id)
        XCTAssertEqual(board.string(forType: .string), "latest-99")
        XCTAssertNotNil(board.data(forType: SecureShelfStore.privatePasteboardType))
        gate.semaphore.signal()
        let saved = await store.flushPendingNotes()
        XCTAssertTrue(saved)
        XCTAssertFalse(store.hasPendingNotes)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("latest-99".utf8))
        XCTAssertEqual(gate.calls, 2)
    }

    @MainActor
    func testDiskFailureKeepsOriginalAndLatestDraftThenRetryWritesAfterLockWithoutExposingUI() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let fault = Fault()
        let writer = SecureShelfNoteWriter(storage: fixture.disk, stage: { bytes, entry in
            try fault.check()
            return try fixture.disk.stageSealed(bytes, entry: entry)
        })
        let board = NSPasteboard(name: .init("vault-note-failure-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board, noteWriter: writer)
        defer { store.lock(); board.releaseGlobally() }
        try store.openForTesting(key: fixture.key)
        let original = try Data(contentsOf: fixture.disk.url(fixture.entry.id))
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "accepted latest private draft"))
        let failed = await store.flushPendingNotes()
        XCTAssertFalse(failed)
        XCTAssertEqual(try Data(contentsOf: fixture.disk.url(fixture.entry.id)), original)
        XCTAssertEqual(try store.content(for: fixture.entry.id), Data("accepted latest private draft".utf8))
        XCTAssertEqual(writer.plaintextPendingCount, 0, "Disk failures retain ciphertext, not a pending key/plaintext pair")
        XCTAssertTrue(store.hasPendingNotes)
        store.lock()
        XCTAssertNil(store.cachedNoteContent(for: fixture.entry.id))
        XCTAssertTrue(store.entries.isEmpty)
        fault.recover()
        let retried = await store.flushPendingNotes()
        XCTAssertTrue(retried)
        XCTAssertFalse(store.hasPendingNotes)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("accepted latest private draft".utf8))
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNil(store.message)
        try store.openForTesting(key: fixture.key)
        store.message = "new session state"
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(store.message, "new session state")
        XCTAssertEqual(try store.content(for: fixture.entry.id), Data("accepted latest private draft".utf8))
    }

    @MainActor
    func testDeleteDuringSlowEncryptionCannotResurrectTheNote() async throws {
        let fixture = try Fixture()
        let gate = Gate()
        let writer = SecureShelfNoteWriter(storage: fixture.disk, beforeSeal: { gate.enter() })
        let board = NSPasteboard(name: .init("vault-note-delete-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board, noteWriter: writer)
        defer { gate.semaphore.signal(); store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "must not resurrect"))
        try await waitFor { gate.calls == 1 }
        store.remove(id: fixture.entry.id)
        gate.semaphore.signal()
        let saved = await store.flushPendingNotes()
        XCTAssertTrue(saved)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.disk.url(fixture.entry.id).path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path), ["vault.check"])
    }

    @MainActor
    func testExplicitSynchronousSaveWinsOverOlderQueuedCompletion() async throws {
        let fixture = try Fixture()
        let gate = Gate()
        let writer = SecureShelfNoteWriter(storage: fixture.disk, beforeSeal: { gate.enter() })
        let board = NSPasteboard(name: .init("vault-note-override-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board, noteWriter: writer)
        defer { gate.semaphore.signal(); store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "older queued edit"))
        try await waitFor { gate.calls == 1 }
        XCTAssertEqual(store.saveNote(id: fixture.entry.id, text: "synchronous newest edit"), fixture.entry.id)
        gate.semaphore.signal()
        let saved = await store.flushPendingNotes()
        XCTAssertTrue(saved)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("synchronous newest edit".utf8))
        XCTAssertEqual(try store.content(for: fixture.entry.id), Data("synchronous newest edit".utf8))
    }

    @MainActor
    func testRejectedSizeAndQueueAdmissionLeaveTitleAndOwnedDraftUnchanged() async throws {
        let fixture = try Fixture()
        let gate = Gate()
        var limits = SecureShelfNoteWriter.Limits()
        limits.maximumNotes = 1
        let writer = SecureShelfNoteWriter(storage: fixture.disk, limits: limits, beforeSeal: { gate.enter() })
        let board = NSPasteboard(name: .init("vault-note-admission-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board, noteWriter: writer)
        defer { gate.semaphore.signal(); store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "accepted"))
        try await waitFor { gate.calls == 1 }
        let snapshot = store.entries
        XCTAssertFalse(store.saveNoteDeferred(id: fixture.entry.id, text: "queue rejected edit"))
        XCTAssertFalse(store.saveNoteDeferred(id: fixture.entry.id, text: String(repeating: "x", count: 1_024 * 1_024 + 1)))
        XCTAssertEqual(store.entries, snapshot)
        XCTAssertEqual(try store.content(for: fixture.entry.id), Data("accepted".utf8))
        gate.semaphore.signal()
        let saved = await store.flushPendingNotes()
        XCTAssertTrue(saved)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("accepted".utf8))
    }

    func testEncryptionFailureReturnsWithoutSpinningAndRetainsBoundedLatestDraft() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let fault = Fault()
        let writer = SecureShelfNoteWriter(storage: fixture.disk, seal: { record, key in
            try fault.check()
            return try fixture.disk.seal(record, key: key)
        })
        XCTAssertNotNil(writer.submit(fixture.record("latest"), key: fixture.key, completion: { _, _ in }))
        let failed = await writer.flush()
        XCTAssertFalse(failed)
        XCTAssertLessThanOrEqual(fault.attempts, 2, "One normal wake and one explicit retry must not spin")
        XCTAssertTrue(writer.hasPending)
        XCTAssertEqual(writer.pendingUsage.notes, 1)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("original".utf8))
        fault.recover()
        let retried = await writer.flush()
        XCTAssertTrue(retried)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("latest".utf8))
    }

    @MainActor
    func testLockFinishesAcceptedNoteAndExportFlushesLatestDraft() async throws {
        let fixture = try Fixture()
        let gate = Gate()
        let writer = SecureShelfNoteWriter(storage: fixture.disk, beforeSeal: { gate.enter() })
        let board = NSPasteboard(name: .init("vault-note-lock-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board, noteWriter: writer)
        defer { gate.semaphore.signal(); store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "accepted before lock"))
        try await waitFor { gate.calls == 1 }
        store.copyNote(id: fixture.entry.id)
        store.lock()
        XCTAssertNil(board.string(forType: .string))
        XCTAssertNil(store.cachedNoteContent(for: fixture.entry.id))
        gate.semaphore.signal()
        let saved = await store.flushPendingNotes()
        XCTAssertTrue(saved)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("accepted before lock".utf8))
        try store.openForTesting(key: fixture.key)
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "newest export"))
        let destination = fixture.folder.appendingPathComponent("export.txt")
        await store.exportContent(id: fixture.entry.id, to: destination, ticket: store.sessionID)
        XCTAssertEqual(try Data(contentsOf: destination), Data("newest export".utf8))
        XCTAssertFalse(store.hasPendingNotes)
    }

    @MainActor
    func testBoundedTitlePreservesEmptyLinesCRLFEmojiAndLongFirstLine() async throws {
        let fixture = try Fixture()
        let board = NSPasteboard(name: .init("vault-note-title-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board)
        defer { store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        let cases = ["", "\n\n", "\n\nFirst\nbody", "\r\n\r\nFirst\r\nbody", "👨‍👩‍👧‍👦é\nbody",
                     String(repeating: "👨‍👩‍👧‍👦", count: 130), String(repeating: "x", count: 128_000) + "\nbody"]
        for text in cases {
            let oldTitle = text.split(maxSplits: 1, whereSeparator: \.isNewline).first.map { String($0.prefix(120)) } ?? ""
            let expected = oldTitle.isEmpty ? L10n.tr("Yeni not") : oldTitle
            XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: text))
            XCTAssertEqual(store.entries.first?.name, expected)
            let saved = await store.flushPendingNotes()
            XCTAssertTrue(saved)
            XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).entry.name, expected)
            XCTAssertEqual(store.saveNote(id: fixture.entry.id, text: text), fixture.entry.id)
            XCTAssertEqual(store.entries.first?.name, expected)
        }
    }

    @MainActor
    func testDelayedOlderReadCannotReplaceAnEditThatHasAlreadyReachedDisk() async throws {
        let fixture = try Fixture()
        let gate = ReadGate(Data("original".utf8))
        let board = NSPasteboard(name: .init("vault-note-read-race-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board,
                                     readContent: { _, _ in await gate.read() })
        defer { gate.release(); store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        let read = Task { try await store.loadContent(for: fixture.entry.id) }
        try await waitFor { gate.waiting }
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "new content committed before old read"))
        let saved = await store.flushPendingNotes()
        XCTAssertTrue(saved)
        // Give its MainActor completion time to remove the acknowledged draft.
        try await Task.sleep(for: .milliseconds(20))
        gate.release()
        let loaded = try await read.value
        XCTAssertEqual(loaded, Data("new content committed before old read".utf8))
        XCTAssertEqual(store.cachedNoteContent(for: fixture.entry.id), loaded)
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, loaded)
    }

    @MainActor
    func testRetryIsSingleFlightAndPreservesAnEditAcceptedDuringItsNoteFlush() async throws {
        let fixture = try Fixture()
        let gate = Gate()
        let writer = SecureShelfNoteWriter(storage: fixture.disk, beforeSeal: { gate.enter() })
        let board = NSPasteboard(name: .init("vault-note-retry-race-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board,
                                     readListing: { _ in .init(entries: [fixture.entry], issues: []) }, noteWriter: writer)
        defer { gate.semaphore.signal(); store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "first pending"))
        try await waitFor { gate.calls == 1 }
        let retry = Task { await store.retryUnreadableRecords() }
        try await waitFor { store.isBusy }
        await store.retryUnreadableRecords()
        XCTAssertTrue(store.isBusy, "A second retry must not clear the active retry's busy state")
        XCTAssertTrue(store.saveNoteDeferred(id: fixture.entry.id, text: "accepted during flush"))
        gate.semaphore.signal()
        await retry.value
        XCTAssertFalse(store.isBusy)
        XCTAssertEqual(store.entries.first?.name, "accepted during flush")
        XCTAssertEqual(try store.content(for: fixture.entry.id), Data("accepted during flush".utf8))
        XCTAssertEqual(try fixture.disk.read(id: fixture.entry.id, key: fixture.key).content, Data("accepted during flush".utf8))
    }

    @MainActor
    func testInvalidUTF8NoteCannotBecomeAnEmptyEditorAndExportsOriginalBytes() async throws {
        let fixture = try Fixture()
        let invalid = Data([0xff, 0xfe])
        var entry = fixture.entry
        entry.byteCount = invalid.count
        try fixture.disk.save(.init(entry: entry, content: invalid), key: fixture.key)
        let sealed = try Data(contentsOf: fixture.disk.url(entry.id))
        let board = NSPasteboard(name: .init("vault-note-utf8-" + UUID().uuidString))
        let store = SecureShelfStore(directory: fixture.folder, observeSystem: false, pasteboard: board)
        defer { store.lock(); board.releaseGlobally(); fixture.cleanup() }
        try store.openForTesting(key: fixture.key)
        let content = try await store.loadContent(for: entry.id)
        let destination = fixture.folder.appendingPathComponent("invalid-note.bin")
        await store.exportContent(id: entry.id, to: destination, ticket: store.sessionID)
        XCTAssertEqual(try Data(contentsOf: destination), invalid)
        XCTAssertEqual(try Data(contentsOf: fixture.disk.url(entry.id)), sealed)
        XCTAssertFalse(store.hasPendingNotes)
    }
}
