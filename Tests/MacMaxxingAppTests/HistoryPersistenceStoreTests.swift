import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryPersistenceStoreTests: LocalizedTestCase {
    func testRoundTripPreservesClipboardAndScreenshotData() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingAppTests-\(UUID().uuidString)", isDirectory: true)
        let fileURL = directory.appendingPathComponent("history.json")
        defer { try? FileManager.default.removeItem(at: directory) }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let expected = PersistedHistoryData(
            clipboardEntries: [
                PersistedClipboardEntry(
                    item: ClipboardHistoryItem(
                        id: "clipboard-1",
                        kind: .text,
                        title: "Deneme",
                        detail: nil,
                        copiedAt: date,
                        deduplicationKey: "text:deneme"
                    ),
                    payload: .text("Deneme")
                )
            ],
            screenshots: [
                ScreenshotHistoryItem(
                    id: "screenshot-1",
                    name: "Ekran Görüntüsü.png",
                    path: "/tmp/Ekran Görüntüsü.png",
                    modifiedAt: date
                )
            ]
        )
        let store = HistoryPersistenceStore(fileURL: fileURL)

        XCTAssertTrue(store.save(expected))
        XCTAssertEqual(store.load(), expected)
    }

    func testScreenshotTrackerSkipsUnchangedDataAndRetriesChangesUntilSaved() {
        let original = [
            ScreenshotHistoryItem(
                id: "one",
                name: "one.png",
                path: "/tmp/one.png",
                modifiedAt: Date(timeIntervalSince1970: 100)
            )
        ]
        let changed = original + [
            ScreenshotHistoryItem(
                id: "two",
                name: "two.png",
                path: "/tmp/two.png",
                modifiedAt: Date(timeIntervalSince1970: 200)
            )
        ]
        var tracker = ScreenshotHistoryPersistenceTracker()

        tracker.didLoad(original)
        XCTAssertFalse(tracker.needsSave(original))
        XCTAssertTrue(tracker.needsSave(changed))

        // Başarısız bir disk yazımında didSave çağrılmaz; sonraki yenileme tekrar dener.
        XCTAssertTrue(tracker.needsSave(changed))

        tracker.didSave(changed)
        XCTAssertFalse(tracker.needsSave(changed))
    }

    func testSaveReportsFailureWhenParentPathIsAFile() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingAppSaveFailureTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let blockingFile = directory.appendingPathComponent("not-a-directory")
        try Data("block".utf8).write(to: blockingFile)
        let store = HistoryPersistenceStore(
            fileURL: blockingFile.appendingPathComponent("history.json")
        )

        XCTAssertFalse(store.save(.empty))
    }

    func testCorruptClipboardPayloadDoesNotEraseScreenshotHistory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingHistoryIsolationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let screenshot = ScreenshotHistoryItem(
            id: "safe-screenshot",
            name: "safe.png",
            path: "/tmp/safe.png",
            modifiedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let validData = try encoder.encode(PersistedHistoryData(clipboardEntries: [], screenshots: [screenshot]))
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: validData) as? [String: Any])
        json["clipboardEntries"] = "bozuk-widget-verisi"

        let fileURL = directory.appendingPathComponent("history.json")
        try JSONSerialization.data(withJSONObject: json).write(to: fileURL)

        let loaded = HistoryPersistenceStore(fileURL: fileURL).load()
        XCTAssertTrue(loaded.clipboardEntries.isEmpty)
        XCTAssertEqual(loaded.screenshots, [screenshot])
    }
}
