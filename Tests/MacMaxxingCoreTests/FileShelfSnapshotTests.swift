import XCTest
@testable import MacMaxxingCore

final class FileShelfSnapshotTests: LocalizedTestCase {
    func testTextItemsAreNotReturnedByFileActions() {
        let snapshot = FileShelfSnapshot(items: [
            FileShelfItem(name: "Link", path: "https://example.com", kind: .link),
            FileShelfItem(name: "File", path: "/tmp/real", kind: .file)
        ])
        XCTAssertEqual(snapshot.firstExistingItem { _ in true }?.name, "File")
    }
    func testFirstExistingItemSkipsDeletedFiles() {
        let snapshot = FileShelfSnapshot(items: [
            FileShelfItem(name: "missing.txt", path: "/tmp/missing.txt"),
            FileShelfItem(name: "ready.txt", path: "/tmp/ready.txt")
        ])

        let item = snapshot.firstExistingItem { path in
            path == "/tmp/ready.txt"
        }

        XCTAssertEqual(item?.name, "ready.txt")
    }

    func testFirstExistingItemReturnsNilWhenAllFilesAreGone() {
        let snapshot = FileShelfSnapshot(items: [
            FileShelfItem(name: "missing.txt", path: "/tmp/missing.txt")
        ])

        XCTAssertNil(snapshot.firstExistingItem { _ in false })
    }

    func testExistingItemsSkipsDeletedFilesWithoutChangingOrder() {
        let snapshot = FileShelfSnapshot(items: [
            FileShelfItem(name: "missing.txt", path: "/tmp/missing.txt"),
            FileShelfItem(name: "brief.pdf", path: "/tmp/brief.pdf"),
            FileShelfItem(name: "notes.txt", path: "/tmp/notes.txt")
        ])

        let existing = snapshot.existingItems { path in
            path == "/tmp/brief.pdf" || path == "/tmp/notes.txt"
        }

        XCTAssertEqual(existing.map(\.name), ["brief.pdf", "notes.txt"])
    }
}
