import XCTest
@testable import MacMaxxingCore

final class HistorySnapshotTests: LocalizedTestCase {
    func testRestoredDuplicateClipboardIdentitiesKeepNewestEntryAndValidOrder() {
        func item(_ id: String, _ key: String, _ time: Double) -> ClipboardHistoryItem {
            .init(id: id, kind: .text, title: "\(time)", detail: nil,
                  copiedAt: Date(timeIntervalSince1970: time), deduplicationKey: key)
        }
        let state = ClipboardHistoryState(items: [item("a", "a", 1), item("b", "b", 2),
            item("a", "new-a", 3), item("different-id", "b", 0), item("c", "c", 4)])
        XCTAssertEqual(state.items.map(\.id), ["b", "a", "c"])
        XCTAssertEqual(state.items.first { $0.id == "a" }?.title, "3.0")
    }

    func testScreenshotHistoryRecoversDuplicateIDsAndPathsBeforeMerge() {
        func item(_ id: String, _ path: String, _ time: Double) -> ScreenshotHistoryItem {
            .init(id: id, name: path, path: path, modifiedAt: Date(timeIntervalSince1970: time))
        }
        var history = ScreenshotHistoryState(items: [item("a", "/a", 1), item("a", "/a", 3),
            item("alias", "/a", 2), item("b", "/b", 4)])
        history.merge(.init(items: [item("b", "/b", 5), item("c", "/c", 6)]))
        XCTAssertEqual(history.items.map(\.id), ["c", "b", "a"])
        XCTAssertEqual(history.items.last?.modifiedAt, Date(timeIntervalSince1970: 3))
        XCTAssertEqual(ScreenshotHistorySnapshot(items: [item("a", "/a", 1), item("alias", "/a", 2)]).items.count, 1)
    }

    func testScreenshotHistoryRetainsTemporarilyUnavailableFiles() {
        var history = ScreenshotHistoryState(items: ["ready", "denied", "deleted"].map {
            .init(id: $0, name: $0, path: $0, modifiedAt: Date())
        })
        history.removeMissingFiles(availability: { path in
            path == "deleted" ? .missing : (path == "denied" ? .unavailable : .present)
        })
        XCTAssertEqual(Set(history.items.map(\.id)), ["ready", "denied"])
    }

    func testPinnedClipboardItemSurvivesCapacityTrimming() {
        var history = ClipboardHistoryState()
        history.record(kind: .text, title: "Sabit", detail: nil, deduplicationKey: "pinned", copiedAt: .distantPast,
                       capacity: 3, preservingKeys: ["pinned"])
        for index in 0..<5 {
            history.record(kind: .text, title: "Yeni \(index)", detail: nil, deduplicationKey: "new-\(index)",
                           copiedAt: Date(), capacity: 3, preservingKeys: ["pinned"])
        }
        XCTAssertEqual(history.snapshot().items.count, 3)
        XCTAssertTrue(history.snapshot().items.contains { $0.deduplicationKey == "pinned" })
    }
    func testClipboardHistoryKeepsOnlyLatestHundredItems() {
        var history = ClipboardHistoryState()

        for index in 1...101 {
            history.record(
                kind: .text,
                title: "Metin \(index)",
                detail: "\(index) karakter",
                deduplicationKey: "text-\(index)",
                copiedAt: Date(timeIntervalSince1970: TimeInterval(index)),
                idProvider: { "id-\(index)" }
            )
        }

        let snapshot = history.snapshot()

        XCTAssertEqual(snapshot.items.count, 100)
        XCTAssertEqual(snapshot.items.first?.title, "Metin 101")
        XCTAssertEqual(snapshot.items.last?.title, "Metin 2")
    }

    func testClipboardHistoryMovesDuplicateItemToTheFront() {
        var history = ClipboardHistoryState()
        history.record(
            kind: .text,
            title: "İlk metin",
            detail: "8 karakter",
            deduplicationKey: "same-text",
            copiedAt: Date(timeIntervalSince1970: 1),
            idProvider: { "first-id" }
        )
        history.record(
            kind: .text,
            title: "Başka metin",
            detail: "11 karakter",
            deduplicationKey: "other-text",
            copiedAt: Date(timeIntervalSince1970: 2),
            idProvider: { "second-id" }
        )

        history.record(
            kind: .text,
            title: "İlk metin",
            detail: "8 karakter",
            deduplicationKey: "same-text",
            copiedAt: Date(timeIntervalSince1970: 3),
            idProvider: { "unused-id" }
        )

        let snapshot = history.snapshot()

        XCTAssertEqual(snapshot.items.count, 2)
        XCTAssertEqual(snapshot.items.map(\.id), ["first-id", "second-id"])
        XCTAssertEqual(snapshot.items.first?.copiedAt, Date(timeIntervalSince1970: 3))
    }

    func testClipboardHistoryCanDeleteSingleItem() {
        var history = ClipboardHistoryState()
        history.record(
            kind: .text,
            title: "A",
            detail: nil,
            deduplicationKey: "a",
            copiedAt: Date(),
            idProvider: { "a-id" }
        )
        history.record(
            kind: .text,
            title: "B",
            detail: nil,
            deduplicationKey: "b",
            copiedAt: Date(),
            idProvider: { "b-id" }
        )

        history.delete(id: "a-id")

        XCTAssertEqual(history.snapshot().items.map(\.id), ["b-id"])
    }

    func testClipboardHistoryCanClearAllItems() {
        var history = ClipboardHistoryState()
        history.record(
            kind: .text,
            title: "A",
            detail: nil,
            deduplicationKey: "a",
            copiedAt: Date(),
            idProvider: { "a-id" }
        )

        history.clear()

        XCTAssertTrue(history.snapshot().items.isEmpty)
    }

    func testScreenshotSnapshotSkipsDeletedFilesWithoutChangingOrder() {
        let snapshot = ScreenshotHistorySnapshot(items: [
            ScreenshotHistoryItem(
                id: "/tmp/missing.png",
                name: "missing.png",
                path: "/tmp/missing.png",
                modifiedAt: Date(timeIntervalSince1970: 3)
            ),
            ScreenshotHistoryItem(
                id: "/tmp/ready.png",
                name: "ready.png",
                path: "/tmp/ready.png",
                modifiedAt: Date(timeIntervalSince1970: 2)
            )
        ])

        let existing = snapshot.existingItems { path in
            path == "/tmp/ready.png"
        }

        XCTAssertEqual(existing.map(\.name), ["ready.png"])
    }

    func testScreenshotHistoryMergesNewItemsNewestFirst() {
        var history = ScreenshotHistoryState(items: [
            ScreenshotHistoryItem(
                id: "/tmp/old.png",
                name: "old.png",
                path: "/tmp/old.png",
                modifiedAt: Date(timeIntervalSince1970: 1)
            )
        ])

        history.merge(ScreenshotHistorySnapshot(items: [
            ScreenshotHistoryItem(
                id: "/tmp/new.png",
                name: "new.png",
                path: "/tmp/new.png",
                modifiedAt: Date(timeIntervalSince1970: 3)
            ),
            ScreenshotHistoryItem(
                id: "/tmp/old.png",
                name: "old.png",
                path: "/tmp/old.png",
                modifiedAt: Date(timeIntervalSince1970: 2)
            )
        ]))

        XCTAssertEqual(history.snapshot().items.map(\.name), ["new.png", "old.png"])
        XCTAssertEqual(history.snapshot().items.last?.modifiedAt, Date(timeIntervalSince1970: 2))
    }

    func testScreenshotHistoryCanDeleteAndClear() {
        var history = ScreenshotHistoryState(items: [
            ScreenshotHistoryItem(
                id: "/tmp/a.png",
                name: "a.png",
                path: "/tmp/a.png",
                modifiedAt: Date(timeIntervalSince1970: 1)
            ),
            ScreenshotHistoryItem(
                id: "/tmp/b.png",
                name: "b.png",
                path: "/tmp/b.png",
                modifiedAt: Date(timeIntervalSince1970: 2)
            )
        ])

        history.delete(id: "/tmp/a.png")
        XCTAssertEqual(history.snapshot().items.map(\.id), ["/tmp/b.png"])

        history.clear()
        XCTAssertTrue(history.snapshot().items.isEmpty)
    }

    func testScreenshotHistoryRemovesMissingFiles() {
        var history = ScreenshotHistoryState(items: [
            ScreenshotHistoryItem(
                id: "/tmp/missing.png",
                name: "missing.png",
                path: "/tmp/missing.png",
                modifiedAt: Date(timeIntervalSince1970: 2)
            ),
            ScreenshotHistoryItem(
                id: "/tmp/ready.png",
                name: "ready.png",
                path: "/tmp/ready.png",
                modifiedAt: Date(timeIntervalSince1970: 1)
            )
        ])

        history.removeMissingFiles { path in
            path == "/tmp/ready.png"
        }

        XCTAssertEqual(history.snapshot().items.map(\.name), ["ready.png"])
    }
}
