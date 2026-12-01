import Foundation
@testable import MacMaxxingApp
import XCTest

final class AppLogStoreTests: XCTestCase {
    private final class Sink: @unchecked Sendable {
        let gate = DispatchSemaphore(value: 0)
        private let lock = NSLock()
        private var values: [Data] = []
        private var started = false
        func append(_ data: Data) {
            lock.lock(); let first = !started; started = true; lock.unlock()
            if first { _ = gate.wait(timeout: .now() + 5) }
            lock.lock(); values.append(data); lock.unlock()
        }
        var didStart: Bool { lock.lock(); defer { lock.unlock() }; return started }
        var lines: [Data] { lock.lock(); defer { lock.unlock() }; return values }
    }

    func testSlowDiskNeverRunsOnCallerAndQueueIncludesTheActiveRecord() async throws {
        let sink = Sink()
        var limits = AppLogWriter.Limits()
        limits.maximumPendingRecords = 2
        let writer = AppLogWriter(fileURL: URL(fileURLWithPath: "/unused-fixture.log"), limits: limits) { line in
            XCTAssertFalse(Thread.isMainThread)
            sink.append(line)
        }
        defer { sink.gate.signal() }
        XCTAssertTrue(writer.record(Data("first\n".utf8)))
        for _ in 0..<1_000 {
            if sink.didStart { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTAssertTrue(sink.didStart)
        XCTAssertTrue(writer.record(Data("second\n".utf8)))
        XCTAssertFalse(writer.record(Data("third\n".utf8)))
        XCTAssertEqual(writer.pendingSize.records, 2)
        sink.gate.signal()
        let flushed = await writer.flush()
        XCTAssertTrue(flushed)
        XCTAssertEqual(Array(sink.lines.prefix(2)), [Data("first\n".utf8), Data("second\n".utf8)])
        XCTAssertEqual(sink.lines.count, 3, "Overflow is recorded, rather than silently hiding diagnostic loss")
        XCTAssertEqual(writer.pendingSize.bytes, 0)
    }

    func testDeniedExistingLogIsPreservedAndRetryAppendsAfterAccessReturns() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LogTest-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("MacMaxxing.log")
        let original = Data("original diagnostic history\n".utf8)
        try original.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path); try? FileManager.default.removeItem(at: folder) }
        let writer = AppLogWriter(fileURL: file)
        writer.record(Data("new diagnostic\n".utf8))
        let denied = await writer.flush()
        XCTAssertFalse(denied)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(writer.pendingSize.records, 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let retried = await writer.flush()
        XCTAssertTrue(retried)
        XCTAssertEqual(try Data(contentsOf: file), original + Data("new diagnostic\n".utf8))
    }

    func testRotationBoundsTotalFilesPreservesRecentLinesAndPrivatePermissions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LogRotate-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("MacMaxxing.log")
        var limits = AppLogWriter.Limits()
        limits.maximumFileBytes = 256
        limits.archiveCount = 2
        limits.maximumLineBytes = 128
        let writer = AppLogWriter(fileURL: file, limits: limits)
        for index in 0..<20 { XCTAssertTrue(writer.record(Data("entry-\(index) ".utf8) + Data(repeating: 120, count: 90) + Data([10]))) }
        let flushed = await writer.flush()
        XCTAssertTrue(flushed)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertLessThanOrEqual(files.count, 3)
        for file in files {
            let info = try FileManager.default.attributesOfItem(atPath: file.path)
            XCTAssertLessThanOrEqual(info[.size] as? Int ?? Int.max, 256)
            XCTAssertEqual(info[.posixPermissions] as? Int, 0o600)
        }
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("entry-19"))
    }

    func testQueuedLinesAreWrittenInOrderAcrossRotationAsOneBatch() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LogBatch-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("MacMaxxing.log")
        var limits = AppLogWriter.Limits()
        limits.maximumFileBytes = 400
        limits.archiveCount = 3
        limits.maximumLineBytes = 128
        let writer = AppLogWriter(fileURL: file, limits: limits)
        for index in 0..<12 { XCTAssertTrue(writer.record(Data(String(format: "line-%02d ", index).utf8) + Data(repeating: 120, count: 80) + Data([10]))) }
        let flushed = await writer.flush()
        XCTAssertTrue(flushed)
        XCTAssertEqual(writer.pendingSize.records, 0)
        var text = ""
        for suffix in ["3", "2", "1", ""] {
            let url = suffix.isEmpty ? file : file.appendingPathExtension(suffix)
            if let data = try? Data(contentsOf: url) {
                XCTAssertLessThanOrEqual(data.count, 400)
                text += String(decoding: data, as: UTF8.self)
            }
        }
        let numbers = text.split(separator: "\n").compactMap { Int($0.dropFirst(5).prefix(2)) }
        XCTAssertEqual(numbers, Array(0..<12), "every line is kept once, oldest archive first")
    }

    func testOversizedLegacyLogKeepsItsNewestCompleteLinesWithinBudget() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LogLegacy-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("MacMaxxing.log")
        try Data((String(repeating: "old line\n", count: 2_000) + "last original\n").utf8).write(to: file)
        var limits = AppLogWriter.Limits()
        limits.maximumFileBytes = 256
        limits.maximumLineBytes = 128
        let writer = AppLogWriter(fileURL: file, limits: limits)
        writer.record(Data("new line\n".utf8))
        let flushed = await writer.flush()
        XCTAssertTrue(flushed)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        var combined = ""
        for file in files {
            let data = try Data(contentsOf: file)
            XCTAssertLessThanOrEqual(data.count, 256)
            combined += String(decoding: data, as: UTF8.self)
        }
        XCTAssertTrue(combined.contains("last original"))
        XCTAssertTrue(combined.contains("new line"))
    }

    func testSymlinkLogDoesNotModifyItsTarget() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LogLink-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("untouched.txt")
        try Data("original".utf8).write(to: target)
        let file = folder.appendingPathComponent("MacMaxxing.log")
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: target)
        let writer = AppLogWriter(fileURL: file)
        writer.record(Data("must not write\n".utf8))
        let flushed = await writer.flush()
        XCTAssertFalse(flushed)
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "original")
    }
}
