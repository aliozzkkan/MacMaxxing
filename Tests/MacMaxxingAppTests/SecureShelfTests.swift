import AppKit
import CryptoKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class SecureShelfTests: LocalizedTestCase {
    @MainActor
    func testLockClearsPrivateClipboardAfterPlainPasteRestoration() throws {
        try withPrivateClipboard { store, board in
            let id = try XCTUnwrap(store.saveNote(text: "private note"))
            store.copyNote(id: id)
            var actions: [@MainActor () -> Void] = []
            XCTAssertTrue(PlainTextPasteService.perform(pasteboard: board, activate: { true }, isTargetCurrent: { true },
                schedule: { _, action in actions.append(action) }, postPaste: { true }))
            XCTAssertNotNil(board.data(forType: SecureShelfStore.privatePasteboardType))
            actions.forEach { $0() }
            XCTAssertEqual(board.string(forType: .string), "private note")
            store.lock()
            XCTAssertNil(board.string(forType: .string))
        }
    }

    @MainActor
    func testLockDuringPlainPastePreventsDelayedPasteAndPrivateRestoration() throws {
        try withPrivateClipboard { store, board in
            let id = try XCTUnwrap(store.saveNote(text: "private note"))
            store.copyNote(id: id)
            var actions: [@MainActor () -> Void] = []
            PlainTextPasteService.perform(pasteboard: board, activate: { true }, isTargetCurrent: { true },
                schedule: { _, action in actions.append(action) }, postPaste: { XCTFail("Locked content must not be pasted"); return true })
            store.lock()
            actions.forEach { $0() }
            XCTAssertNil(board.string(forType: .string))
            XCTAssertNil(board.data(forType: SecureShelfStore.privatePasteboardType))
        }
    }

    @MainActor
    func testLockAfterPlainPastePreservesNewUserClipboard() throws {
        try withPrivateClipboard { store, board in
            let id = try XCTUnwrap(store.saveNote(text: "private note"))
            store.copyNote(id: id)
            var actions: [@MainActor () -> Void] = []
            PlainTextPasteService.perform(pasteboard: board, activate: { true }, isTargetCurrent: { true },
                schedule: { _, action in actions.append(action) }, postPaste: { true })
            actions.forEach { $0() }
            board.clearContents()
            board.setString("new user copy", forType: .string)
            store.lock()
            XCTAssertEqual(board.string(forType: .string), "new user copy")
        }
    }

    @MainActor
    private func withPrivateClipboard(_ work: (SecureShelfStore, NSPasteboard) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let board = NSPasteboard(name: .init("vault-paste-\(UUID())"))
        let store = SecureShelfStore(directory: folder, observeSystem: false, pasteboard: board)
        defer { store.lock(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        try store.openForTesting(key: SymmetricKey(size: .bits256))
        try work(store, board)
    }

    func testEncryptedStageIsInvisibleUntilAtomicCommitAndCanBeDiscarded() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = SecureShelfStorage(directory: folder)
        let key = SymmetricKey(size: .bits256)
        try disk.prepare(key: key)
        let content = Data("private staged content".utf8)
        let entry = SecureShelfEntry(id: UUID(), name: "private name", kind: .file, byteCount: content.count, createdAt: Date())
        let staged = try disk.stage(.init(entry: entry, content: content), key: key)
        XCTAssertTrue(try disk.entries(key: key).isEmpty)
        XCTAssertNil(try Data(contentsOf: staged.file).range(of: content))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: staged.file.path)[.posixPermissions] as? Int, 0o600)
        try disk.commit(staged)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.file.path))
        XCTAssertEqual(try disk.read(id: entry.id, key: key).content, content)
        let replacement = try disk.stage(.init(entry: entry, content: content), key: key)
        disk.discard(replacement)
        XCTAssertEqual(try disk.read(id: entry.id, key: key).content, content)
    }

    func testCancelledExportPreservesDestinationAndRemovesPendingPlaintext() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let destination = folder.appendingPathComponent("export.txt")
        try Data("existing destination".utf8).write(to: destination)
        let stage = SecureShelfExportStage(destination: destination,
            recovery: SecureShelfExportRecovery(directory: folder.appendingPathComponent("receipts")))
        try stage.write(Data("private content".utf8))
        stage.cancel()
        XCTAssertThrowsError(try stage.commit())
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), "existing destination")
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)), ["export.txt", "receipts"])
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("receipts").path).isEmpty)
        XCTAssertThrowsError(try stage.write(Data("late content".utf8)))
    }

    @MainActor
    func testLockDuringImportDoesNotCommitOrLeaveStagedFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("large.bin")
        try Data(repeating: 42, count: 16 * 1_024 * 1_024).write(to: source)
        let directory = root.appendingPathComponent("vault")
        let store = SecureShelfStore(directory: directory, observeSystem: false)
        try store.openForTesting(key: SymmetricKey(size: .bits256))
        let task = Task { await store.addFiles([source]) }
        for _ in 0..<500 {
            if store.isBusy { break }
            await Task.yield()
        }
        XCTAssertTrue(store.isBusy)
        store.lock()
        await task.value
        XCTAssertFalse(store.isUnlocked)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["vault.check"])
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? Int, 16 * 1_024 * 1_024)
    }

    @MainActor
    func testAsynchronousVaultExportAndPreviewPreserveContents() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SecureShelfStore(directory: folder.appendingPathComponent("vault"), observeSystem: false)
        try store.openForTesting(key: SymmetricKey(size: .bits256))
        let id = try XCTUnwrap(store.saveNote(text: "export contents"))
        let loaded = try await store.loadContent(for: id)
        XCTAssertEqual(loaded, Data("export contents".utf8))
        let destination = folder.appendingPathComponent("export.txt")
        await store.exportContent(id: id, to: destination, ticket: store.sessionID)
        XCTAssertEqual(try Data(contentsOf: destination), loaded)
        let stale = store.sessionID
        store.lock()
        await store.exportContent(id: id, to: destination, ticket: stale)
        XCTAssertEqual(try Data(contentsOf: destination), loaded)
    }

    func testEncryptedRecordsHideNamesAndContentAndRejectTampering() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = SecureShelfStorage(directory: folder)
        let key = SymmetricKey(size: .bits256)
        try disk.prepare(key: key)
        let content = Data("a private note that must not be readable on disk".utf8)
        let entry = SecureShelfEntry(id: UUID(), name: "private-filename.txt", kind: .note, byteCount: content.count, createdAt: Date())
        try disk.save(.init(entry: entry, content: content), key: key)
        XCTAssertEqual(try disk.read(id: entry.id, key: key).content, content)
        let sealed = try Data(contentsOf: disk.url(entry.id))
        XCTAssertNil(sealed.range(of: content))
        XCTAssertNil(sealed.range(of: Data(entry.name.utf8)))
        XCTAssertThrowsError(try disk.read(id: entry.id, key: SymmetricKey(size: .bits256)))
        var damaged = sealed
        damaged[damaged.count / 2] ^= 1
        try damaged.write(to: disk.url(entry.id))
        XCTAssertThrowsError(try disk.entries(key: key))
        XCTAssertEqual(try Data(contentsOf: disk.url(entry.id)), damaged)
        XCTAssertThrowsError(try disk.prepare(key: SymmetricKey(size: .bits256)))
    }

    func testRecordIdentityCannotBeSwappedAndMissingMarkerDoesNotResetVault() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = SecureShelfStorage(directory: folder)
        let key = SymmetricKey(size: .bits256)
        try disk.prepare(key: key)
        let entry = SecureShelfEntry(id: UUID(), name: "name", kind: .note, byteCount: 1, createdAt: Date())
        try disk.save(.init(entry: entry, content: Data([5])), key: key)
        let other = UUID()
        try FileManager.default.copyItem(at: disk.url(entry.id), to: disk.url(other))
        XCTAssertThrowsError(try disk.read(id: other, key: key))
        try FileManager.default.removeItem(at: disk.marker)
        XCTAssertThrowsError(try disk.prepare(key: key))
        XCTAssertTrue(FileManager.default.fileExists(atPath: disk.url(entry.id).path))
    }

    @MainActor
    func testNotesPersistAcrossLockAndRelaunchAndAutoLockHidesEverything() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let key = SymmetricKey(size: .bits256)
        let store = SecureShelfStore(directory: folder, observeSystem: false)
        try store.openForTesting(key: key)
        let id = try XCTUnwrap(store.saveNote(text: "Başlık\nGizli not"))
        XCTAssertEqual(store.saveNote(id: id, text: "Güncellenmiş not"), id)
        XCTAssertEqual(store.entries.count, 1)
        let session = store.sessionID
        store.lock()
        XCTAssertNotEqual(session, store.sessionID)
        XCTAssertFalse(store.isUnlocked)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertThrowsError(try store.content(for: id))
        XCTAssertNil(store.saveNote(text: "locked write"))
        let reopened = SecureShelfStore(directory: folder, observeSystem: false)
        try reopened.openForTesting(key: key)
        XCTAssertEqual(try reopened.content(for: id), Data("Güncellenmiş not".utf8))
        reopened.checkAutoLock(now: Date().addingTimeInterval(121))
        XCTAssertFalse(reopened.isUnlocked)
        XCTAssertTrue(reopened.entries.isEmpty)
    }

    @MainActor
    func testImportKeepsSourceAndDeletionOnlyRemovesEncryptedCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent("source.txt")
        let content = Data("source content".utf8)
        try content.write(to: source)
        let store = SecureShelfStore(directory: root.appendingPathComponent("vault"), observeSystem: false)
        try store.openForTesting(key: SymmetricKey(size: .bits256))
        await store.addFiles([source])
        let id = try XCTUnwrap(store.entries.first?.id)
        XCTAssertEqual(try store.content(for: id), content)
        XCTAssertEqual(try Data(contentsOf: source), content)
        store.remove(id: id)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: source), content)
        await store.addFiles([root])
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNotNil(store.message)
    }

    @MainActor
    func testLockedDropCannotFallThroughAndOversizedNoteDoesNotReplaceSavedNote() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SecureShelfStore(directory: folder, observeSystem: false)
        XCTAssertTrue(store.acceptDrop([NSItemProvider(object: "secret" as NSString)]))
        XCTAssertTrue(store.entries.isEmpty)
        try store.openForTesting(key: SymmetricKey(size: .bits256))
        let id = try XCTUnwrap(store.saveNote(text: "original"))
        XCTAssertNil(store.saveNote(id: id, text: String(repeating: "x", count: 1_024 * 1_024 + 1)))
        XCTAssertEqual(try store.content(for: id), Data("original".utf8))
    }

    private func save(_ image: NSBitmapImageRep, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["MACMAXXING_SECURE_SHELF_PREVIEW_DIR"] else { return }
        let root = URL(fileURLWithPath: directory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent(name + ".png"))
    }
}
