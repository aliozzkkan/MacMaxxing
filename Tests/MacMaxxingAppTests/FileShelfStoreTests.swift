import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class FileShelfStoreTests: LocalizedTestCase {
    func testTextAndLinkSurviveReloadWithoutBeingTreatedAsFiles() async {
        await MainActor.run {
            let suiteName = "MacMaxxingMixedShelfTests-\(UUID().uuidString)"
            let defaults = InMemoryTestDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let store = FileShelfStore(defaults: defaults)
            store.add(text: "Bir toplantı notu")
            store.add(text: "https://example.com/article")
            store.add(text: "Bir toplantı notu")
            let items = FileShelfStore(defaults: defaults).snapshot().items
            XCTAssertEqual(items.map(\.kind), [.link, .text])
            XCTAssertEqual(items.map(\.path), ["https://example.com/article", "Bir toplantı notu"])
            XCTAssertTrue(FileShelfSnapshot(items: items).existingItems { _ in true }.isEmpty)
        }
    }
    func testSnapshotKeepsMissingFilesUntilUserClearsShelfAndDeduplicatesItems() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingFileShelfTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = directory.appendingPathComponent("first.txt")
        let second = directory.appendingPathComponent("second.txt")
        let missing = directory.appendingPathComponent("missing.txt")
        try Data("1".utf8).write(to: first)
        try Data("2".utf8).write(to: second)

        await MainActor.run {
            let suiteName = "MacMaxxingFileShelfStoreTests-\(UUID().uuidString)"
            let defaults = InMemoryTestDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let store = FileShelfStore(defaults: defaults)
            store.add(urls: [first, first, missing, second])

            XCTAssertEqual(store.snapshot().items.map(\.path), [first.path, missing.path, second.path])
        }
    }

    func testStoreKeepsTheNewestTwentyFiles() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingFileShelfLimitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let files = try (0..<22).map { index -> URL in
            let url = directory.appendingPathComponent("\(index).txt")
            try Data("\(index)".utf8).write(to: url)
            return url
        }

        await MainActor.run {
            let suiteName = "MacMaxxingFileShelfStoreTests-\(UUID().uuidString)"
            let defaults = InMemoryTestDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let store = FileShelfStore(defaults: defaults)
            store.add(urls: files)

            let snapshot = store.snapshot()
            XCTAssertEqual(snapshot.items.count, 20)
            XCTAssertEqual(snapshot.items.first?.path, files[2].path)
            XCTAssertEqual(snapshot.items.last?.path, files[21].path)
        }
    }

    func testStoreRestoresItemsAfterRelaunchAndOnlyClearRemovesThem() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingFileShelfPersistenceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let file = directory.appendingPathComponent("persistent.txt")
        try Data("content".utf8).write(to: file)

        await MainActor.run {
            let suiteName = "MacMaxxingFileShelfStoreTests-\(UUID().uuidString)"
            let defaults = InMemoryTestDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            FileShelfStore(defaults: defaults).add(urls: [file])
            XCTAssertEqual(FileShelfStore(defaults: defaults).snapshot().items.map(\.path), [file.path])

            FileShelfStore(defaults: defaults).clear()
            XCTAssertTrue(FileShelfStore(defaults: defaults).snapshot().items.isEmpty)
        }
    }

    func testRemoveDeletesOnlyTheSelectedShelfEntryAndPersistsTheResult() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingFileShelfRemoveTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = directory.appendingPathComponent("first.txt")
        let second = directory.appendingPathComponent("second.txt")
        try Data("1".utf8).write(to: first)
        try Data("2".utf8).write(to: second)

        await MainActor.run {
            let suiteName = "MacMaxxingFileShelfRemoveTests-\(UUID().uuidString)"
            let defaults = InMemoryTestDefaults(suiteName: suiteName)!
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let store = FileShelfStore(defaults: defaults)
            store.add(urls: [first, second])

            XCTAssertTrue(store.remove(path: first.path))
            XCTAssertFalse(store.remove(path: first.path))
            XCTAssertEqual(store.snapshot().items.map(\.path), [second.path])
            XCTAssertEqual(FileShelfStore(defaults: defaults).snapshot().items.map(\.path), [second.path])
            XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        }
    }
}
