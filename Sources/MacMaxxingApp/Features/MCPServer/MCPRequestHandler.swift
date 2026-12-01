// l10n:machine-file — protocol messages and tool descriptions are read by AI clients and stay in English.
import Foundation
import MacMaxxingCore

// Implements the Model Context Protocol over the Streamable HTTP transport, JSON responses only.
//
// Revisions (verified against modelcontextprotocol.io on 2026-11-05):
//  - 2026-07-28 (current): stateless; every request carries `_meta` protocol fields and the
//    `MCP-Protocol-Version`, `Mcp-Method` and `Mcp-Name` headers; `server/discover`; results carry
//    `resultType`; no GET stream and no sessions.
//  - 2025-11-25, 2025-06-18, 2025-03-26 (and 2024-11-05 payloads): `initialize` handshake. A server MAY
//    assign `MCP-Session-Id`; this one does not (it is stateless), and it ignores an incoming one, which
//    the 2026-07-28 revision explicitly recommends. `GET` answers 405, which both revisions allow.
//  - structuredContent / outputSchema are only emitted for 2025-06-18 and later.
// Security (all revisions): Origin validation (403), loopback-only binding, bearer token (401).

struct MCPRequestLogEntry: Identifiable, Equatable, Sendable {
    let id = UUID()
    var date: Date
    /// nil for requests rejected before a tool was named.
    var tool: String?
    var allowed: Bool
    var note: String
}

/// Thread-safe values the network queue needs while the UI changes them.
final class MCPSharedState: @unchecked Sendable {
    private let lock = NSLock()
    private var storedToken: String
    private var storedPermissions: MCPPermissions
    private let logSink: @Sendable (MCPRequestLogEntry) -> Void

    init(token: String, permissions: MCPPermissions = MCPPermissions(),
         log: @escaping @Sendable (MCPRequestLogEntry) -> Void = { _ in }) {
        storedToken = token
        storedPermissions = permissions
        logSink = log
    }

    var token: String {
        get { lock.lock(); defer { lock.unlock() }; return storedToken }
        set { lock.lock(); storedToken = newValue; lock.unlock() }
    }

    var permissions: MCPPermissions {
        get { lock.lock(); defer { lock.unlock() }; return storedPermissions }
        set { lock.lock(); storedPermissions = newValue; lock.unlock() }
    }

    func record(tool: String?, allowed: Bool, note: String, at date: Date = Date()) {
        logSink(MCPRequestLogEntry(date: date, tool: tool, allowed: allowed, note: note))
    }
}

struct MCPRequestHandler: Sendable {
    static let modernVersion = "2026-07-28"
    static let legacyVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
    static var allVersions: [String] { [modernVersion] + legacyVersions }
    static let metaVersionKey = "io.modelcontextprotocol/protocolVersion"
    static let metaCapabilitiesKey = "io.modelcontextprotocol/clientCapabilities"
    static let metaServerInfoKey = "io.modelcontextprotocol/serverInfo"

    enum Code {
        static let parseError = -32700
        static let invalidRequest = -32600
        static let methodNotFound = -32601
        static let invalidParams = -32602
        static let internalError = -32603
        static let headerMismatch = -32020
        static let unsupportedVersion = -32022
    }

    let state: MCPSharedState
    let executor: MCPToolExecutor
    var serverVersion: String = "1.0"

    private var serverInfo: JSONValue {
        .object(["name": .string("macmaxxing"), "title": .string("MacMaxxing"), "version": .string(serverVersion)])
    }

    private static let instructions = "Local MacMaxxing tools. Only the tool groups the user enabled are listed. Nothing leaves this Mac."

    // MARK: HTTP layer

    func handle(_ request: MCPHTTPRequest) async -> MCPHTTPResponse {
        guard request.path == "/mcp" else { return .empty(404) }

        // DNS-rebinding protection: the Host and Origin must both be loopback.
        if let host = request.header("host"), !MCPSecurity.isLoopbackHost(host) {
            state.record(tool: nil, allowed: false, note: "host")
            return Self.httpError(403, code: Code.invalidRequest, message: "Forbidden host")
        }
        if let origin = request.header("origin"), !MCPSecurity.isLoopbackOrigin(origin) {
            state.record(tool: nil, allowed: false, note: "origin")
            return Self.httpError(403, code: Code.invalidRequest, message: "Forbidden origin")
        }

        guard let presented = MCPSecurity.bearerToken(from: request.header("authorization")),
              MCPSecurity.constantTimeEqual(presented, state.token) else {
            state.record(tool: nil, allowed: false, note: "auth")
            return Self.httpError(401, code: Code.invalidRequest, message: "Unauthorized",
                                  extra: ["WWW-Authenticate": "Bearer realm=\"macmaxxing\""])
        }

        guard request.method == "POST" else {
            // GET (SSE stream), DELETE (session end) and everything else are not offered.
            return .empty(405, extra: ["Allow": "POST"])
        }
        return await handleMessage(request)
    }

    static func httpError(_ status: Int, code: Int, message: String, data: JSONValue? = nil,
                          id: JSONValue = .null, extra: [String: String] = [:]) -> MCPHTTPResponse {
        .json(status, errorEnvelope(id: id, code: code, message: message, data: data), extra: extra)
    }

    static func errorEnvelope(id: JSONValue, code: Int, message: String, data: JSONValue? = nil) -> JSONValue {
        var error: [String: JSONValue] = ["code": .number(Double(code)), "message": .string(message)]
        if let data { error["data"] = data }
        return .object(["jsonrpc": .string("2.0"), "id": id, "error": .object(error)])
    }

    // MARK: JSON-RPC layer

    private func handleMessage(_ request: MCPHTTPRequest) async -> MCPHTTPResponse {
        guard let parsed = JSONValue.decode(request.body) else {
            return Self.httpError(400, code: Code.parseError, message: "Parse error")
        }
        guard case .object(let message) = parsed else {
            return Self.httpError(400, code: Code.invalidRequest, message: "Batches are not supported; send one message per request")
        }
        guard message["jsonrpc"]?.stringValue == "2.0" else {
            return Self.httpError(400, code: Code.invalidRequest, message: "Invalid Request")
        }
        let id: JSONValue? = message["id"]
        if let id {
            switch id {
            case .string, .number: break
            default: return Self.httpError(400, code: Code.invalidRequest, message: "Invalid Request")
            }
        }
        guard let method = message["method"]?.stringValue else {
            // A JSON-RPC response (no method): nothing to do, accept it.
            if message["result"] != nil || message["error"] != nil { return .empty(202) }
            return Self.httpError(400, code: Code.invalidRequest, message: "Invalid Request", id: id ?? .null)
        }
        let params = message["params"]
        if let params, params.objectValue == nil {
            return Self.httpError(400, code: Code.invalidParams, message: "params must be an object", id: id ?? .null)
        }
        // Notifications: accepted without a body, whatever they are.
        guard let id else { return .empty(202) }

        let meta = params?["_meta"]
        let metaVersion = meta?[Self.metaVersionKey]
        let headerVersion = request.header("mcp-protocol-version")

        if let metaVersion {
            return await handleModern(request, id: id, method: method, params: params, metaVersion: metaVersion, headerVersion: headerVersion)
        }
        if headerVersion == Self.modernVersion {
            return Self.httpError(400, code: Code.invalidParams,
                                  message: "Missing required _meta fields (\(Self.metaVersionKey))", id: id)
        }
        return await handleLegacy(id: id, method: method, params: params, headerVersion: headerVersion)
    }

    // MARK: Modern (2026-07-28)

    private func handleModern(_ request: MCPHTTPRequest, id: JSONValue, method: String, params: JSONValue?,
                              metaVersion: JSONValue, headerVersion: String?) async -> MCPHTTPResponse {
        guard let requested = metaVersion.stringValue, requested == Self.modernVersion else {
            return Self.unsupportedVersion(id: id, requested: metaVersion.stringValue ?? "")
        }
        guard params?["_meta"]?[Self.metaCapabilitiesKey]?.objectValue != nil else {
            return Self.httpError(400, code: Code.invalidParams,
                                  message: "Missing required _meta field \(Self.metaCapabilitiesKey)", id: id)
        }
        guard let headerVersion, headerVersion == requested else {
            return Self.httpError(400, code: Code.headerMismatch,
                                  message: "Header mismatch: MCP-Protocol-Version does not match the request", id: id)
        }
        guard let methodHeader = request.header("mcp-method"), methodHeader == method else {
            return Self.httpError(400, code: Code.headerMismatch,
                                  message: "Header mismatch: Mcp-Method does not match the request", id: id)
        }
        if method == "tools/call" {
            let bodyName = params?["name"]?.stringValue
            guard let raw = request.header("mcp-name"), Self.decodeHeaderValue(raw) == bodyName, bodyName != nil else {
                return Self.httpError(400, code: Code.headerMismatch,
                                      message: "Header mismatch: Mcp-Name does not match the request", id: id)
            }
        }
        switch method {
        case "server/discover":
            return .json(200, success(id, withResultType: true, [
                "supportedVersions": .array(Self.allVersions.map { .string($0) }),
                "capabilities": Self.capabilities,
                "instructions": .string(Self.instructions),
            ]))
        case "ping":
            return .json(200, success(id, withResultType: true, [:]))
        case "tools/list":
            return .json(200, success(id, withResultType: true, ["tools": toolList(structured: true)]))
        case "tools/call":
            return await callTool(id: id, params: params, modern: true, structured: true)
        default:
            return Self.httpError(404, code: Code.methodNotFound, message: "Method not found: \(method)", id: id)
        }
    }

    private static func unsupportedVersion(id: JSONValue, requested: String) -> MCPHTTPResponse {
        httpError(400, code: Code.unsupportedVersion, message: "Unsupported protocol version",
                  data: .object(["supported": .array(allVersions.map { .string($0) }), "requested": .string(requested)]),
                  id: id)
    }

    /// `=?base64?…?=` values (used for non-ASCII names) are decoded before comparing with the body.
    static func decodeHeaderValue(_ raw: String) -> String? {
        if raw.hasPrefix("=?base64?"), raw.hasSuffix("?="), raw.count >= 11 {
            let inner = String(raw.dropFirst(9).dropLast(2))
            guard let data = Data(base64Encoded: inner) else { return nil }
            return String(data: data, encoding: .utf8)
        }
        return raw
    }

    // MARK: Legacy (2025-11-25 and earlier)

    private func handleLegacy(id: JSONValue, method: String, params: JSONValue?, headerVersion: String?) async -> MCPHTTPResponse {
        if let headerVersion, !Self.legacyVersions.contains(headerVersion) {
            return Self.httpError(400, code: Code.invalidParams, message: "Unsupported protocol version",
                                  data: .object(["supported": .array(Self.allVersions.map { .string($0) }), "requested": .string(headerVersion)]),
                                  id: id)
        }
        // Without the header a server SHOULD assume 2025-03-26 (no structured output).
        let version = headerVersion ?? "2025-03-26"
        let structured = version >= "2025-06-18"
        switch method {
        case "initialize":
            let requested = params?["protocolVersion"]?.stringValue
            guard let requested else {
                return .json(200, Self.errorEnvelope(id: id, code: Code.invalidParams, message: "protocolVersion is required"))
            }
            let negotiated = Self.legacyVersions.contains(requested) ? requested : Self.legacyVersions[0]
            return .json(200, success(id, withResultType: false, [
                "protocolVersion": .string(negotiated),
                "capabilities": Self.capabilities,
                "serverInfo": serverInfo,
                "instructions": .string(Self.instructions),
            ], includeServerMeta: false))
        case "ping":
            return .json(200, success(id, withResultType: false, [:], includeServerMeta: false))
        case "tools/list":
            return .json(200, success(id, withResultType: false, ["tools": toolList(structured: structured)], includeServerMeta: false))
        case "tools/call":
            return await callTool(id: id, params: params, modern: false, structured: structured)
        default:
            return .json(200, Self.errorEnvelope(id: id, code: Code.methodNotFound, message: "Method not found: \(method)"))
        }
    }

    // MARK: Shared method bodies

    private static let capabilities: JSONValue = .object(["tools": .object(["listChanged": .bool(false)])])

    private func success(_ id: JSONValue, withResultType: Bool, _ result: [String: JSONValue],
                         includeServerMeta: Bool = true) -> JSONValue {
        var result = result
        if withResultType { result["resultType"] = .string("complete") }
        if includeServerMeta { result["_meta"] = .object([Self.metaServerInfoKey: serverInfo]) }
        return .object(["jsonrpc": .string("2.0"), "id": id, "result": .object(result)])
    }

    private func toolList(structured: Bool) -> JSONValue {
        .array(MCPToolCatalog.visibleTools(for: state.permissions).map { $0.definition(includeOutputSchema: structured) })
    }

    private func callTool(id: JSONValue, params: JSONValue?, modern: Bool, structured: Bool) async -> MCPHTTPResponse {
        func protocolError(_ code: Int, _ message: String) -> MCPHTTPResponse {
            .json(modern ? 400 : 200, Self.errorEnvelope(id: id, code: code, message: message))
        }
        guard let name = params?["name"]?.stringValue, !name.isEmpty else {
            return protocolError(Code.invalidParams, "name is required")
        }
        let arguments = params?["arguments"]
        if let arguments, arguments != .null, arguments.objectValue == nil {
            return protocolError(Code.invalidParams, "arguments must be an object")
        }
        let permissions = state.permissions
        let outcome = await executor.call(name: name, arguments: arguments, permissions: permissions)
        let result: MCPToolResult
        switch outcome {
        case .unknownTool:
            state.record(tool: name, allowed: false, note: "unknown")
            return protocolError(Code.invalidParams, "Unknown tool: \(name)")
        case .denied(let denied):
            state.record(tool: name, allowed: false, note: "permission")
            result = denied
        case .invalidArguments(let message):
            state.record(tool: name, allowed: true, note: "invalid")
            result = .failure(message)
        case .result(let value):
            state.record(tool: name, allowed: true, note: value.isError ? "error" : "ok")
            result = value
        }
        var body: [String: JSONValue] = [
            "content": .array([.object(["type": .string("text"), "text": .string(result.text)])]),
            "isError": .bool(result.isError),
        ]
        if structured, !result.isError, let value = result.structured { body["structuredContent"] = value }
        return .json(200, success(id, withResultType: modern, body, includeServerMeta: modern))
    }
}
