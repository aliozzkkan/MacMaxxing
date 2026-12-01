import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class HistoryEncodingBudgetTests: XCTestCase {
    private func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }

    private func entry(_ payload: PersistedClipboardPayload, text: String = "fixture") -> PersistedClipboardEntry {
        let kind: ClipboardHistoryItemKind
        switch payload.kind { case .text: kind = .text; case .files: kind = .file; case .image: kind = .image }
        return .init(item: .init(id: text, kind: kind, title: text, detail: text, searchText: text,
            copiedAt: Date(timeIntervalSince1970: 1_600_000_000), deduplicationKey: "key:" + text), payload: payload)
    }

    private func screenshot(_ text: String) -> ScreenshotHistoryItem {
        .init(id: text, name: text, path: text, modifiedAt: Date(timeIntervalSince1970: -1_234_567))
    }

    private func data(_ entries: [PersistedClipboardEntry], screenshots: [ScreenshotHistoryItem] = []) -> PersistedHistoryData {
        .init(clipboardEntries: entries, screenshots: screenshots)
    }

    func testEmptyAndMixedDocumentCountMatchesActualFoundationEncoder() throws {
        let fixtures = [PersistedHistoryData.empty, data([entry(.text("hello"))]),
            data([entry(.text("hello")), entry(.files(["/tmp/a", "/tmp/b"])), entry(.image(Data([0, 255, 34])))],
                 screenshots: [screenshot("/tmp/shot.png"), screenshot("/Volumes/T7 Mac/photo.heic")])]
        for fixture in fixtures {
            XCTAssertEqual(try HistoryEncodingBudget.encodedSize(of: fixture), try encoder().encode(fixture).count)
        }
    }

    func testAllControlCharactersQuotesSlashesAndUnicodeCountMatchesActualEncoder() throws {
        let controls = String(String.UnicodeScalarView((0...31).compactMap(UnicodeScalar.init)))
        let unusual = controls + "\"\\/ ÖĞÜşıé あ 😀 \u{2028}\u{2029}\u{007f}"
        let fixture = data([entry(.text(unusual), text: unusual), entry(.files([unusual, unusual + "/tmp"]), text: "file")],
                           screenshots: [screenshot(unusual)])
        XCTAssertEqual(try HistoryEncodingBudget.encodedSize(of: fixture), try encoder().encode(fixture).count)
    }

    func testBase64PaddingAndSlashHeavyImageNeverAllocatesAnEncodedCopyToCount() throws {
        for size in [0, 1, 2, 3, 4, 5, 6, 7, 1_024, 8_193] {
            let fixture = data([entry(.image(Data(repeating: 255, count: size)))])
            XCTAssertEqual(try HistoryEncodingBudget.encodedSize(of: fixture), try encoder().encode(fixture).count, "size \(size)")
        }
    }

    func testAllOptionalPayloadAndItemFieldsAreCounted() throws {
        let payload = PersistedClipboardPayload(kind: .text, text: "text", filePaths: [], imageData: Data([255]))
        let minimal = PersistedClipboardEntry(item: .init(id: "id", kind: .text, title: "title", detail: nil,
            searchText: nil, copiedAt: Date(timeIntervalSince1970: 0), deduplicationKey: "key"), payload: .text("value"))
        for fixture in [data([minimal]), data([entry(payload)])] {
            XCTAssertEqual(try HistoryEncodingBudget.encodedSize(of: fixture), try encoder().encode(fixture).count)
        }
    }

    func testExactLimitSucceedsAndOneByteBelowFailsBeforeSerializingDocument() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-budget-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("history.json")
        let fixture = data([entry(.image(Data(repeating: 255, count: 300)))], screenshots: [screenshot("/tmp/image.png")])
        let bytes = try encoder().encode(fixture)
        let goodProbe = SerializationProbe()
        let good = HistoryPersistenceStore(fileURL: file, maximumEncodedBytes: bytes.count, serialize: { try goodProbe.serialize($0) })
        XCTAssertTrue(good.save(fixture))
        XCTAssertEqual(goodProbe.count, 1)
        XCTAssertEqual(good.load(), fixture)
        let original = try Data(contentsOf: file)
        let rejectedProbe = SerializationProbe()
        let rejected = HistoryPersistenceStore(fileURL: file, maximumEncodedBytes: bytes.count - 1,
            serialize: { try rejectedProbe.serialize($0) })
        XCTAssertFalse(rejected.save(fixture))
        XCTAssertEqual(rejectedProbe.count, 0)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["history.json"])
    }

    func testOversizedNewDocumentLeavesDamagedOriginalAndRecoveryStateUntouched() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-budget-recovery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("history.json")
        let original = Data("damaged but must survive".utf8)
        try original.write(to: file)
        let probe = SerializationProbe()
        let store = HistoryPersistenceStore(fileURL: file, maximumEncodedBytes: 2_048, serialize: { try probe.serialize($0) })
        let oversized = data([entry(.image(Data(repeating: 255, count: 8_192)))])
        XCTAssertFalse(store.save(oversized))
        XCTAssertEqual(probe.count, 0)
        XCTAssertEqual(try Data(contentsOf: file), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["history.json"])
        let small = data([entry(.text("small"))])
        XCTAssertTrue(store.save(small))
        XCTAssertEqual(store.load(), small)
        let copies = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("history-recovery-") }
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(try Data(contentsOf: copies[0]), original)
    }

    func testRejectedDocumentDoesNotCreateDirectoryAndInvalidLimitsDoNotOverflow() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-budget-empty-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let probe = SerializationProbe()
        let store = HistoryPersistenceStore(fileURL: root.appendingPathComponent("history.json"), maximumEncodedBytes: 0,
            serialize: { try probe.serialize($0) })
        XCTAssertFalse(store.save(.empty))
        XCTAssertEqual(probe.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        for limit in [Int.min, -1, 0, 1] {
            XCTAssertThrowsError(try HistoryEncodingBudget.encodedSize(of: .empty, maximumBytes: limit))
        }
        XCTAssertNoThrow(try HistoryEncodingBudget.encodedSize(of: .empty, maximumBytes: Int.max))
    }

    func testRejectedLargeImageDoesNotCallSerializerOrChangeLoadedClipboardAndScreenshots() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("history-budget-large-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("history.json")
        let original = data([entry(.text("pin me"))], screenshots: [screenshot("/fixture/screenshot.png")])
        let probe = SerializationProbe()
        let store = HistoryPersistenceStore(fileURL: file, maximumEncodedBytes: 1_024 * 1_024, serialize: { try probe.serialize($0) })
        XCTAssertTrue(store.save(original))
        let bytes = try Data(contentsOf: file)
        var changed = original
        changed.clipboardEntries.append(entry(.image(Data(repeating: 42, count: 8 * 1_024 * 1_024))))
        XCTAssertFalse(store.save(changed))
        XCTAssertEqual(probe.count, 1)
        XCTAssertEqual(store.load(), original)
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }

    private final class SerializationProbe {
        private(set) var count = 0
        func serialize(_ data: PersistedHistoryData) throws -> Data {
            count += 1
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.withoutEscapingSlashes]
            return try encoder.encode(data)
        }
    }
}
