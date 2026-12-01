import Foundation

/// Keeps the v1 JSON format readable by older releases. The common two-field
/// record avoids JSONDecoder's large base64 String; unusual legacy JSON retains
/// the original decoder and its duplicate-key/escape semantics.
enum SecureShelfRecordCodec {
    static func encode(_ record: SecureShelfStorage.Record) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let entry = try encoder.encode(record.entry)
        var output = Data()
        output.reserveCapacity(entry.count + ((record.content.count + 2) / 3) * 4 + 32)
        output.append(Data("{\"entry\":".utf8))
        output.append(entry)
        output.append(Data(",\"content\":\"".utf8))
        // Multiples of three produce no padding between chunks.
        for offset in stride(from: 0, to: record.content.count, by: 49_152) {
            try Task.checkCancellation()
            output.append(record.content[offset..<min(offset + 49_152, record.content.count)].base64EncodedData())
        }
        output.append(Data("\"}".utf8))
        return output
    }

    static func decode(_ data: Data, includeContent: Bool) throws -> SecureShelfStorage.Record {
        try data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            if let ranges = fields(bytes), ranges.entry.count <= 1_024 * 1_024,
               let count = try SecureShelfBase64.decodedCount(UnsafeBufferPointer(rebasing: bytes[ranges.content])) {
                let entry = try JSONDecoder().decode(SecureShelfEntry.self, from: Data(bytes[ranges.entry]))
                guard entry.byteCount == count else { throw SecureShelfError.invalidData }
                try validate(entry)
                let content = includeContent
                    ? try SecureShelfBase64.decode(UnsafeBufferPointer(rebasing: bytes[ranges.content]), count: count)
                    : Data()
                return .init(entry: entry, content: content)
            }
            let record = try JSONDecoder().decode(SecureShelfStorage.Record.self, from: data)
            guard record.entry.byteCount == record.content.count else { throw SecureShelfError.invalidData }
            try validate(record.entry)
            return includeContent ? record : .init(entry: record.entry, content: Data())
        }
    }

    private static func validate(_ entry: SecureShelfEntry) throws {
        guard entry.byteCount >= 0, entry.byteCount <= SecureShelfStorage.maximumFileBytes,
              entry.kind != .note || entry.byteCount <= 1_024 * 1_024 else { throw SecureShelfError.tooLarge }
    }

    private static func fields(_ bytes: UnsafeBufferPointer<UInt8>) -> (entry: Range<Int>, content: Range<Int>)? {
        var cursor = Cursor(bytes: bytes)
        guard cursor.consume(123) else { return nil }
        var entry: Range<Int>?
        var content: Range<Int>?
        for field in 0..<2 {
            guard let keyRange = cursor.string(), keyRange.count <= 32,
                  let key = try? JSONDecoder().decode(String.self, from: Data(bytes[keyRange])),
                  cursor.consume(58) else { return nil }
            if key == "entry", entry == nil {
                entry = cursor.object()
                guard entry != nil else { return nil }
            } else if key == "content", content == nil {
                guard let value = cursor.string() else { return nil }
                content = (value.lowerBound + 1)..<(value.upperBound - 1)
            } else { return nil }
            guard cursor.consume(field == 0 ? 44 : 125) else { return nil }
        }
        cursor.whitespace()
        guard cursor.index == bytes.count, let entry, let content else { return nil }
        return (entry, content)
    }

    private struct Cursor {
        let bytes: UnsafeBufferPointer<UInt8>
        var index = 0
        mutating func whitespace() {
            while index < bytes.count, [UInt8(32), 9, 10, 13].contains(bytes[index]) { index += 1 }
        }
        mutating func consume(_ byte: UInt8) -> Bool {
            whitespace()
            guard index < bytes.count, bytes[index] == byte else { return false }
            index += 1
            return true
        }
        mutating func string() -> Range<Int>? {
            whitespace()
            let start = index
            guard consume(34) else { return nil }
            while index < bytes.count {
                let byte = bytes[index]
                index += 1
                if byte == 34 { return start..<index }
                if byte == 92 { index += 1 }
            }
            return nil
        }
        mutating func object() -> Range<Int>? {
            whitespace()
            let start = index
            guard consume(123) else { return nil }
            var depth = 1
            while index < bytes.count {
                let byte = bytes[index]
                if byte == 34 {
                    guard string() != nil else { return nil }
                    continue
                }
                index += 1
                if byte == 123 { depth += 1 }
                if byte == 125 { depth -= 1 }
                if depth == 0 { return start..<index }
            }
            return nil
        }
    }
}
