import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryDurabilityTests: XCTestCase {
    func testDamagedOriginalIsPreservedUntilSaveAndDurableRecoveryCopyKeepsItsExactBytes() throws {
        try withRoot { root in
            let url = root.appendingPathComponent("history.json")
            let original = Data("invalid JSON with recoverable original bytes".utf8)
            try original.write(to: url)
            let issues = Issues()
            let store = HistoryPersistenceStore(fileURL: url)
            store.onIssue = { issues.append($0) }
            XCTAssertEqual(store.load(), .empty)
            XCTAssertEqual(try Data(contentsOf: url), original)
            XCTAssertEqual(issues.values, [.damaged(url)])
            let expected = fixture()
            XCTAssertTrue(store.save(expected))
            XCTAssertEqual(store.load(), expected)
            let copies = try recoveryCopies(in: root)
            XCTAssertEqual(copies.count, 1)
            XCTAssertEqual(try Data(contentsOf: copies[0]), original)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: copies[0].path)[.posixPermissions] as? Int, 0o600)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int, 0o700)
            guard case .recovered(let reportedURL) = issues.values.last else { return XCTFail("Recovery must report its backup") }
            XCTAssertEqual(reportedURL.resolvingSymlinksInPath(), copies[0].resolvingSymlinksInPath())
            XCTAssertTrue(store.save(expected))
            XCTAssertEqual(try recoveryCopies(in: root).count, 1)
        }
    }

    func testInvalidArrayEntryDoesNotEraseValidSiblingsOrOtherWidgetAndOriginalIsBackedUp() throws {
        try withRoot { root in
            let url = root.appendingPathComponent("history.json")
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            let expected = fixture()
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(expected)) as? [String: Any])
            var entries = try XCTUnwrap(json["clipboardEntries"] as? [Any])
            entries.insert(["invalid": true], at: 0)
            entries.append(NSNull())
            json["clipboardEntries"] = entries
            let original = try JSONSerialization.data(withJSONObject: json)
            try original.write(to: url)
            let store = HistoryPersistenceStore(fileURL: url)
            let recovered = store.load()
            XCTAssertEqual(recovered, expected)
            XCTAssertTrue(recovered.recoveredDamagedRecords)
            XCTAssertTrue(store.save(recovered))
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(recoveryCopies(in: root).first)), original)
            XCTAssertEqual(store.load(), expected)
        }
    }

    func testMissingClipboardContentIsDamageRatherThanSilentlyDroppedValidRecord() throws {
        try withRoot { root in
            let url = root.appendingPathComponent("history.json")
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(fixture())) as? [String: Any])
            var entries = try XCTUnwrap(json["clipboardEntries"] as? [[String: Any]])
            var bad = entries[0]
            bad["payload"] = ["kind": "text"]
            entries.append(bad)
            json["clipboardEntries"] = entries
            try JSONSerialization.data(withJSONObject: json).write(to: url)
            let store = HistoryPersistenceStore(fileURL: url)
            let loaded = store.load()
            XCTAssertTrue(loaded.recoveredDamagedRecords)
            XCTAssertEqual(loaded.clipboardEntries.count, 1)
            XCTAssertEqual(loaded.screenshots.count, 1)
        }
    }

    func testTransientPermissionFailurePreservesLoadedSnapshotAndDiskFileAndDoesNotSpamIssues() throws {
        try withRoot { root in
            let folder = root.appendingPathComponent("protected")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appendingPathComponent("history.json")
            let store = HistoryPersistenceStore(fileURL: url)
            let expected = fixture()
            XCTAssertTrue(store.save(expected))
            XCTAssertEqual(store.load(), expected)
            let original = try Data(contentsOf: url)
            let issues = Issues()
            store.onIssue = { issues.append($0) }
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
            XCTAssertEqual(store.load(), expected)
            for _ in 0..<3 { XCTAssertFalse(store.save(.empty)) }
            XCTAssertEqual(issues.values.count, 1)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            XCTAssertEqual(try Data(contentsOf: url), original)
            XCTAssertTrue(store.save(expected))
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder.path)
            XCTAssertFalse(store.save(.empty))
            XCTAssertEqual(issues.values.count, 2)
        }
    }

    func testOversizedExistingHistoryIsNeverLoadedOrOverwritten() throws {
        try withRoot { root in
            let url = root.appendingPathComponent("history.json")
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            let bytes = UInt64(HistoryPersistenceStore.maximumFileBytes + 1)
            try handle.truncate(atOffset: bytes)
            try handle.close()
            let store = HistoryPersistenceStore(fileURL: url)
            let issues = Issues(); store.onIssue = { issues.append($0) }
            XCTAssertEqual(store.load(), .empty)
            XCTAssertFalse(store.save(.empty))
            XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.uint64Value, bytes)
            XCTAssertFalse(issues.values.isEmpty)
            XCTAssertTrue(try recoveryCopies(in: root).isEmpty)
        }
    }

    func testIssueDetectedBeforeHandlerRegistrationIsDeliveredWhenUIConnects() throws {
        try withRoot { root in
            let url = root.appendingPathComponent("history.json")
            try Data("invalid".utf8).write(to: url)
            let store = HistoryPersistenceStore(fileURL: url)
            _ = store.load()
            let issues = Issues(); store.onIssue = { issues.append($0) }
            XCTAssertEqual(issues.values, [.damaged(url)])
        }
    }

    func testMissingOldSectionIsSupportedButUnrecognizedDocumentIsPreservedForRecovery() throws {
        try withRoot { root in
            let url = root.appendingPathComponent("history.json")
            try Data("{\"screenshots\":[]}".utf8).write(to: url)
            let store = HistoryPersistenceStore(fileURL: url)
            XCTAssertFalse(store.load().recoveredDamagedRecords)
            let foreign = Data("{\"different_document\":true}".utf8)
            try foreign.write(to: url)
            XCTAssertEqual(store.load(), .empty)
            XCTAssertTrue(store.save(.empty))
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(recoveryCopies(in: root).first)), foreign)
        }
    }

    private func fixture() -> PersistedHistoryData {
        .init(clipboardEntries: [.init(item: .init(id: "valid", kind: .text, title: "valid", detail: nil,
            copiedAt: Date(timeIntervalSince1970: 1_700_000_000), deduplicationKey: "valid"), payload: .text("original valid content"))],
            screenshots: [.init(id: "screenshot", name: "safe.png", path: "/tmp/safe.png", modifiedAt: Date(timeIntervalSince1970: 1_700_000_000))])
    }

    private func recoveryCopies(in root: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("history-recovery-") }
    }
    private func withRoot(_ work: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-durability-" + UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try work(root)
    }
    private final class Issues: @unchecked Sendable {
        private let lock = NSLock()
        private var contents: [HistoryPersistenceStore.Issue] = []
        func append(_ value: HistoryPersistenceStore.Issue) { lock.lock(); contents.append(value); lock.unlock() }
        var values: [HistoryPersistenceStore.Issue] { lock.lock(); defer { lock.unlock() }; return contents }
    }
}
