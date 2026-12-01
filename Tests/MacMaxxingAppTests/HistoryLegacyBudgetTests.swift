import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryLegacyBudgetTests: XCTestCase {
    func testImageKeyMigrationAtExactLimitRemainsSearchableAndDeletableWithoutGrowingFile() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-image-budget-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = Data(repeating: 42, count: 256)
        let old = PersistedClipboardEntry(item: .init(id: "old", kind: .image, title: "Image", detail: nil,
            searchText: nil, copiedAt: Date(timeIntervalSince1970: 100), deduplicationKey: "old"), payload: .image(payload))
        let original = PersistedHistoryData(clipboardEntries: [old], screenshots: [])
        let limit = try HistoryEncodingBudget.encodedSize(of: original)
        let file = root.appendingPathComponent("history.json")
        let disk = HistoryPersistenceStore(fileURL: file, maximumEncodedBytes: limit)
        XCTAssertTrue(disk.save(original))
        let bytes = try Data(contentsOf: file)
        let worker = HistoryPersistenceCoordinator(store: disk)
        let restored = await worker.flushLatest()
        XCTAssertTrue(restored.isSaved)
        let canonical = ClipboardImageIdentity.key(for: payload)
        XCTAssertEqual(restored.data.clipboardEntries.first?.item.deduplicationKey, canonical)
        XCTAssertEqual(restored.migratedClipboardKeys["old"], [canonical])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        XCTAssertEqual(restored.clipboardEntryCosts["old"], try HistoryEncodingBudget.entryEncodedSize(old))
        try worker.trySubmit(.deleteClipboard(ids: [], keys: ["old"]))
        let deleted = await worker.flushLatest()
        XCTAssertTrue(deleted.isSaved)
        XCTAssertTrue(disk.load().clipboardEntries.isEmpty)
    }

    func testLegacySearchRestorationCannotGrowThePersistedDocumentPastItsLimit() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-legacy-budget-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let payload = String(repeating: "large legacy text ", count: 16_384)
        let old = PersistedClipboardEntry(item: .init(id: "old", kind: .text, title: "Legacy", detail: nil,
            searchText: nil, copiedAt: Date(timeIntervalSince1970: 100), deduplicationKey: "legacy-key"), payload: .text(payload))
        let shot = ScreenshotHistoryItem(id: "shot", name: "shot.png", path: "/fixture/shot.png",
                                         modifiedAt: Date(timeIntervalSince1970: 100))
        let original = PersistedHistoryData(clipboardEntries: [old], screenshots: [shot])
        let limit = try HistoryEncodingBudget.encodedSize(of: original)
        let file = root.appendingPathComponent("history.json")
        let disk = HistoryPersistenceStore(fileURL: file, maximumEncodedBytes: limit)
        XCTAssertTrue(disk.save(original))
        let originalBytes = try Data(contentsOf: file)
        let worker = HistoryPersistenceCoordinator(read: { disk.loadResult() }, write: { disk.save($0) },
            availability: { _ in .present }, maximumEncodedBytes: limit)
        let restored = await worker.flushLatest()
        XCTAssertTrue(restored.isSaved)
        XCTAssertEqual(restored.data.clipboardEntries.first?.item.searchText, payload)
        XCTAssertEqual(try Data(contentsOf: file), originalBytes)
        XCTAssertEqual(restored.clipboardEntryCosts["old"], try HistoryEncodingBudget.entryEncodedSize(old))
        try worker.trySubmit(.deleteScreenshot(shot.path))
        let edited = await worker.flushLatest()
        XCTAssertTrue(edited.isSaved)
        XCTAssertTrue(disk.load().screenshots.isEmpty)
        XCTAssertEqual(disk.load().clipboardEntries.first?.payload.text, payload)
        XCTAssertNil(disk.load().clipboardEntries.first?.item.searchText)
        XCTAssertLessThanOrEqual(try Data(contentsOf: file).count, limit)
    }

    func testExplicitSearchMetadataIsPreservedWhileMissingFileSearchIsDerivedOnlyForUI() async throws {
        let file = PersistedClipboardEntry(item: .init(id: "files", kind: .file, title: "Files", detail: nil,
            searchText: nil, copiedAt: Date(), deduplicationKey: "files-key"), payload: .files(["/a", "/b"]))
        let explicit = PersistedClipboardEntry(item: .init(id: "text", kind: .text, title: "Text", detail: nil,
            searchText: "custom index", copiedAt: Date(), deduplicationKey: "text-key"), payload: .text("content"))
        XCTAssertEqual(file.displayItem.searchText, "/a /b")
        XCTAssertNil(file.normalizedStorageItem.searchText)
        XCTAssertEqual(explicit.normalizedStorageItem.searchText, "custom index")
        XCTAssertEqual(explicit.displayItem.searchText, "custom index")
    }
}
