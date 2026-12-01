import AppKit
import CryptoKit
import Darwin
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class SecureShelfRecoveryTests: LocalizedTestCase {
    private func fixture() throws -> (URL, SecureShelfStorage, SymmetricKey, SecureShelfEntry, Data) {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("VaultRecovery-" + UUID().uuidString)
        let disk = SecureShelfStorage(directory: root)
        let key = SymmetricKey(size: .bits256)
        try disk.prepare(key: key)
        let data = Data("a readable private note".utf8)
        let entry = SecureShelfEntry(id: UUID(), name: "Readable note", kind: .note, byteCount: data.count, createdAt: Date())
        try disk.save(.init(entry: entry, content: data), key: key)
        return (root, disk, key, entry, data)
    }

    func testAuthenticatedListingKeepsReadableSiblingsAndEveryUnreadableOriginal() throws {
        let (root, disk, key, good, data) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let goodBytes = try Data(contentsOf: disk.url(good.id))
        let damaged = disk.url(UUID())
        let malformedName = root.appendingPathComponent("not-an-id.sealed")
        let swapped = disk.url(UUID())
        try Data("damaged encrypted record".utf8).write(to: damaged)
        try Data("unrecognized original".utf8).write(to: malformedName)
        try FileManager.default.copyItem(at: disk.url(good.id), to: swapped)
        let originals = try [damaged, malformedName, swapped].map { ($0, try Data(contentsOf: $0)) }
        let result = try disk.listing(key: key)
        XCTAssertEqual(result.entries, [good])
        // Foundation may return /private/var while temporaryDirectory uses /var.
        // The candidate's unique filename and parent identify the same fixture.
        XCTAssertEqual(Set(result.issues.map { $0.file.lastPathComponent }),
                       Set(originals.map { $0.0.lastPathComponent }))
        XCTAssertTrue(result.issues.allSatisfy { $0.file.deletingLastPathComponent().lastPathComponent == root.lastPathComponent })
        XCTAssertTrue(result.issues.allSatisfy { $0.kind == .damaged })
        XCTAssertEqual(try disk.read(id: good.id, key: key).content, data)
        XCTAssertEqual(try Data(contentsOf: disk.url(good.id)), goodBytes)
        for (url, original) in originals { XCTAssertEqual(try Data(contentsOf: url), original) }
        XCTAssertThrowsError(try disk.entries(key: key), "The strict storage API must still reject a tampered list")
    }

    func testWrongKeyMissingOrDamagedMarkerNeverBecomesAnUnlockedEmptyListing() throws {
        let (root, disk, key, good, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = try Data(contentsOf: disk.marker)
        let original = try Data(contentsOf: disk.url(good.id))
        XCTAssertFalse(try disk.mayCreateKey())
        XCTAssertThrowsError(try disk.listing(key: SymmetricKey(size: .bits256)))
        try FileManager.default.removeItem(at: disk.marker)
        XCTAssertFalse(try disk.mayCreateKey())
        XCTAssertThrowsError(try disk.listing(key: key))
        XCTAssertThrowsError(try disk.prepare(key: key))
        XCTAssertFalse(FileManager.default.fileExists(atPath: disk.marker.path))
        try Data("damaged marker".utf8).write(to: disk.marker)
        XCTAssertFalse(try disk.mayCreateKey())
        XCTAssertThrowsError(try disk.listing(key: key))
        XCTAssertThrowsError(try disk.prepare(key: key))
        XCTAssertEqual(try Data(contentsOf: disk.marker), Data("damaged marker".utf8))
        XCTAssertEqual(try Data(contentsOf: disk.url(good.id)), original)
        try marker.write(to: disk.marker)
        XCTAssertEqual(try disk.listing(key: key).entries, [good])
    }

    func testOnlyActuallyEmptyNewVaultMayCreateAKey() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VaultKeyCreation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = SecureShelfStorage(directory: root)
        XCTAssertTrue(try disk.mayCreateKey())
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        XCTAssertTrue(try disk.mayCreateKey())
        try Data("unknown existing record".utf8).write(to: root.appendingPathComponent("unknown.sealed"))
        XCTAssertFalse(try disk.mayCreateKey())
        XCTAssertThrowsError(try disk.prepare(key: SymmetricKey(size: .bits256)))
    }

    func testDeniedDirectoryIsNeverReportedAsEmptyOrEligibleForANewKey() throws {
        let (root, disk, key, _, _) = try fixture()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        XCTAssertThrowsError(try disk.recordURLs())
        XCTAssertThrowsError(try disk.mayCreateKey())
        XCTAssertThrowsError(try disk.listing(key: key))
    }

    func testDeniedAndOversizedRecordsStayOnDiskAndDoNotBlockReadableSiblings() throws {
        let (root, disk, key, good, _) = try fixture()
        let denied = disk.url(UUID())
        let oversized = disk.url(UUID())
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: denied.path)
            try? FileManager.default.removeItem(at: root)
        }
        try Data("denied original bytes".utf8).write(to: denied)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: denied.path)
        let descriptor = oversized.path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, 0o600) }
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        guard descriptor >= 0 else { return }
        XCTAssertEqual(ftruncate(descriptor, off_t(SecureShelfStorage.maximumSealedBytes + 1)), 0)
        Darwin.close(descriptor)
        let result = try disk.listing(key: key)
        XCTAssertEqual(result.entries, [good])
        XCTAssertEqual(result.issues.first { $0.file.lastPathComponent == denied.lastPathComponent }?.kind, .unavailable)
        XCTAssertEqual(result.issues.first { $0.file.lastPathComponent == oversized.lastPathComponent }?.kind, .tooLarge)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: oversized.path)[.size] as? Int,
                       SecureShelfStorage.maximumSealedBytes + 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: denied.path)
        XCTAssertEqual(try Data(contentsOf: denied), Data("denied original bytes".utf8))
    }

    @MainActor
    func testStoreOpensReadableContentsPersistsRecoveryNoticeAndRetriesRestoredRecord() async throws {
        let (root, disk, key, good, data) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let other = SecureShelfEntry(id: UUID(), name: "Restorable note", kind: .note, byteCount: 4, createdAt: .distantPast)
        try disk.save(.init(entry: other, content: Data("safe".utf8)), key: key)
        let original = try Data(contentsOf: disk.url(other.id))
        let damaged = Data("damaged original".utf8)
        try damaged.write(to: disk.url(other.id))
        let store = SecureShelfStore(directory: root, observeSystem: false)
        defer { store.lock() }
        try store.openForTesting(key: key)
        XCTAssertTrue(store.isUnlocked)
        XCTAssertEqual(store.entries, [good])
        XCTAssertEqual(try store.content(for: good.id), data)
        XCTAssertEqual(store.unreadableRecords.map(\.id), [other.id])
        XCTAssertNotNil(store.displayMessage)
        XCTAssertNotNil(store.saveNote(text: "another ordinary note"))
        XCTAssertNotNil(store.displayMessage, "A successful new edit must not hide existing unreadable records")
        XCTAssertNil(store.saveNote(id: other.id, text: "must not overwrite damaged encrypted content"))
        XCTAssertEqual(try Data(contentsOf: disk.url(other.id)), damaged)
        try original.write(to: disk.url(other.id))
        await store.retryUnreadableRecords()
        XCTAssertEqual(store.entries.count, 3)
        XCTAssertTrue(store.unreadableRecords.isEmpty)
        XCTAssertNil(store.displayMessage)
        XCTAssertEqual(try store.content(for: other.id), Data("safe".utf8))
        XCTAssertEqual(try Data(contentsOf: disk.url(other.id)), original)
    }

    @MainActor
    func testAllUnreadableRecordsAreAnExplicitRecoveryStateAndLockHidesIt() throws {
        let (root, disk, key, good, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let damaged = Data("damaged only record".utf8)
        try damaged.write(to: disk.url(good.id))
        let store = SecureShelfStore(directory: root, observeSystem: false)
        try store.openForTesting(key: key)
        XCTAssertTrue(store.isUnlocked)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.unreadableRecords.count, 1)
        XCTAssertNotNil(store.displayMessage)
        XCTAssertEqual(try Data(contentsOf: disk.url(good.id)), damaged)
        store.lock()
        XCTAssertTrue(store.unreadableRecords.isEmpty)
        XCTAssertNil(store.displayMessage)
    }

    @MainActor
    func testRetryReadFailurePreservesExistingEntriesAndCanRecoverLater() async throws {
        let (root, disk, key, good, data) = try fixture()
        let store = SecureShelfStore(directory: root, observeSystem: false)
        defer {
            store.lock()
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        try store.openForTesting(key: key)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        await store.retryUnreadableRecords()
        XCTAssertTrue(store.isUnlocked)
        XCTAssertEqual(store.entries, [good])
        XCTAssertNotNil(store.message)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        await store.retryUnreadableRecords()
        XCTAssertEqual(store.entries, [good])
        XCTAssertNil(store.message)
        XCTAssertEqual(try disk.read(id: good.id, key: key).content, data)
    }

    private actor Gate {
        private var reply: CheckedContinuation<SecureShelfStorage.Listing, Error>?
        var waiting: Bool { reply != nil }
        func read() async throws -> SecureShelfStorage.Listing {
            try await withCheckedThrowingContinuation { reply = $0 }
        }
        func finish(_ result: SecureShelfStorage.Listing) { reply?.resume(returning: result); reply = nil }
    }

    @MainActor
    private func awaitRead(_ gate: Gate) async throws {
        for _ in 0..<5_000 {
            if await gate.waiting { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("The asynchronous retry did not reach its reader")
        throw CancellationError()
    }

    @MainActor
    func testLateRetryCannotExposeContentsOrRecoveryNamesAfterLock() async throws {
        let (root, disk, key, _, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = Gate()
        let store = SecureShelfStore(directory: root, observeSystem: false, readListing: { _ in try await gate.read() })
        try store.openForTesting(key: key)
        let snapshot = try disk.listing(key: key)
        let task = Task { await store.retryUnreadableRecords() }
        try await awaitRead(gate)
        XCTAssertTrue(store.isBusy)
        store.lock()
        await gate.finish(snapshot)
        await task.value
        XCTAssertFalse(store.isUnlocked)
        XCTAssertFalse(store.isBusy)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertTrue(store.unreadableRecords.isEmpty)
        XCTAssertNil(store.displayMessage)
    }

    @MainActor
    func testAwaitedRetryDoesNotReplaceNewNoteOrOverwriteEditsWithAnOlderSnapshot() async throws {
        let (root, disk, key, good, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let gate = Gate()
        let store = SecureShelfStore(directory: root, observeSystem: false, readListing: { _ in try await gate.read() })
        defer { store.lock() }
        try store.openForTesting(key: key)
        let snapshot = try disk.listing(key: key)
        let task = Task { await store.retryUnreadableRecords() }
        try await awaitRead(gate)
        XCTAssertEqual(store.saveNote(id: good.id, text: "updated title and contents"), good.id)
        let added = try XCTUnwrap(store.saveNote(text: "new note during retry"))
        await gate.finish(snapshot)
        await task.value
        XCTAssertEqual(store.entries.first { $0.id == good.id }?.name, "updated title and contents")
        XCTAssertTrue(store.entries.contains { $0.id == added })
        XCTAssertEqual(try store.content(for: good.id), Data("updated title and contents".utf8))
        XCTAssertEqual(try store.content(for: added), Data("new note during retry".utf8))
        XCTAssertFalse(store.isBusy)
    }

    @MainActor
    func testCancelledRetryKeepsCurrentContentsAndRecoveryNoticeWithoutAddingAnError() async throws {
        let (root, disk, key, good, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("unreadable sibling".utf8).write(to: disk.url(UUID()))
        let gate = Gate()
        let store = SecureShelfStore(directory: root, observeSystem: false, readListing: { _ in try await gate.read() })
        defer { store.lock() }
        try store.openForTesting(key: key)
        let snapshot = try disk.listing(key: key)
        let originalIssues = store.unreadableRecords
        let task = Task { await store.retryUnreadableRecords() }
        try await awaitRead(gate)
        task.cancel()
        await gate.finish(snapshot)
        await task.value
        XCTAssertEqual(store.entries, [good])
        XCTAssertEqual(store.unreadableRecords, originalIssues)
        XCTAssertNil(store.message)
        XCTAssertNotNil(store.displayMessage)
        XCTAssertFalse(store.isBusy)
    }

    func testInvalidOrOversizedNoteCannotReplaceExistingEncryptedRecord() throws {
        let (root, disk, key, good, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let original = try Data(contentsOf: disk.url(good.id))
        XCTAssertThrowsError(try disk.save(.init(entry: good, content: Data()), key: key))
        var largeEntry = good
        let large = Data(repeating: 1, count: 1_024 * 1_024 + 1)
        largeEntry.byteCount = large.count
        XCTAssertThrowsError(try disk.save(.init(entry: largeEntry, content: large), key: key))
        XCTAssertEqual(try Data(contentsOf: disk.url(good.id)), original)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".pending-") })
    }

}
