import CryptoKit
import Foundation
@testable import MacMaxxingApp
import XCTest

final class SecureShelfExportRecoveryTests: XCTestCase {
    @MainActor
    func testCancelDuringSlowReceiptPreparationReturnsBeforeIOAndNeverCreatesPlaintext() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-preparation-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let recovery = SecureShelfExportRecovery(directory: root.appendingPathComponent("receipts"))
        let destination = root.appendingPathComponent("existing.txt")
        try Data("existing user data".utf8).write(to: destination)
        let started = expectation(description: "receipt preparation blocked")
        let gate = DispatchSemaphore(value: 0)
        let resumed = Flag()
        let stage = SecureShelfExportStage(destination: destination, recovery: recovery, prepareReceipt: { folder, id in
            started.fulfill()
            _ = gate.wait(timeout: .now() + 3)
            resumed.set()
            return try recovery.begin(in: folder, id: id)
        })
        let writing = Task.detached { try stage.write(Data("private data".utf8)) }
        await fulfillment(of: [started], timeout: 2)
        stage.cancel()
        XCTAssertFalse(resumed.value, "Main-actor cancellation must not wait for receipt IO")
        gate.signal()
        do { try await writing.value; XCTFail("Invalidated preparation must not create plaintext") }
        catch { XCTAssertTrue(error is SecureShelfError) }
        XCTAssertEqual(try Data(contentsOf: destination), Data("existing user data".utf8))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: recovery.directory.path).isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".MacMaxxing-export-") })
    }

    func testInterruptedExportIsRemovedAfterReceiptLockIsReleasedAndUnrelatedFilesArePreserved() throws {
        try withRoot { root in
            let recovery = SecureShelfExportRecovery(directory: root.appendingPathComponent("receipts"))
            let folder = root.appendingPathComponent("output")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let destination = folder.appendingPathComponent("private-original-name.txt")
            let foreign = folder.appendingPathComponent(".MacMaxxing-export-" + UUID().uuidString)
            try Data("existing destination".utf8).write(to: destination)
            try Data("not ours".utf8).write(to: foreign)
            var lease: SecureShelfExportRecovery.Lease? = try recovery.begin(in: folder, id: UUID())
            let pending = try XCTUnwrap(lease?.temporary)
            try Data("interrupted private data".utf8).write(to: pending)
            let receipts = try FileManager.default.contentsOfDirectory(at: recovery.directory, includingPropertiesForKeys: nil)
            let receipt = try Data(contentsOf: XCTUnwrap(receipts.first))
            XCTAssertNil(receipt.range(of: Data(destination.lastPathComponent.utf8)))
            XCTAssertNil(receipt.range(of: Data("interrupted private data".utf8)))
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: receipts[0].path)[.posixPermissions] as? Int, 0o600)
            // Kernel closes a receipt's descriptor when a crashed process exits.
            lease = nil
            let reopened = SecureShelfExportRecovery(directory: recovery.directory)
            let report = reopened.recover()
            XCTAssertEqual(report.removed, 1)
            XCTAssertEqual(report.unresolved, 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
            XCTAssertEqual(try Data(contentsOf: destination), Data("existing destination".utf8))
            XCTAssertEqual(try Data(contentsOf: foreign), Data("not ours".utf8))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: recovery.directory.path).isEmpty)
        }
    }

    func testRecoveryCannotDeleteAnActiveExportEvenFromAnotherRecoveryInstance() throws {
        try withRoot { root in
            let recovery = SecureShelfExportRecovery(directory: root.appendingPathComponent("receipts"))
            let destination = root.appendingPathComponent("export.txt")
            let stage = SecureShelfExportStage(destination: destination, recovery: recovery)
            try stage.write(Data("complete private data".utf8))
            let other = SecureShelfExportRecovery(directory: recovery.directory)
            let report = other.recover()
            XCTAssertEqual(report.removed, 0)
            XCTAssertEqual(report.unresolved, 0)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: recovery.directory.path).count, 1)
            try stage.commit()
            XCTAssertEqual(try Data(contentsOf: destination), Data("complete private data".utf8))
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: recovery.directory.path).isEmpty)
            XCTAssertEqual(other.recover().removed, 0)
        }
    }

    func testReceiptFailurePreventsAnyPlaintextAndPreservesDestination() throws {
        try withRoot { root in
            let badRoot = root.appendingPathComponent("receipts")
            try Data("a file, not a directory".utf8).write(to: badRoot)
            let destination = root.appendingPathComponent("export.txt")
            try Data("existing content".utf8).write(to: destination)
            let stage = SecureShelfExportStage(destination: destination,
                recovery: SecureShelfExportRecovery(directory: badRoot))
            XCTAssertThrowsError(try stage.write(Data("private content".utf8)))
            stage.cancel()
            XCTAssertEqual(try Data(contentsOf: destination), Data("existing content".utf8))
            XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: root.path)), ["receipts", "export.txt"])
        }
    }

    func testRecoveryRetriesAnInaccessibleFolderWithoutLosingReceipt() throws {
        try withRoot { root in
            let recovery = SecureShelfExportRecovery(directory: root.appendingPathComponent("receipts"))
            let folder = root.appendingPathComponent("output")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var lease: SecureShelfExportRecovery.Lease? = try recovery.begin(in: folder, id: UUID())
            let pending = try XCTUnwrap(lease?.temporary)
            try Data("private content".utf8).write(to: pending)
            lease = nil
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            let failed = recovery.recover()
            XCTAssertEqual(failed.unresolved, 1)
            XCTAssertEqual(failed.removed, 0)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: recovery.directory.path).count, 1)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            let succeeded = recovery.recover()
            XCTAssertEqual(succeeded.removed, 1)
            XCTAssertEqual(succeeded.unresolved, 0)
            XCTAssertFalse(FileManager.default.fileExists(atPath: pending.path))
        }
    }

    func testFinishedRenameWithAnInterruptedReceiptNeverRemovesDestination() throws {
        try withRoot { root in
            let recovery = SecureShelfExportRecovery(directory: root.appendingPathComponent("receipts"))
            let destination = root.appendingPathComponent("saved.txt")
            var lease: SecureShelfExportRecovery.Lease? = try recovery.begin(in: root, id: UUID())
            let pending = try XCTUnwrap(lease?.temporary)
            try Data("finished export".utf8).write(to: pending)
            try SecureShelfStorage.atomicMove(pending, to: destination)
            lease = nil
            XCTAssertEqual(recovery.recover().removed, 1)
            XCTAssertEqual(try Data(contentsOf: destination), Data("finished export".utf8))
        }
    }

    func testCancellationRetainsReceiptWhenFolderHasMovedAndRecoveryFindsIt() throws {
        try withRoot { root in
            let recovery = SecureShelfExportRecovery(directory: root.appendingPathComponent("receipts"))
            let folder = root.appendingPathComponent("output")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let stage = SecureShelfExportStage(destination: folder.appendingPathComponent("export.txt"), recovery: recovery)
            try stage.write(Data("private content".utf8))
            let renamed = root.appendingPathComponent("renamed")
            try FileManager.default.moveItem(at: folder, to: renamed)
            stage.cancel()
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: recovery.directory.path).count, 1)
            XCTAssertEqual(recovery.recover().removed, 1)
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: renamed.path).isEmpty)
        }
    }

    func testOversizedSealedRecordAndMarkerAreRejectedBeforeReadingContents() throws {
        try withRoot { root in
            let storage = SecureShelfStorage(directory: root)
            let id = UUID()
            let url = storage.url(id)
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            try handle.truncate(atOffset: UInt64(SecureShelfStorage.maximumSealedBytes + 1))
            try handle.close()
            XCTAssertThrowsError(try storage.read(id: id, key: SymmetricKey(size: .bits256))) {
                XCTAssertEqual(($0 as NSError).code, NSFileReadTooLargeError)
            }
            try Data(repeating: 42, count: 4_097).write(to: storage.marker)
            XCTAssertThrowsError(try storage.prepare(key: SymmetricKey(size: .bits256))) {
                XCTAssertEqual(($0 as NSError).code, NSFileReadTooLargeError)
            }
        }
    }

    private func withRoot(_ work: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("vault-recovery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try work(root)
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var state = false
        func set() { lock.lock(); state = true; lock.unlock() }
        var value: Bool { lock.lock(); defer { lock.unlock() }; return state }
    }
}
