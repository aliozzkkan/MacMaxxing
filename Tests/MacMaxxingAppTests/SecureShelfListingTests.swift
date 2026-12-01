import CryptoKit
import Foundation
@testable import MacMaxxingApp
import XCTest

final class SecureShelfListingTests: XCTestCase {
    func testNewWriterAvoidsBase64SlashExpansionAndLegacyEscapedRecordsRemainReadable() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VaultSlash-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = SecureShelfStorage(directory: folder)
        let key = SymmetricKey(size: .bits256)
        try storage.prepare(key: key)
        let content = Data(repeating: 255, count: 2 * 1_024 * 1_024)
        let entry = SecureShelfEntry(id: UUID(), name: "legacy slash fixture", kind: .file, byteCount: content.count, createdAt: Date())
        let record = SecureShelfStorage.Record(entry: entry, content: content)
        let encoder = JSONEncoder()
        let legacy = try encoder.encode(record)
        XCTAssertNotNil(legacy.range(of: Data("\\/".utf8)))
        XCTAssertLessThanOrEqual(legacy.count + 28,
                                SecureShelfStorage.sealedByteLimit(contentBytes: content.count, escapingSlashes: true))
        let sealed = try XCTUnwrap(AES.GCM.seal(legacy, using: key, authenticating: Data(entry.id.uuidString.utf8)).combined)
        try sealed.write(to: storage.url(entry.id))
        XCTAssertEqual(try storage.listing(key: key).entries, [entry])
        XCTAssertEqual(try storage.read(id: entry.id, key: key).content, content)
        try storage.save(record, key: key)
        let current = try AES.GCM.open(AES.GCM.SealedBox(combined: Data(contentsOf: storage.url(entry.id))), using: key,
                                      authenticating: Data(entry.id.uuidString.utf8))
        XCTAssertNil(current.range(of: Data("\\/".utf8)))
        XCTAssertLessThanOrEqual(current.count + 28,
                                SecureShelfStorage.sealedByteLimit(contentBytes: content.count, escapingSlashes: false))
        XCTAssertEqual(try storage.read(id: entry.id, key: key).content, content)
    }

    func testMetadataListingMatchesUnchangedFullRecordDecoderForEscapesTypesDuplicatesAndInvalidContent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VaultSummary-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = SecureShelfStorage(directory: folder)
        let key = SymmetricKey(size: .bits256)
        try storage.prepare(key: key)
        let id = UUID()
        let entry = SecureShelfEntry(id: id, name: "slash/quote\" Türkçe 🙂", kind: .file, byteCount: 1, createdAt: Date(timeIntervalSince1970: 0))
        let entryJSON = String(decoding: try JSONEncoder().encode(entry), as: UTF8.self)
        let values = ["\"/w==\"", "\"\\/w==\"", "\"\\u002fw==\"", "\"\\u0041\\u0041==\"",
                      "\"AA==AA==\"", "\"éAAA\"", "\"AA\\nAA\"", "\"AAAA\"", "\"\"", "null", "12", "[]", "{}"]
        var corpus = values.map { "{\"entry\":\(entryJSON),\"content\":\($0)}" }
        corpus += ["{\"entry\":\(entryJSON),\"\\u0063ontent\":\"/w==\"}",
                   "{\"content\":\"/w==\",\"entry\":\(entryJSON),\"unknown\":{\"nested\":[1,2,3]}}",
                   "{\"entry\":\(entryJSON),\"content\":\"/w==\",\"content\":\"bad\"}",
                   "{\"entry\":\(entryJSON),\"content\":\"bad\",\"content\":\"/w==\"}",
                   "{\"entry\":null,\"content\":\"/w==\"}",
                   "{\"entry\":\(entryJSON)}", "{\"entry\":\(entryJSON),\"content\":\"/w==\",}"]
        for (index, json) in corpus.enumerated() {
            let sealed = try XCTUnwrap(AES.GCM.seal(Data(json.utf8), using: key, authenticating: Data(id.uuidString.utf8)).combined)
            try sealed.write(to: storage.url(id))
            let expected = try? storage.read(id: id, key: key).entry
            let listing = try storage.listing(key: key)
            XCTAssertEqual(listing.entries, expected.map { [$0] } ?? [], "JSON corpus member \(index)")
            XCTAssertEqual(listing.issues.count, expected == nil ? 1 : 0)
            XCTAssertEqual(try Data(contentsOf: storage.url(id)), sealed, "Listing must not alter an unreadable source")
        }
    }

    func testLargeAuthenticatedFileListsMetadataAndStillExportsIdenticalContents() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VaultSummaryLarge-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let storage = SecureShelfStorage(directory: folder)
        let key = SymmetricKey(size: .bits256)
        try storage.prepare(key: key)
        let content = Data(repeating: 255, count: 8 * 1_024 * 1_024 + 1)
        let entry = SecureShelfEntry(id: UUID(), name: "fixture.bin", kind: .file, byteCount: content.count, createdAt: Date())
        try storage.save(.init(entry: entry, content: content), key: key)
        let original = try Data(contentsOf: storage.url(entry.id))
        let listing = try storage.listing(key: key)
        XCTAssertEqual(listing.entries, [entry])
        XCTAssertTrue(listing.issues.isEmpty)
        XCTAssertEqual(try storage.read(id: entry.id, key: key).content, content)
        XCTAssertEqual(try Data(contentsOf: storage.url(entry.id)), original)
        XCTAssertNil(original.range(of: Data(entry.name.utf8)))
    }
}
