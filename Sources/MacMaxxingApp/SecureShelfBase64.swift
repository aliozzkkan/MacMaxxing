import Foundation

/// Inspect the encrypted JSON's base64 bytes without allocating a large String
/// or decoded file just to list its name. Legacy escaped slashes are accepted.
enum SecureShelfBase64 {
    static func decodedCount(_ bytes: UnsafeBufferPointer<UInt8>) throws -> Int? {
        var symbols = 0
        var padding = 0
        var index = 0
        while index < bytes.count {
            if index % 65_536 == 0 { try Task.checkCancellation() }
            var byte = bytes[index]
            if byte == 92 {
                index += 1
                guard index < bytes.count, bytes[index] == 47 else { return nil }
                byte = 47
            }
            if byte == 61 {
                padding += 1
                guard padding <= 2 else { return nil }
            } else {
                guard padding == 0, value(byte) != nil else { return nil }
            }
            symbols += 1
            index += 1
        }
        guard symbols % 4 == 0, symbols > 0 || padding == 0 else { return nil }
        return symbols / 4 * 3 - padding
    }

    static func decode(_ bytes: UnsafeBufferPointer<UInt8>, count: Int) throws -> Data {
        var output = Data(count: count)
        try output.withUnsafeMutableBytes { (destination: UnsafeMutableRawBufferPointer) in
            var accumulator: UInt32 = 0
            var bits = 0
            var written = 0
            var index = 0
            while index < bytes.count {
                if index % 65_536 == 0 { try Task.checkCancellation() }
                let byte = bytes[index]
                index += 1
                if byte == 92 { continue }
                if byte == 61 { break }
                guard let symbol = value(byte) else { throw SecureShelfError.invalidData }
                accumulator = (accumulator << 6) | UInt32(symbol)
                bits += 6
                if bits >= 8 {
                    bits -= 8
                    guard written < count else { throw SecureShelfError.invalidData }
                    destination[written] = UInt8(truncatingIfNeeded: accumulator >> bits)
                    written += 1
                }
            }
            guard written == count else { throw SecureShelfError.invalidData }
        }
        return output
    }

    private static func value(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 65...90: byte - 65
        case 97...122: byte - 97 + 26
        case 48...57: byte - 48 + 52
        case 43: 62
        case 47: 63
        default: nil
        }
    }
}
