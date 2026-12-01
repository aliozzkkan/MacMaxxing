import Foundation
@testable import MacMaxxingApp
import XCTest

final class SecureShelfRecordCodecTests: XCTestCase {
    func testChunkedWriterRemainsReadableByPreviousReleaseDecoder() throws {
        for count in [0, 1, 2, 3, 49_151, 49_152, 49_153, 1_048_577] {
            let content = Data((0..<count).map { UInt8(truncatingIfNeeded: $0) })
            let entry = SecureShelfEntry(id: UUID(), name: "quote\"/ Türkçe 🙂", kind: .file,
                                         byteCount: count, createdAt: Date(timeIntervalSince1970: 3))
            let bytes = try SecureShelfRecordCodec.encode(.init(entry: entry, content: content))
            let old = try JSONDecoder().decode(SecureShelfStorage.Record.self, from: bytes)
            XCTAssertEqual(old.entry, entry)
            XCTAssertEqual(old.content, content)
            let current = try SecureShelfRecordCodec.decode(bytes, includeContent: true)
            XCTAssertEqual(current.content, content)
            let summary = try SecureShelfRecordCodec.decode(bytes, includeContent: false)
            XCTAssertEqual(summary.entry, entry)
            XCTAssertTrue(summary.content.isEmpty)
        }
    }

    func testFastMetadataValidationMatchesFoundationBase64Semantics() throws {
        let values = ["", "AA==", "/w==", "//8=", "////", "AB==", "AAF=", "A===", "====",
                      "AA=", "A", "AA==AA==", "A A=", "AA\\nAA", "\\/w==", "\\u002fw=="]
        for value in values {
            let jsonContent = Data(("\"" + value + "\"").utf8)
            struct Content: Decodable { let content: Data }
            let original = try? JSONDecoder().decode(Content.self, from: Data(("{\"content\":\"" + value + "\"}").utf8)).content
            let entry = SecureShelfEntry(id: UUID(), name: "fixture", kind: .file,
                                         byteCount: original?.count ?? 1, createdAt: Date())
            let entryBytes = try JSONEncoder().encode(entry)
            for contentFirst in [false, true] {
                var json = Data("{ ".utf8)
                if contentFirst {
                    json.append(Data("\"content\": ".utf8)); json.append(jsonContent)
                    json.append(Data(", \"entry\": ".utf8)); json.append(entryBytes)
                } else {
                    json.append(Data("\"entry\": ".utf8)); json.append(entryBytes)
                    json.append(Data(", \"content\": ".utf8)); json.append(jsonContent)
                }
                json.append(Data(" }\n".utf8))
                let decoded = try? SecureShelfRecordCodec.decode(json, includeContent: true)
                XCTAssertEqual(decoded?.content, original, "base64: \(value), contentFirst: \(contentFirst)")
                XCTAssertEqual((try? SecureShelfRecordCodec.decode(json, includeContent: false))?.entry,
                               original == nil ? nil : entry)
            }
        }
    }
}
