import Foundation
import MacMaxxingCore

/// Minimal HTTP/1.1 plumbing for the local MCP server: an incremental request parser, a response
/// serializer and the small security helpers (loopback checks, constant-time comparison).

extension JSONValue {
    var jsonData: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    static func decode(_ data: Data) -> JSONValue? {
        try? JSONDecoder().decode(JSONValue.self, from: data)
    }

    var intValue: Int? {
        guard case .number(let value) = self, value == value.rounded(), abs(value) < 1e15 else { return nil }
        return Int(value)
    }

    var objectValue: [String: JSONValue]? {
        guard case .object(let value) = self else { return nil }
        return value
    }
}

struct MCPHTTPRequest: Equatable, Sendable {
    var method: String
    var target: String
    /// Header names are lowercased.
    var headers: [String: String]
    var body: Data

    var path: String {
        target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? target
    }

    func header(_ name: String) -> String? { headers[name.lowercased()] }
}

struct MCPHTTPResponse: Equatable, Sendable {
    var status: Int
    var headers: [String: String] = [:]
    var body: Data = Data()

    static func json(_ status: Int, _ value: JSONValue, extra: [String: String] = [:]) -> MCPHTTPResponse {
        MCPHTTPResponse(status: status,
                        headers: ["Content-Type": "application/json"].merging(extra) { $1 },
                        body: value.jsonData)
    }

    static func empty(_ status: Int, extra: [String: String] = [:]) -> MCPHTTPResponse {
        MCPHTTPResponse(status: status, headers: extra, body: Data())
    }

    static func reasonPhrase(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 202: return "Accepted"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 408: return "Request Timeout"
        case 411: return "Length Required"
        case 413: return "Content Too Large"
        case 431: return "Request Header Fields Too Large"
        case 501: return "Not Implemented"
        case 503: return "Service Unavailable"
        default: return "Status"
        }
    }

    /// Always `Connection: close`: one request per connection keeps the server trivially safe.
    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reasonPhrase(status))\r\n"
        var merged = headers
        merged["Content-Length"] = String(body.count)
        merged["Connection"] = "close"
        merged["Cache-Control"] = "no-store"
        for key in merged.keys.sorted() { head += "\(key): \(merged[key] ?? "")\r\n" }
        head += "\r\n"
        return Data(head.utf8) + body
    }
}

enum MCPHTTPParseError: Error, Equatable {
    case badRequest
    case methodNotAllowed
    case lengthRequired
    case bodyTooLarge
    case headersTooLarge
    case unsupportedEncoding

    var status: Int {
        switch self {
        case .badRequest: return 400
        case .methodNotAllowed: return 405
        case .lengthRequired: return 411
        case .bodyTooLarge: return 413
        case .headersTooLarge: return 431
        case .unsupportedEncoding: return 501
        }
    }
}

enum MCPHTTPParseResult: Equatable {
    case needMore
    case request(MCPHTTPRequest)
    case failure(MCPHTTPParseError)
}

/// Feeds on arbitrary packet splits. Not reusable after a result other than `.needMore`.
struct MCPHTTPRequestParser {
    static let maxHeaderBytes = 16 * 1024
    static let maxBodyBytes = 1024 * 1024
    static let allowedMethods: Set<String> = ["GET", "POST", "DELETE", "OPTIONS", "HEAD", "PUT", "PATCH"]

    private struct Head {
        var method: String
        var target: String
        var headers: [String: String]
        var bodyLength: Int
        var bodyStart = 0
    }

    private var buffer = Data()
    private var head: Head?
    private var wantsContinue = false
    private var continueSent = false

    /// True once when the client sent `Expect: 100-continue` and the body is still missing.
    mutating func takeContinueRequest() -> Bool {
        if wantsContinue && !continueSent { continueSent = true; return true }
        return false
    }

    mutating func feed(_ data: Data) -> MCPHTTPParseResult {
        buffer.append(data)
        if head == nil {
            guard let range = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                return buffer.count > Self.maxHeaderBytes ? .failure(.headersTooLarge) : .needMore
            }
            if range.lowerBound > Self.maxHeaderBytes { return .failure(.headersTooLarge) }
            switch Self.parseHead(buffer.subdata(in: 0..<range.lowerBound)) {
            case .failure(let error): return .failure(error)
            case .success(var parsed):
                parsed.bodyStart = range.upperBound
                head = parsed
            }
        }
        guard let head else { return .needMore }
        let available = buffer.count - head.bodyStart
        if available < head.bodyLength {
            if head.headers["expect"]?.lowercased() == "100-continue" { wantsContinue = true }
            return .needMore
        }
        let body = buffer.subdata(in: head.bodyStart..<(head.bodyStart + head.bodyLength))
        return .request(MCPHTTPRequest(method: head.method, target: head.target, headers: head.headers, body: body))
    }

    private static func parseHead(_ data: Data) -> Result<Head, MCPHTTPParseError> {
        guard let text = String(data: data, encoding: .utf8) else { return .failure(.badRequest) }
        let lines = text.components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return .failure(.badRequest) }
        let method = start[0]
        guard allowedMethods.contains(method) else { return .failure(.methodNotAllowed) }
        let target = start[1]
        guard target.hasPrefix("/") else { return .failure(.badRequest) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return .failure(.badRequest) }
            let name = line[..<colon].lowercased()
            if name.contains(" ") || name.contains("\t") { return .failure(.badRequest) }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if let existing = headers[name], name == "content-length", existing != value { return .failure(.badRequest) }
            headers[name] = value
        }
        if headers["transfer-encoding"] != nil { return .failure(.unsupportedEncoding) }
        var length = 0
        if let raw = headers["content-length"] {
            guard !raw.isEmpty, raw.allSatisfy({ $0 >= "0" && $0 <= "9" }), let value = Int(raw) else {
                return .failure(.badRequest)
            }
            if value > maxBodyBytes { return .failure(.bodyTooLarge) }
            length = value
        } else if method == "POST" || method == "PUT" || method == "PATCH" {
            return .failure(.lengthRequired)
        }
        return .success(Head(method: method, target: target, headers: headers, bodyLength: length))
    }
}

/// Security helpers shared by the router and the tests.
enum MCPSecurity {
    /// Compares in time independent of where the inputs differ (lengths are not secret).
    static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        var diff = UInt8(truncatingIfNeeded: a.count ^ b.count)
        let longest = max(a.count, b.count)
        for index in 0..<longest {
            let x: UInt8 = index < a.count ? a[index] : 0
            let y: UInt8 = index < b.count ? b[index] : 0
            diff |= x ^ y
        }
        return diff == 0
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        constantTimeEqual(Data(a.utf8), Data(b.utf8))
    }

    private static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1", "[::1]"]

    /// True when a `Host` header (optionally with port) names this machine's loopback interface.
    static func isLoopbackHost(_ hostHeader: String) -> Bool {
        var host = hostHeader.lowercased()
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]") else { return false }
            host = String(host[host.startIndex...close])
        } else if let colon = host.lastIndex(of: ":"), host.firstIndex(of: ":") == colon {
            host = String(host[..<colon])
        }
        return loopbackHosts.contains(host)
    }

    /// `Origin` is valid only when it is an http(s) origin on a loopback host. `null` is rejected.
    static func isLoopbackOrigin(_ origin: String) -> Bool {
        guard let components = URLComponents(string: origin),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host?.lowercased() else { return false }
        return loopbackHosts.contains(host) || loopbackHosts.contains("[\(host)]")
    }

    static func bearerToken(from authorization: String?) -> String? {
        guard let authorization else { return nil }
        let parts = authorization.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard parts.count == 2, parts[0].lowercased() == "bearer" else { return nil }
        return parts[1].trimmingCharacters(in: .whitespaces)
    }
}
