import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryRecoveryTests: XCTestCase {
    @MainActor
    func testDuplicatePersistedClipboardRecordRestoresMatchingNewestPayload() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let storage = HistoryPersistenceStore(fileURL: url)
        let entries = [1.0, 2.0].map { time in
            PersistedClipboardEntry(item: .init(id: "duplicate", kind: .text, title: "\(time)", detail: nil,
                copiedAt: Date(timeIntervalSince1970: time), deduplicationKey: "text:\(time)"), payload: .text("\(time)"))
        }
        XCTAssertTrue(storage.save(.init(clipboardEntries: entries, screenshots: [])))
        let board = NSPasteboard(name: .init("history-\(UUID())"))
        defer { board.releaseGlobally() }
        let store = ClipboardHistoryStore(pasteboard: board, persistenceStore: storage)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.snapshot().items.count, 1)
        XCTAssertTrue(store.copyItem(id: "duplicate"))
        XCTAssertEqual(board.string(forType: .string), "2.0")
    }

    @MainActor
    func testPinsAndTagsArePersistedAsHashesAndLegacyRawKeysMigrate() async throws {
        let secret = "hunter2-secret-token"
        let suite = "history-pin-hash-\(UUID())"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let storage = HistoryPersistenceStore(fileURL: url)
        let entry = PersistedClipboardEntry(item: .init(id: "t", kind: .text, title: "t", detail: nil,
            copiedAt: Date(), deduplicationKey: "text:\(secret)"), payload: .text(secret))
        XCTAssertTrue(storage.save(.init(clipboardEntries: [entry], screenshots: [])))
        // A raw pin and raw tag written by an older version.
        defaults.set(["text:\(secret)"], forKey: "clipboardPinnedKeys.v1")
        defaults.set(["text:\(secret)": ["work"]], forKey: ClipboardTagPolicy.defaultsKey)
        let board = NSPasteboard(name: .init("history-\(UUID())"))
        defer { board.releaseGlobally() }
        var store: ClipboardHistoryStore? = ClipboardHistoryStore(pasteboard: board, persistenceStore: storage, pinDefaults: defaults)
        _ = await store?.flush()
        XCTAssertEqual(store?.isPinned(id: "t"), true)
        XCTAssertEqual(store?.tags(for: "t"), ["work"])
        let pins = defaults.stringArray(forKey: "clipboardPinnedKeys.v1") ?? []
        XCTAssertEqual(pins, [ClipboardKeyHash.hashed("text:\(secret)")])
        let tags = defaults.dictionary(forKey: ClipboardTagPolicy.defaultsKey) as? [String: [String]]
        XCTAssertEqual(tags, [ClipboardKeyHash.hashed("text:\(secret)"): ["work"]])
        XCTAssertFalse(pins.joined().contains(secret))

        // A fresh store resolves the stored hashes against the restored history.
        store = nil
        let again = ClipboardHistoryStore(pasteboard: board, persistenceStore: storage, pinDefaults: defaults)
        _ = await again.flush()
        XCTAssertTrue(again.isPinned(id: "t"))
        XCTAssertEqual(again.tags(for: "t"), ["work"])
        XCTAssertEqual(defaults.stringArray(forKey: "clipboardPinnedKeys.v1"), [ClipboardKeyHash.hashed("text:\(secret)")])
    }

    @MainActor
    func testLegacyImagePrefixCollisionRestoresBothImagesAndPins() async throws {
        let suite = "history-pins-\(UUID())"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("history-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let storage = HistoryPersistenceStore(fileURL: url)
        let one = Data(repeating: 0, count: 128)
        var two = one
        two[127] = 255
        let legacyKey = "image:\(one.count):\(one.prefix(64).base64EncodedString())"
        XCTAssertEqual(legacyKey, "image:\(two.count):\(two.prefix(64).base64EncodedString())")
        XCTAssertNotEqual(ClipboardImageIdentity.key(for: one), ClipboardImageIdentity.key(for: two))
        let entries = [one, two].enumerated().map { index, data in
            PersistedClipboardEntry(item: .init(id: "image-\(index)", kind: .image, title: "Image", detail: nil,
                copiedAt: Date(), deduplicationKey: legacyKey), payload: .image(data))
        }
        defaults.set([legacyKey], forKey: "clipboardPinnedKeys.v1")
        XCTAssertTrue(storage.save(.init(clipboardEntries: entries, screenshots: [])))
        let board = NSPasteboard(name: .init("history-\(UUID())"))
        defer { board.releaseGlobally() }
        let store = ClipboardHistoryStore(pasteboard: board, persistenceStore: storage, pinDefaults: defaults)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.snapshot().items.count, 2)
        XCTAssertTrue(store.isPinned(id: "image-0"))
        XCTAssertTrue(store.isPinned(id: "image-1"))
        XCTAssertEqual(Set(defaults.stringArray(forKey: "clipboardPinnedKeys.v1") ?? []),
            Set([ClipboardImageIdentity.key(for: one), ClipboardImageIdentity.key(for: two)].map(ClipboardKeyHash.hashed)))
    }

    func testOnlyConfirmedDeletionInReadableParentIsMissing() {
        let missing = CocoaError(.fileReadNoSuchFile)
        XCTAssertEqual(ScreenshotHistoryReader.availability(of: "/tmp/test.png", inspect: { _ in throw missing },
            directoryNames: { _ in [] }), .missing)
        XCTAssertEqual(ScreenshotHistoryReader.availability(of: "/Volumes/offline/test.png", inspect: { _ in throw missing },
            directoryNames: { _ in throw CocoaError(.fileReadNoSuchFile) }), .unavailable)
        XCTAssertEqual(ScreenshotHistoryReader.availability(of: "/tmp/test.png", inspect: { _ in throw CocoaError(.fileReadNoPermission) },
            directoryNames: { _ in XCTFail("Permission errors must never be inferred as deletion"); return [] }), .unavailable)
        XCTAssertEqual(ScreenshotHistoryReader.availability(of: "/tmp/test.png", inspect: { _ in throw missing },
            directoryNames: { _ in ["test.png"] }), .unavailable)
        XCTAssertEqual(ScreenshotHistoryReader.availability(of: "/tmp/test.png", inspect: { _ in },
            directoryNames: { _ in XCTFail("Existing file needs no directory scan"); return [] }), .present)
    }
}
