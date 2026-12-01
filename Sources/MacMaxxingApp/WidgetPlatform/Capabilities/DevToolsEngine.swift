import AppKit
import CoreImage
import CryptoKit
import Foundation

/// The pure functions behind `dev.tools`: no I/O, no network, no state. Every input is capped at
/// 256 KiB by the caller (`DevToolsCapability`), every failure is a short code the widget script
/// maps to a localized message.
enum DevTools {
    static let maximumInputBytes = 256 * 1024
    static let maximumQRBytes = 1_500

    /// A failure with a stable code (`invalidBase64`, `invalidJSON`, …) and, for JSON, a position.
    struct Failure: Error, Equatable {
        let code: String
        var line: Int?
        var column: Int?
    }

    // MARK: Base64

    static func base64Encode(_ input: String, urlSafe: Bool) -> String {
        let encoded = Data(input.utf8).base64EncodedString()
        guard urlSafe else { return encoded }
        return encoded.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Accepts the standard and URL-safe alphabets, with or without padding and with line breaks.
    static func base64Decode(_ input: String) throws -> String {
        let data = try base64Data(input)
        guard let text = String(data: data, encoding: .utf8) else { throw Failure(code: "notText") }
        return text
    }

    static func base64Data(_ input: String) throws -> Data {
        var cleaned = input.filter { !$0.isWhitespace }
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard !cleaned.isEmpty else { return Data() }
        while cleaned.count % 4 != 0 { cleaned.append("=") }
        guard let data = Data(base64Encoded: cleaned) else { throw Failure(code: "invalidBase64") }
        return data
    }

    // MARK: JSON

    /// Validates `input` and re-emits it pretty-printed (two spaces) or minified. Key order and the
    /// written form of numbers and strings are kept as typed. A syntax error carries its position.
    static func jsonFormat(_ input: String, minify: Bool) throws -> String {
        var parser = JSONParser(Array(input.unicodeScalars))
        let node = try parser.parseDocument()
        var output = ""
        node.write(into: &output, minify: minify, depth: 0)
        return output
    }

    private indirect enum JSONNode {
        case object([(key: String, value: JSONNode)])
        case array([JSONNode])
        case scalar(String)

        func write(into output: inout String, minify: Bool, depth: Int) {
            switch self {
            case .scalar(let raw):
                output += raw
            case .array(let items):
                if items.isEmpty { output += "[]"; return }
                output += "["
                for (index, item) in items.enumerated() {
                    if index > 0 { output += "," }
                    if !minify { output += "\n" + String(repeating: "  ", count: depth + 1) }
                    item.write(into: &output, minify: minify, depth: depth + 1)
                }
                if !minify { output += "\n" + String(repeating: "  ", count: depth) }
                output += "]"
            case .object(let members):
                if members.isEmpty { output += "{}"; return }
                output += "{"
                for (index, member) in members.enumerated() {
                    if index > 0 { output += "," }
                    if !minify { output += "\n" + String(repeating: "  ", count: depth + 1) }
                    output += member.key + (minify ? ":" : ": ")
                    member.value.write(into: &output, minify: minify, depth: depth + 1)
                }
                if !minify { output += "\n" + String(repeating: "  ", count: depth) }
                output += "}"
            }
        }
    }

    private struct JSONParser {
        let scalars: [Unicode.Scalar]
        var position = 0
        static let maximumDepth = 256

        init(_ scalars: [Unicode.Scalar]) {
            self.scalars = scalars
            if scalars.first == "\u{FEFF}" { position = 1 }
        }

        mutating func parseDocument() throws -> JSONNode {
            skipWhitespace()
            guard position < scalars.count else { throw error(at: position) }
            let node = try parseValue(depth: 0)
            skipWhitespace()
            if position < scalars.count { throw error(at: position) }
            return node
        }

        func error(at offset: Int) -> Failure {
            var line = 1
            var column = 1
            for scalar in scalars.prefix(min(offset, scalars.count)) {
                if scalar == "\n" { line += 1; column = 1 } else { column += 1 }
            }
            return Failure(code: "invalidJSON", line: line, column: column)
        }

        mutating func skipWhitespace() {
            while position < scalars.count, [" ", "\t", "\n", "\r"].contains(scalars[position]) { position += 1 }
        }

        mutating func parseValue(depth: Int) throws -> JSONNode {
            guard depth <= Self.maximumDepth, position < scalars.count else { throw error(at: position) }
            switch scalars[position] {
            case "{": return try parseObject(depth: depth)
            case "[": return try parseArray(depth: depth)
            case "\"": return .scalar(try parseString())
            case "t": return try parseLiteral("true")
            case "f": return try parseLiteral("false")
            case "n": return try parseLiteral("null")
            default: return try parseNumber()
            }
        }

        mutating func parseLiteral(_ word: String) throws -> JSONNode {
            for expected in word.unicodeScalars {
                guard position < scalars.count, scalars[position] == expected else { throw error(at: position) }
                position += 1
            }
            return .scalar(word)
        }

        mutating func parseNumber() throws -> JSONNode {
            let start = position
            func digits() -> Int {
                var count = 0
                while position < scalars.count, ("0"..."9").contains(scalars[position]) { position += 1; count += 1 }
                return count
            }
            if position < scalars.count, scalars[position] == "-" { position += 1 }
            guard position < scalars.count else { throw error(at: position) }
            if scalars[position] == "0" {
                position += 1
            } else if digits() == 0 {
                throw error(at: position)
            }
            if position < scalars.count, scalars[position] == "." {
                position += 1
                guard digits() > 0 else { throw error(at: position) }
            }
            if position < scalars.count, scalars[position] == "e" || scalars[position] == "E" {
                position += 1
                if position < scalars.count, scalars[position] == "+" || scalars[position] == "-" { position += 1 }
                guard digits() > 0 else { throw error(at: position) }
            }
            var raw = String.UnicodeScalarView()
            raw.append(contentsOf: scalars[start..<position])
            return .scalar(String(raw))
        }

        /// The string exactly as written, quotes included.
        mutating func parseString() throws -> String {
            var raw = String.UnicodeScalarView()
            raw.append(scalars[position])
            position += 1
            while position < scalars.count {
                let scalar = scalars[position]
                if scalar == "\"" {
                    raw.append(scalar)
                    position += 1
                    return String(raw)
                }
                if scalar.value < 0x20 { throw error(at: position) }
                raw.append(scalar)
                position += 1
                if scalar == "\\" {
                    guard position < scalars.count else { throw error(at: position) }
                    let escape = scalars[position]
                    guard "\"\\/bfnrtu".unicodeScalars.contains(escape) else { throw error(at: position) }
                    raw.append(escape)
                    position += 1
                    if escape == "u" {
                        for _ in 0..<4 {
                            guard position < scalars.count, scalars[position].properties.isASCIIHexDigit else { throw error(at: position) }
                            raw.append(scalars[position])
                            position += 1
                        }
                    }
                }
            }
            throw error(at: position)
        }

        mutating func parseArray(depth: Int) throws -> JSONNode {
            position += 1
            var items: [JSONNode] = []
            skipWhitespace()
            if position < scalars.count, scalars[position] == "]" { position += 1; return .array(items) }
            while true {
                skipWhitespace()
                items.append(try parseValue(depth: depth + 1))
                skipWhitespace()
                guard position < scalars.count else { throw error(at: position) }
                if scalars[position] == "," { position += 1; continue }
                if scalars[position] == "]" { position += 1; return .array(items) }
                throw error(at: position)
            }
        }

        mutating func parseObject(depth: Int) throws -> JSONNode {
            position += 1
            var members: [(key: String, value: JSONNode)] = []
            skipWhitespace()
            if position < scalars.count, scalars[position] == "}" { position += 1; return .object(members) }
            while true {
                skipWhitespace()
                guard position < scalars.count, scalars[position] == "\"" else { throw error(at: position) }
                let key = try parseString()
                skipWhitespace()
                guard position < scalars.count, scalars[position] == ":" else { throw error(at: position) }
                position += 1
                skipWhitespace()
                members.append((key, try parseValue(depth: depth + 1)))
                skipWhitespace()
                guard position < scalars.count else { throw error(at: position) }
                if scalars[position] == "," { position += 1; continue }
                if scalars[position] == "}" { position += 1; return .object(members) }
                throw error(at: position)
            }
        }
    }

    // MARK: Hash

    static let hashAlgorithms = ["md5", "sha1", "sha256", "sha512"]

    /// Lowercase hex digest of the UTF-8 bytes of `input`. MD5 and SHA-1 are offered for checksums
    /// and compatibility only.
    static func hash(_ input: String, algorithm: String) throws -> String {
        let data = Data(input.utf8)
        func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
            digest.map { String(format: "%02x", $0) }.joined()
        }
        switch algorithm.lowercased().replacingOccurrences(of: "-", with: "") {
        case "md5": return hex(Insecure.MD5.hash(data: data))
        case "sha1": return hex(Insecure.SHA1.hash(data: data))
        case "sha256": return hex(SHA256.hash(data: data))
        case "sha512": return hex(SHA512.hash(data: data))
        default: throw Failure(code: "unknownAlgorithm")
        }
    }

    // MARK: JWT

    struct JWTResult: Equatable {
        var header: String
        var payload: String
        /// `exp`, `iat` and `nbf` claims as ISO 8601 (UTC) text, in that order, when they are numbers.
        var times: [(name: String, iso: String)]
        /// `nil` when there is no `exp` claim.
        var expired: Bool?

        static func == (lhs: JWTResult, rhs: JWTResult) -> Bool {
            lhs.header == rhs.header && lhs.payload == rhs.payload && lhs.expired == rhs.expired
                && lhs.times.map(\.name) == rhs.times.map(\.name) && lhs.times.map(\.iso) == rhs.times.map(\.iso)
        }
    }

    /// Decodes the header and payload of a JSON Web Token. The signature is NOT verified.
    static func jwtDecode(_ token: String, now: Date = Date()) throws -> JWTResult {
        let parts = token.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty else { throw Failure(code: "invalidJWT") }
        func section(_ part: Substring) throws -> (text: String, object: [String: Any]) {
            guard let data = try? base64Data(String(part)), let text = String(data: data, encoding: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let pretty = try? jsonFormat(text, minify: false) else { throw Failure(code: "invalidJWT") }
            return (pretty, object)
        }
        let header = try section(parts[0])
        let payload = try section(parts[1])
        var times: [(String, String)] = []
        var expired: Bool?
        for name in ["exp", "iat", "nbf"] {
            guard let seconds = (payload.object[name] as? NSNumber)?.doubleValue, seconds.isFinite, abs(seconds) < 1e12 else { continue }
            times.append((name, iso(Date(timeIntervalSince1970: seconds), timeZone: TimeZone(identifier: "UTC") ?? .current)))
            if name == "exp" { expired = Date(timeIntervalSince1970: seconds) <= now }
        }
        return JWTResult(header: header.text, payload: payload.text, times: times, expired: expired)
    }

    // MARK: URL

    private static let urlUnreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func urlEncode(_ input: String) -> String {
        input.addingPercentEncoding(withAllowedCharacters: urlUnreserved) ?? input
    }

    static func urlDecode(_ input: String) throws -> String {
        guard let decoded = input.removingPercentEncoding else { throw Failure(code: "invalidURL") }
        return decoded
    }

    // MARK: UUID

    static func uuid(uppercase: Bool = false) -> String {
        let text = UUID().uuidString
        return uppercase ? text : text.lowercased()
    }

    // MARK: Timestamp

    struct TimestampResult: Equatable {
        /// True when the input was an epoch number and the result is a date.
        var fromEpoch: Bool
        var epochSeconds: Int64
        var epochMilliseconds: Int64
        var utc: String
        var local: String
    }

    /// An epoch number (seconds; 12+ digits are milliseconds) becomes a date, an ISO 8601 date (or
    /// `yyyy-MM-dd HH:mm:ss`, taken as local time) becomes an epoch. Empty input means "now".
    static func timestamp(_ input: String, now: Date = Date(), timeZone: TimeZone = .current) throws -> TimestampResult {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let date: Date
        var fromEpoch = true
        if text.isEmpty {
            date = now
        } else if let number = Double(text), number.isFinite {
            let seconds = abs(number) >= 1e11 ? number / 1000 : number
            guard abs(seconds) < 1e11 else { throw Failure(code: "invalidTime") }
            date = Date(timeIntervalSince1970: seconds)
        } else if let parsed = parseDate(text, timeZone: timeZone) {
            date = parsed
            fromEpoch = false
        } else {
            throw Failure(code: "invalidTime")
        }
        let seconds = date.timeIntervalSince1970
        return TimestampResult(
            fromEpoch: fromEpoch,
            epochSeconds: Int64(seconds.rounded(.down)),
            epochMilliseconds: Int64((seconds * 1000).rounded(.down)),
            utc: iso(date, timeZone: TimeZone(identifier: "UTC") ?? timeZone),
            local: iso(date, timeZone: timeZone)
        )
    }

    static func iso(_ date: Date, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private static func parseDate(_ text: String, timeZone: TimeZone) -> Date? {
        for options in [ISO8601DateFormatter.Options.withInternetDateTime,
                        [.withInternetDateTime, .withFractionalSeconds]] {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: text) { return date }
        }
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = timeZone
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date }
        }
        return nil
    }

    // MARK: Case

    struct CaseResult: Equatable {
        var camel: String
        var snake: String
        var kebab: String
    }

    /// Converts every line to camelCase, snake_case and kebab-case. Words split at spaces,
    /// underscores, hyphens, dots and lower-to-upper changes ("parseHTTPResponse" → parse, http, response).
    static func caseConvert(_ input: String) -> CaseResult {
        var camel: [String] = []
        var snake: [String] = []
        var kebab: [String] = []
        for line in input.split(separator: "\n", omittingEmptySubsequences: false) {
            let words = words(in: String(line))
            camel.append(words.enumerated().map { $0.offset == 0 ? $0.element : $0.element.capitalized }.joined())
            snake.append(words.joined(separator: "_"))
            kebab.append(words.joined(separator: "-"))
        }
        return CaseResult(camel: camel.joined(separator: "\n"), snake: snake.joined(separator: "\n"), kebab: kebab.joined(separator: "\n"))
    }

    static func words(in line: String) -> [String] {
        var words: [String] = []
        var current = ""
        let characters = Array(line)
        for (index, character) in characters.enumerated() {
            guard character.isLetter || character.isNumber else {
                if !current.isEmpty { words.append(current); current = "" }
                continue
            }
            if !current.isEmpty, character.isUppercase {
                let previous = characters[index - 1]
                let nextIsLower = index + 1 < characters.count && characters[index + 1].isLowercase
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLower) {
                    words.append(current)
                    current = ""
                }
            }
            current.append(character)
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.lowercased() }
    }

    // MARK: QR

    /// A PNG of the QR code for `text` (error correction M), black modules on white with a 4-module
    /// quiet zone, drawn with hard edges at 8 or more pixels per module.
    static func qrPNG(_ text: String) throws -> Data {
        let bytes = Data(text.utf8)
        guard !bytes.isEmpty else { throw Failure(code: "emptyInput") }
        guard bytes.count <= maximumQRBytes else { throw Failure(code: "qrTooLong") }
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { throw Failure(code: "qrFailed") }
        filter.setValue(bytes, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage else { throw Failure(code: "qrFailed") }
        let extent = image.extent.integral
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let modules = context.createCGImage(image, from: extent), modules.width > 0 else { throw Failure(code: "qrFailed") }
        let count = modules.width
        let quiet = 4
        let scale = max(8, 320 / (count + 2 * quiet))
        let side = (count + 2 * quiet) * scale
        guard let drawing = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { throw Failure(code: "qrFailed") }
        drawing.setFillColor(gray: 1, alpha: 1)
        drawing.fill(CGRect(x: 0, y: 0, width: side, height: side))
        drawing.interpolationQuality = .none
        drawing.draw(modules, in: CGRect(x: quiet * scale, y: quiet * scale, width: count * scale, height: count * scale))
        guard let output = drawing.makeImage() else { throw Failure(code: "qrFailed") }
        let representation = NSBitmapImageRep(cgImage: output)
        guard let png = representation.representation(using: .png, properties: [:]) else { throw Failure(code: "qrFailed") }
        return png
    }
}
