import Foundation
import XCTest
@testable import MacMaxxingCore

final class AtomicFileWriterTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AtomicFileWriterTests-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testWriteNewFileCreatesPrivateFileWithContents() throws {
        let url = directory.appendingPathComponent("a.json")
        try AtomicFileWriter.writeNewFile(Data("hello".utf8), to: url, syncParentDirectory: true)
        XCTAssertEqual(try Data(contentsOf: url), Data("hello".utf8))
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testWriteNewFileRefusesExistingFileAndKeepsIt() throws {
        let url = directory.appendingPathComponent("a.json")
        try Data("old".utf8).write(to: url)
        XCTAssertThrowsError(try AtomicFileWriter.writeNewFile(Data("new".utf8), to: url, removeOnFailure: true)) { error in
            XCTAssertEqual((error as? POSIXError)?.code, .EEXIST)
        }
        XCTAssertEqual(try Data(contentsOf: url), Data("old".utf8), "an existing file must never be overwritten or removed")
    }

    func testWriteNewFileRefusesSymlink() throws {
        let target = directory.appendingPathComponent("target")
        try Data("secret".utf8).write(to: target)
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        XCTAssertThrowsError(try AtomicFileWriter.writeNewFile(Data("x".utf8), to: link))
        XCTAssertEqual(try Data(contentsOf: target), Data("secret".utf8))
    }

    func testReplaceFileSwapsContentsAndLeavesNoTemporary() throws {
        let url = directory.appendingPathComponent("history.json")
        try AtomicFileWriter.replaceFile(at: url, with: Data("one".utf8))
        try AtomicFileWriter.replaceFile(at: url, with: Data("two".utf8), temporaryPrefix: ".history-pending-")
        XCTAssertEqual(try Data(contentsOf: url), Data("two".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["history.json"])
    }

    func testReplaceFileFailureCleansUpTemporary() throws {
        let missing = directory.appendingPathComponent("missing/dir/file")
        XCTAssertThrowsError(try AtomicFileWriter.replaceFile(at: missing, with: Data("x".utf8)))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), [])
    }

    func testRemoveOnFailureDeletesPartialFile() throws {
        let url = directory.appendingPathComponent("recovery.json")
        let missingParentSyncFails = directory.appendingPathComponent("link-parent")
        try FileManager.default.createSymbolicLink(at: missingParentSyncFails, withDestinationURL: directory)
        // A symlinked parent is rejected by the no-follow directory sync after the file was written.
        let viaLink = missingParentSyncFails.appendingPathComponent("recovery.json")
        XCTAssertThrowsError(try AtomicFileWriter.writeNewFile(Data("x".utf8), to: viaLink,
                                                               syncParentDirectory: true, removeOnFailure: true))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}

final class BlockingLatchTests: XCTestCase {
    func testWaitTimesOutWhenNeverSignalled() {
        XCTAssertFalse(BlockingLatch().wait(timeout: 0.05))
    }

    func testSignalBeforeAndAfterWaitBothSucceed() {
        let early = BlockingLatch()
        early.signal()
        XCTAssertTrue(early.wait(timeout: 0))
        let late = BlockingLatch()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { late.signal() }
        XCTAssertTrue(late.wait(timeout: 5))
    }
}

final class LockedValueTests: XCTestCase {
    func testConcurrentMutationIsSerialized() {
        let counter = LockedValue(0)
        DispatchQueue.concurrentPerform(iterations: 1_000) { _ in counter.withLock { $0 += 1 } }
        XCTAssertEqual(counter.value, 1_000)
    }
}
