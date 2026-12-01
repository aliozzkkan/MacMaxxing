import Foundation
import MacMaxxingCore
import XCTest
@testable import MacMaxxingApp

private final class FakeMCPBackend: MCPToolBackend, @unchecked Sendable {
    private let lock = NSLock()
    var health = MCPSystemHealthReading(cpuPercent: 12, cpuDetail: "load 1.0", memoryPercent: 55, memoryDetail: "8 GB",
                                        diskPercent: 70, diskDetail: "100 GB free", thermalState: "nominal",
                                        uptimeSeconds: 7_200, battery: MCPBatteryReading(percent: 80, isCharging: true, onExternalPower: true))
    var shelf: [MCPShelfEntry] = [MCPShelfEntry(name: "a.txt", kind: "file", path: "/tmp/a.txt")]
    var clipboard: [MCPClipboardEntry] = []
    private(set) var shelfTexts: [String] = []
    private(set) var shelfFiles: [URL] = []
    private(set) var copied: [String] = []

    func systemHealth() async -> MCPSystemHealthReading { health }
    func shelfEntries() async -> [MCPShelfEntry] { shelf }
    func addTextToShelf(_ text: String) async { lock.withLock { shelfTexts.append(text) } }
    func addFileToShelf(_ url: URL) async { lock.withLock { shelfFiles.append(url) } }
    func recentClipboard(limit: Int) async -> [MCPClipboardEntry] { Array(clipboard.prefix(limit)) }
    func copyToClipboard(_ text: String) async { lock.withLock { copied.append(text) } }
}

private let token = "test-token-0123456789"

private func allPermissions() -> MCPPermissions { MCPPermissions(enabled: Set(MCPPermissionGroup.allCases)) }

private func makeHandler(_ backend: FakeMCPBackend = FakeMCPBackend(), permissions: MCPPermissions = allPermissions(),
                         log: @escaping @Sendable (MCPRequestLogEntry) -> Void = { _ in }) -> MCPRequestHandler {
    MCPRequestHandler(state: MCPSharedState(token: token, permissions: permissions, log: log),
                      executor: MCPToolExecutor(backend: backend))
}

private func post(_ body: String, headers: [String: String] = [:], bearer: String? = token) -> MCPHTTPRequest {
    var all = ["host": "127.0.0.1:1234", "content-type": "application/json"]
    if let bearer { all["authorization"] = "Bearer \(bearer)" }
    for (key, value) in headers { all[key.lowercased()] = value }
    return MCPHTTPRequest(method: "POST", target: "/mcp", headers: all, body: Data(body.utf8))
}

private func rpc(_ method: String, id: Int = 1, params: String = "{}") -> String {
    "{\"jsonrpc\":\"2.0\",\"id\":\(id),\"method\":\"\(method)\",\"params\":\(params)}"
}

private func json(_ response: MCPHTTPResponse) throws -> JSONValue {
    try XCTUnwrap(JSONValue.decode(response.body))
}

private let modernMeta = "\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":\"2026-07-28\",\"io.modelcontextprotocol/clientCapabilities\":{}}"

private func modernHeaders(_ method: String, name: String? = nil) -> [String: String] {
    var headers = ["MCP-Protocol-Version": "2026-07-28", "Mcp-Method": method]
    if let name { headers["Mcp-Name"] = name }
    return headers
}

// MARK: - HTTP parser

final class MCPServerHTTPParserTests: LocalizedTestCase {
    private func parse(_ chunks: [String]) -> MCPHTTPParseResult {
        var parser = MCPHTTPRequestParser()
        var result = MCPHTTPParseResult.needMore
        for chunk in chunks {
            result = parser.feed(Data(chunk.utf8))
            if result != .needMore { return result }
        }
        return result
    }

    func testParsesRequestSplitAcrossPackets() {
        let result = parse(["POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nConte", "nt-Length: 5\r\n\r\nhe", "llo"])
        guard case .request(let request) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.path, "/mcp")
        XCTAssertEqual(request.header("Content-Length"), "5")
        XCTAssertEqual(String(data: request.body, encoding: .utf8), "hello")
    }

    func testWaitsForTheBody() {
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n\r\nabc"]), .needMore)
    }

    func testRejectsOversizedBodyBeforeReadingIt() {
        let length = MCPHTTPRequestParser.maxBodyBytes + 1
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nContent-Length: \(length)\r\n\r\n"]), .failure(.bodyTooLarge))
    }

    func testAcceptsBodyExactlyAtTheLimit() {
        let length = MCPHTTPRequestParser.maxBodyBytes
        var parser = MCPHTTPRequestParser()
        _ = parser.feed(Data("POST /mcp HTTP/1.1\r\nContent-Length: \(length)\r\n\r\n".utf8))
        guard case .request(let request) = parser.feed(Data(repeating: 0x61, count: length)) else { return XCTFail() }
        XCTAssertEqual(request.body.count, length)
    }

    func testRejectsOversizedHeaders() {
        let big = String(repeating: "a", count: MCPHTTPRequestParser.maxHeaderBytes + 10)
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nX-Big: \(big)\r\n\r\n"]), .failure(.headersTooLarge))
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nX-Big: \(big)"]), .failure(.headersTooLarge))
    }

    func testRejectsUnknownMethod() {
        XCTAssertEqual(parse(["BREW /mcp HTTP/1.1\r\n\r\n"]), .failure(.methodNotAllowed))
    }

    func testRejectsMissingOrBadContentLength() {
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nHost: x\r\n\r\n"]), .failure(.lengthRequired))
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nContent-Length: abc\r\n\r\n"]), .failure(.badRequest))
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nContent-Length: -1\r\n\r\n"]), .failure(.badRequest))
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nContent-Length: 1\r\nContent-Length: 2\r\n\r\nab"]), .failure(.badRequest))
    }

    func testRejectsChunkedAndMalformedRequests() {
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n"]), .failure(.unsupportedEncoding))
        XCTAssertEqual(parse(["garbage\r\n\r\n"]), .failure(.badRequest))
        XCTAssertEqual(parse(["POST mcp HTTP/1.1\r\n\r\n"]), .failure(.badRequest))
        XCTAssertEqual(parse(["POST /mcp HTTP/1.1\r\nBad Header: x\r\n\r\n"]), .failure(.badRequest))
    }

    func testGetNeedsNoLengthAndExpectContinueIsReportedOnce() {
        guard case .request(let get) = parse(["GET /mcp HTTP/1.1\r\n\r\n"]) else { return XCTFail() }
        XCTAssertEqual(get.method, "GET")
        var parser = MCPHTTPRequestParser()
        XCTAssertEqual(parser.feed(Data("POST /mcp HTTP/1.1\r\nContent-Length: 4\r\nExpect: 100-continue\r\n\r\n".utf8)), .needMore)
        XCTAssertTrue(parser.takeContinueRequest())
        XCTAssertFalse(parser.takeContinueRequest())
    }

    func testResponseSerializationClosesTheConnection() throws {
        let text = String(decoding: MCPHTTPResponse.empty(405, extra: ["Allow": "POST"]).serialized(), as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 405 Method Not Allowed\r\n"))
        XCTAssertTrue(text.contains("Connection: close"))
        XCTAssertTrue(text.contains("Content-Length: 0"))
    }
}

// MARK: - Security helpers

final class MCPServerSecurityTests: LocalizedTestCase {
    func testConstantTimeComparison() {
        XCTAssertTrue(MCPSecurity.constantTimeEqual("abc", "abc"))
        XCTAssertFalse(MCPSecurity.constantTimeEqual("abc", "abd"))
        XCTAssertFalse(MCPSecurity.constantTimeEqual("abc", "abcd"))
        XCTAssertFalse(MCPSecurity.constantTimeEqual("", "a"))
        XCTAssertTrue(MCPSecurity.constantTimeEqual("", ""))
    }

    func testLoopbackOrigins() {
        for origin in ["http://127.0.0.1:3000", "http://localhost", "https://localhost:8443", "http://[::1]:80"] {
            XCTAssertTrue(MCPSecurity.isLoopbackOrigin(origin), origin)
        }
        for origin in ["https://evil.example", "http://127.0.0.1.evil.example", "null", "file://", "http://192.168.1.2", "evil", "ftp://localhost"] {
            XCTAssertFalse(MCPSecurity.isLoopbackOrigin(origin), origin)
        }
    }

    func testLoopbackHosts() {
        for host in ["127.0.0.1", "127.0.0.1:5555", "localhost:1", "[::1]:9"] { XCTAssertTrue(MCPSecurity.isLoopbackHost(host), host) }
        for host in ["evil.example", "evil.example:80", "10.0.0.5:80", "127.0.0.1.evil.example"] { XCTAssertFalse(MCPSecurity.isLoopbackHost(host), host) }
    }

    func testBearerParsing() {
        XCTAssertEqual(MCPSecurity.bearerToken(from: "Bearer abc"), "abc")
        XCTAssertEqual(MCPSecurity.bearerToken(from: "bearer abc"), "abc")
        XCTAssertNil(MCPSecurity.bearerToken(from: "Basic abc"))
        XCTAssertNil(MCPSecurity.bearerToken(from: "Bearer"))
        XCTAssertNil(MCPSecurity.bearerToken(from: nil))
    }

    func testGeneratedTokensAreLongAndUnique() throws {
        let first = try XCTUnwrap(MCPToken.generate())
        let second = try XCTUnwrap(MCPToken.generate())
        XCTAssertEqual(first.count, 43)
        XCTAssertNotEqual(first, second)
    }
}

// MARK: - Router

final class MCPServerRequestHandlerTests: LocalizedTestCase {
    func testAuthMissingWrongAndRight() async throws {
        let handler = makeHandler()
        let missing = await handler.handle(post(rpc("ping"), bearer: nil))
        XCTAssertEqual(missing.status, 401)
        XCTAssertNotNil(missing.headers["WWW-Authenticate"])
        let wrong = await handler.handle(post(rpc("ping"), bearer: "nope"))
        XCTAssertEqual(wrong.status, 401)
        let samePrefix = await handler.handle(post(rpc("ping"), bearer: String(token.dropLast())))
        XCTAssertEqual(samePrefix.status, 401)
        let right = await handler.handle(post(rpc("ping")))
        XCTAssertEqual(right.status, 200)
    }

    func testOriginAndHostValidation() async {
        let handler = makeHandler()
        let evil = await handler.handle(post(rpc("ping"), headers: ["Origin": "https://evil.example"]))
        XCTAssertEqual(evil.status, 403)
        let nullOrigin = await handler.handle(post(rpc("ping"), headers: ["Origin": "null"]))
        XCTAssertEqual(nullOrigin.status, 403)
        // Origin is checked even before the token is.
        let evilNoToken = await handler.handle(post(rpc("ping"), headers: ["Origin": "https://evil.example"], bearer: nil))
        XCTAssertEqual(evilNoToken.status, 403)
        let local = await handler.handle(post(rpc("ping"), headers: ["Origin": "http://localhost:5173"]))
        XCTAssertEqual(local.status, 200)
        let rebinding = await handler.handle(post(rpc("ping"), headers: ["Host": "evil.example"]))
        XCTAssertEqual(rebinding.status, 403)
    }

    func testMethodsAndPath() async {
        let handler = makeHandler()
        for method in ["GET", "DELETE", "OPTIONS"] {
            var request = post("")
            request.method = method
            let response = await handler.handle(request)
            XCTAssertEqual(response.status, 405, method)
            XCTAssertEqual(response.headers["Allow"], "POST")
        }
        var wrongPath = post(rpc("ping"))
        wrongPath.target = "/other"
        let notFound = await handler.handle(wrongPath)
        XCTAssertEqual(notFound.status, 404)
        var withQuery = post(rpc("ping"))
        withQuery.target = "/mcp?x=1"
        let queryOK = await handler.handle(withQuery)
        XCTAssertEqual(queryOK.status, 200)
        // GET without a token is still unauthorized, not 405.
        var unauthenticatedGet = post("", bearer: nil)
        unauthenticatedGet.method = "GET"
        let unauthorized = await handler.handle(unauthenticatedGet)
        XCTAssertEqual(unauthorized.status, 401)
    }

    func testInitializeNegotiatesVersion() async throws {
        let handler = makeHandler()
        let known = try json(await handler.handle(post(rpc("initialize", params: "{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"t\",\"version\":\"1\"}}"))))
        XCTAssertEqual(known["result"]?["protocolVersion"]?.stringValue, "2025-06-18")
        XCTAssertNotNil(known["result"]?["capabilities"]?["tools"])
        XCTAssertEqual(known["result"]?["serverInfo"]?["name"]?.stringValue, "macmaxxing")
        let unknown = try json(await handler.handle(post(rpc("initialize", params: "{\"protocolVersion\":\"1999-01-01\",\"capabilities\":{}}"))))
        XCTAssertEqual(unknown["result"]?["protocolVersion"]?.stringValue, "2025-11-25")
        let missing = try json(await handler.handle(post(rpc("initialize"))))
        XCTAssertEqual(missing["error"]?["code"]?.intValue, -32602)
        // The server is stateless: it never mints a session id.
        let response = await handler.handle(post(rpc("initialize", params: "{\"protocolVersion\":\"2025-11-25\"}")))
        XCTAssertNil(response.headers["Mcp-Session-Id"])
    }

    func testNotificationsAndResponsesGetNoBody() async {
        let handler = makeHandler()
        let initialized = await handler.handle(post("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}"))
        XCTAssertEqual(initialized.status, 202)
        XCTAssertTrue(initialized.body.isEmpty)
        let unknownNotification = await handler.handle(post("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/whatever\"}"))
        XCTAssertEqual(unknownNotification.status, 202)
        let clientResponse = await handler.handle(post("{\"jsonrpc\":\"2.0\",\"id\":9,\"result\":{}}"))
        XCTAssertEqual(clientResponse.status, 202)
    }

    func testPingEchoesTheId() async throws {
        let handler = makeHandler()
        let body = try json(await handler.handle(post("{\"jsonrpc\":\"2.0\",\"id\":\"abc\",\"method\":\"ping\"}")))
        XCTAssertEqual(body["id"]?.stringValue, "abc")
        XCTAssertEqual(body["result"], .object([:]))
    }

    func testProtocolErrors() async throws {
        let handler = makeHandler()
        let parse = await handler.handle(post("{not json"))
        XCTAssertEqual(parse.status, 400)
        XCTAssertEqual(try json(parse)["error"]?["code"]?.intValue, -32700)
        let batch = await handler.handle(post("[{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\"}]"))
        XCTAssertEqual(try json(batch)["error"]?["code"]?.intValue, -32600)
        let noVersion = await handler.handle(post("{\"id\":1,\"method\":\"ping\"}"))
        XCTAssertEqual(try json(noVersion)["error"]?["code"]?.intValue, -32600)
        let badID = await handler.handle(post("{\"jsonrpc\":\"2.0\",\"id\":null,\"method\":\"ping\"}"))
        XCTAssertEqual(badID.status, 400)
        let noMethod = await handler.handle(post("{\"jsonrpc\":\"2.0\",\"id\":1}"))
        XCTAssertEqual(try json(noMethod)["error"]?["code"]?.intValue, -32600)
        let unknown = try json(await handler.handle(post(rpc("resources/list"))))
        XCTAssertEqual(unknown["error"]?["code"]?.intValue, -32601)
        XCTAssertEqual(unknown["id"]?.intValue, 1)
        let badParams = await handler.handle(post("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"ping\",\"params\":[1]}"))
        XCTAssertEqual(try json(badParams)["error"]?["code"]?.intValue, -32602)
    }

    func testToolsCallInvalidParams() async throws {
        let handler = makeHandler()
        let noName = try json(await handler.handle(post(rpc("tools/call"))))
        XCTAssertEqual(noName["error"]?["code"]?.intValue, -32602)
        let unknownTool = try json(await handler.handle(post(rpc("tools/call", params: "{\"name\":\"nope\"}"))))
        XCTAssertEqual(unknownTool["error"]?["code"]?.intValue, -32602)
        let badArgs = try json(await handler.handle(post(rpc("tools/call", params: "{\"name\":\"shelf_list\",\"arguments\":[1]}"))))
        XCTAssertEqual(badArgs["error"]?["code"]?.intValue, -32602)
        // Argument validation problems are tool execution errors the model can correct.
        let missingText = try json(await handler.handle(post(rpc("tools/call", params: "{\"name\":\"shelf_add_text\",\"arguments\":{}}"))))
        XCTAssertEqual(missingText["result"]?["isError"], .bool(true))
    }

    func testEveryGroupIsOffByDefault() async throws {
        XCTAssertTrue(MCPPermissions().enabled.isEmpty)
        let handler = makeHandler(permissions: MCPPermissions())
        let list = try json(await handler.handle(post(rpc("tools/list"))))
        XCTAssertEqual(list["result"]?["tools"], .array([]))
    }

    func testPermissionGatingHidesToolsAndRejectsCalls() async throws {
        let backend = FakeMCPBackend()
        let handler = makeHandler(backend, permissions: MCPPermissions(enabled: [.systemHealth, .clipboardRead]))
        let list = try json(await handler.handle(post(rpc("tools/list"))))
        guard case .array(let tools)? = list["result"]?["tools"] else { return XCTFail() }
        XCTAssertEqual(tools.compactMap { $0["name"]?.stringValue }, ["system_health", "clipboard_recent"])

        let denied = try json(await handler.handle(post(rpc("tools/call", params: "{\"name\":\"shelf_add_text\",\"arguments\":{\"text\":\"x\"}}"))))
        XCTAssertEqual(denied["result"]?["isError"], .bool(true))
        XCTAssertTrue(denied["result"]?["content"].flatMap { value -> String? in
            if case .array(let items) = value { return items.first?["text"]?.stringValue }
            return nil
        }?.contains("turned off") == true)
        XCTAssertTrue(backend.shelfTexts.isEmpty)
        let deniedCopy = try json(await handler.handle(post(rpc("tools/call", params: "{\"name\":\"clipboard_copy_text\",\"arguments\":{\"text\":\"x\"}}"))))
        XCTAssertEqual(deniedCopy["result"]?["isError"], .bool(true))
        XCTAssertTrue(backend.copied.isEmpty)
    }

    func testRequestLogRecordsAllowedAndDenied() async {
        let lock = NSLock()
        nonisolated(unsafe) var entries: [MCPRequestLogEntry] = []
        let handler = makeHandler(permissions: MCPPermissions(enabled: [.systemHealth])) { entry in lock.withLock { entries.append(entry) } }
        _ = await handler.handle(post(rpc("tools/call", params: "{\"name\":\"system_health\"}")))
        _ = await handler.handle(post(rpc("tools/call", params: "{\"name\":\"shelf_list\"}")))
        _ = await handler.handle(post(rpc("ping"), bearer: "bad"))
        let snapshot = lock.withLock { entries }
        XCTAssertEqual(snapshot.map(\.tool), ["system_health", "shelf_list", nil])
        XCTAssertEqual(snapshot.map(\.allowed), [true, false, false])
    }

    func testStructuredContentFollowsTheProtocolVersion() async throws {
        let handler = makeHandler()
        let call = rpc("tools/call", params: "{\"name\":\"system_health\"}")
        let recent = try json(await handler.handle(post(call, headers: ["MCP-Protocol-Version": "2025-11-25"])))
        XCTAssertNotNil(recent["result"]?["structuredContent"])
        let legacyList = try json(await handler.handle(post(rpc("tools/list"), headers: ["MCP-Protocol-Version": "2025-11-25"])))
        if case .array(let tools)? = legacyList["result"]?["tools"] { XCTAssertNotNil(tools.first?["outputSchema"]) } else { XCTFail() }
        let old = try json(await handler.handle(post(call, headers: ["MCP-Protocol-Version": "2025-03-26"])))
        XCTAssertNil(old["result"]?["structuredContent"])
        XCTAssertNotNil(old["result"]?["content"])
        let oldList = try json(await handler.handle(post(rpc("tools/list"), headers: ["MCP-Protocol-Version": "2025-03-26"])))
        if case .array(let tools)? = oldList["result"]?["tools"] { XCTAssertNil(tools.first?["outputSchema"]) } else { XCTFail() }
        let unsupported = await handler.handle(post(call, headers: ["MCP-Protocol-Version": "1999-01-01"]))
        XCTAssertEqual(unsupported.status, 400)
    }

    // MARK: Revision 2026-07-28

    func testModernDiscoverAndToolsList() async throws {
        let handler = makeHandler()
        let discover = await handler.handle(post(rpc("server/discover", params: "{\(modernMeta)}"), headers: modernHeaders("server/discover")))
        XCTAssertEqual(discover.status, 200)
        let result = try json(discover)["result"]
        XCTAssertEqual(result?["resultType"]?.stringValue, "complete")
        XCTAssertEqual(result?["supportedVersions"], .array(MCPRequestHandler.allVersions.map { .string($0) }))
        XCTAssertNotNil(result?["_meta"]?["io.modelcontextprotocol/serverInfo"])

        let list = try json(await handler.handle(post(rpc("tools/list", params: "{\(modernMeta)}"), headers: modernHeaders("tools/list"))))
        XCTAssertEqual(list["result"]?["resultType"]?.stringValue, "complete")
        if case .array(let tools)? = list["result"]?["tools"] { XCTAssertEqual(tools.count, 6) } else { XCTFail() }
    }

    func testModernCallRequiresMatchingHeaders() async throws {
        let handler = makeHandler()
        let params = "{\(modernMeta),\"name\":\"shelf_list\",\"arguments\":{}}"
        let ok = try json(await handler.handle(post(rpc("tools/call", params: params), headers: modernHeaders("tools/call", name: "shelf_list"))))
        XCTAssertEqual(ok["result"]?["resultType"]?.stringValue, "complete")
        XCTAssertEqual(ok["result"]?["isError"], .bool(false))

        let wrongName = await handler.handle(post(rpc("tools/call", params: params), headers: modernHeaders("tools/call", name: "system_health")))
        XCTAssertEqual(wrongName.status, 400)
        XCTAssertEqual(try json(wrongName)["error"]?["code"]?.intValue, -32020)
        let noName = await handler.handle(post(rpc("tools/call", params: params), headers: modernHeaders("tools/call")))
        XCTAssertEqual(try json(noName)["error"]?["code"]?.intValue, -32020)
        let wrongMethod = await handler.handle(post(rpc("tools/call", params: params), headers: modernHeaders("tools/list", name: "shelf_list")))
        XCTAssertEqual(try json(wrongMethod)["error"]?["code"]?.intValue, -32020)
        let noVersionHeader = await handler.handle(post(rpc("tools/list", params: "{\(modernMeta)}"), headers: ["Mcp-Method": "tools/list"]))
        XCTAssertEqual(try json(noVersionHeader)["error"]?["code"]?.intValue, -32020)
        let encodedName = "=?base64?\(Data("shelf_list".utf8).base64EncodedString())?="
        let encodedOK = await handler.handle(post(rpc("tools/call", params: params), headers: modernHeaders("tools/call", name: encodedName)))
        XCTAssertEqual(encodedOK.status, 200)
    }

    func testModernRejectsMissingMetaAndUnsupportedVersion() async throws {
        let handler = makeHandler()
        let noCapabilities = "{\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":\"2026-07-28\"}}"
        let missing = await handler.handle(post(rpc("tools/list", params: noCapabilities), headers: modernHeaders("tools/list")))
        XCTAssertEqual(missing.status, 400)
        XCTAssertEqual(try json(missing)["error"]?["code"]?.intValue, -32602)
        let headerOnly = await handler.handle(post(rpc("tools/list"), headers: modernHeaders("tools/list")))
        XCTAssertEqual(headerOnly.status, 400)

        let future = "{\"_meta\":{\"io.modelcontextprotocol/protocolVersion\":\"2099-01-01\",\"io.modelcontextprotocol/clientCapabilities\":{}}}"
        let unsupported = await handler.handle(post(rpc("tools/list", params: future), headers: ["MCP-Protocol-Version": "2099-01-01", "Mcp-Method": "tools/list"]))
        XCTAssertEqual(unsupported.status, 400)
        let error = try json(unsupported)["error"]
        XCTAssertEqual(error?["code"]?.intValue, -32022)
        XCTAssertEqual(error?["data"]?["requested"]?.stringValue, "2099-01-01")
        XCTAssertNotNil(error?["data"]?["supported"])

        let unknown = await handler.handle(post(rpc("resources/list", params: "{\(modernMeta)}"), headers: modernHeaders("resources/list")))
        XCTAssertEqual(unknown.status, 404)
        XCTAssertEqual(try json(unknown)["error"]?["code"]?.intValue, -32601)
    }
}

// MARK: - Tools

final class MCPServerToolTests: LocalizedTestCase {
    private func run(_ name: String, _ arguments: String = "{}", backend: FakeMCPBackend,
                     permissions: MCPPermissions = allPermissions()) async throws -> MCPToolOutcome {
        await MCPToolExecutor(backend: backend).call(name: name, arguments: JSONValue.decode(Data(arguments.utf8)), permissions: permissions)
    }

    private func result(_ outcome: MCPToolOutcome) throws -> MCPToolResult {
        guard case .result(let value) = outcome else { throw XCTSkip("\(outcome)") }
        return value
    }

    func testCatalogMatchesTheGroups() {
        XCTAssertEqual(MCPToolCatalog.all.map(\.name),
                       ["system_health", "shelf_list", "shelf_add_text", "shelf_add_file", "clipboard_recent", "clipboard_copy_text"])
        for tool in MCPToolCatalog.all {
            XCTAssertEqual(tool.inputSchema["type"]?.stringValue, "object", tool.name)
            XCTAssertEqual(tool.outputSchema["type"]?.stringValue, "object", tool.name)
            XCTAssertTrue(tool.name.allSatisfy { $0.isLetter || $0 == "_" }, tool.name)
        }
        XCTAssertEqual(Set(MCPToolCatalog.all.map(\.group)), Set(MCPPermissionGroup.allCases))
    }

    func testSystemHealth() async throws {
        let value = try result(try await run("system_health", backend: FakeMCPBackend()))
        XCTAssertFalse(value.isError)
        XCTAssertEqual(value.structured?["cpu"]?["usagePercent"]?.intValue, 12)
        XCTAssertEqual(value.structured?["memory"]?["usagePercent"]?.intValue, 55)
        XCTAssertEqual(value.structured?["thermalState"]?.stringValue, "nominal")
        XCTAssertEqual(value.structured?["battery"]?["percent"]?.intValue, 80)
        XCTAssertTrue(value.text.contains("CPU 12%"))
        let noBattery = FakeMCPBackend()
        noBattery.health.battery = nil
        let desktop = try result(try await run("system_health", backend: noBattery))
        XCTAssertEqual(desktop.structured?["battery"], .null)
    }

    func testShelfListAndAdd() async throws {
        let backend = FakeMCPBackend()
        let list = try result(try await run("shelf_list", backend: backend))
        XCTAssertEqual(list.structured?["items"], .array([.object(["name": .string("a.txt"), "kind": .string("file"), "path": .string("/tmp/a.txt")])]))

        _ = try await run("shelf_add_text", "{\"text\":\"merhaba\"}", backend: backend)
        XCTAssertEqual(backend.shelfTexts, ["merhaba"])
        guard case .invalidArguments = try await run("shelf_add_text", "{\"text\":\"\"}", backend: backend) else { return XCTFail() }
        guard case .invalidArguments = try await run("shelf_add_text", "{\"text\":5}", backend: backend) else { return XCTFail() }
        XCTAssertEqual(backend.shelfTexts, ["merhaba"])
    }

    func testShelfAddFileValidatesThePath() async throws {
        let backend = FakeMCPBackend()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("MCPServerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("note.txt")
        try Data("x".utf8).write(to: file)

        let added = try result(try await run("shelf_add_file", "{\"path\":\"\(file.path)\"}", backend: backend))
        XCTAssertFalse(added.isError)
        let folderAdded = try result(try await run("shelf_add_file", "{\"path\":\"\(folder.path)\"}", backend: backend))
        XCTAssertFalse(folderAdded.isError)
        XCTAssertEqual(backend.shelfFiles.map(\.lastPathComponent), ["note.txt", folder.lastPathComponent])

        let missing = try result(try await run("shelf_add_file", "{\"path\":\"\(folder.path)/missing\"}", backend: backend))
        XCTAssertTrue(missing.isError)
        guard case .invalidArguments = try await run("shelf_add_file", "{\"path\":\"relative/file\"}", backend: backend) else { return XCTFail() }
        guard case .invalidArguments = try await run("shelf_add_file", "{}", backend: backend) else { return XCTFail() }
        XCTAssertEqual(backend.shelfFiles.count, 2)
    }

    func testClipboardRecentTruncatesFiltersAndClamps() async throws {
        let backend = FakeMCPBackend()
        let now = Date()
        let long = String(repeating: "a", count: 5_000)
        backend.clipboard = [
            MCPClipboardEntry(kind: "text", title: "secret", detail: nil, text: "hunter2", copiedAt: now, isConcealed: true),
            MCPClipboardEntry(kind: "text", title: "long", detail: nil, text: long, copiedAt: now),
            MCPClipboardEntry(kind: "image", title: "Screenshot", detail: "100x100", text: nil, copiedAt: now),
            MCPClipboardEntry(kind: "file", title: "doc.pdf", detail: nil, text: "/should/not/leak", copiedAt: now),
        ] + (0..<30).map { MCPClipboardEntry(kind: "text", title: "n\($0)", detail: nil, text: "n\($0)", copiedAt: now) }

        let value = try result(try await run("clipboard_recent", "{\"limit\":3}", backend: backend))
        guard case .array(let items)? = value.structured?["items"] else { return XCTFail() }
        XCTAssertEqual(items.count, 3)
        XCTAssertEqual(items[0]["text"]?.stringValue?.count, MCPToolCatalog.clipboardTextLimit)
        XCTAssertEqual(items[0]["truncated"], .bool(true))
        XCTAssertNil(items[1]["text"], "images are metadata only")
        XCTAssertNil(items[2]["text"], "files are metadata only")
        XCTAssertFalse(value.text.contains("hunter2"))
        XCTAssertFalse(String(decoding: value.structured?.jsonData ?? Data(), as: UTF8.self).contains("hunter2"))

        let capped = try result(try await run("clipboard_recent", "{\"limit\":500}", backend: backend))
        guard case .array(let many)? = capped.structured?["items"] else { return XCTFail() }
        XCTAssertEqual(many.count, MCPToolCatalog.clipboardMaxItems)
        let floor = try result(try await run("clipboard_recent", "{\"limit\":0}", backend: backend))
        guard case .array(let one)? = floor.structured?["items"] else { return XCTFail() }
        XCTAssertEqual(one.count, 1)
        let defaulted = try result(try await run("clipboard_recent", backend: backend))
        guard case .array(let ten)? = defaulted.structured?["items"] else { return XCTFail() }
        XCTAssertEqual(ten.count, 10)
    }

    func testConcealedItemsAreNeverReturned() async throws {
        let backend = FakeMCPBackend()
        backend.clipboard = [MCPClipboardEntry(kind: "text", title: "password", detail: "pw", text: "s3cret", copiedAt: Date(), isConcealed: true)]
        let value = try result(try await run("clipboard_recent", backend: backend))
        XCTAssertEqual(value.structured?["items"], .array([]))
        XCTAssertFalse(value.text.contains("s3cret"))
        XCTAssertFalse(value.text.contains("password"))
    }

    func testClipboardCopyUsesTheInjectedWriter() async throws {
        let backend = FakeMCPBackend()
        _ = try await run("clipboard_copy_text", "{\"text\":\"hello\"}", backend: backend)
        XCTAssertEqual(backend.copied, ["hello"])
        guard case .invalidArguments = try await run("clipboard_copy_text", "{}", backend: backend) else { return XCTFail() }
        let tooLong = String(repeating: "a", count: MCPToolCatalog.textInputLimit + 1)
        guard case .invalidArguments = try await run("clipboard_copy_text", "{\"text\":\"\(tooLong)\"}", backend: backend) else { return XCTFail() }
        XCTAssertEqual(backend.copied, ["hello"])
    }

    func testDisabledGroupsAreDeniedAndUnknownToolsAreProtocolErrors() async throws {
        let backend = FakeMCPBackend()
        guard case .denied(let denied) = try await run("clipboard_recent", backend: backend, permissions: MCPPermissions()) else { return XCTFail() }
        XCTAssertTrue(denied.isError)
        guard case .unknownTool = try await run("rm_rf", backend: backend) else { return XCTFail() }
    }
}

// MARK: - Feature + end to end

@MainActor
final class MCPServerFeatureTests: LocalizedTestCase {
    private func makeDefaults() throws -> InMemoryTestDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "MCPServerTests.\(UUID().uuidString)"))
    }

    func testFeatureMetadataAndRegistration() {
        let feature = MCPServerFeature(tokenStore: MCPMemoryTokenStore())
        XCTAssertEqual(feature.id, "mcp-server")
        XCTAssertEqual(feature.category, .developer)
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.title, "MCP sunucusu")
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "mcp-server" })
    }

    func testPermissionsPersistAndDefaultOff() throws {
        let defaults = try makeDefaults()
        let tokens = MCPMemoryTokenStore()
        let feature = MCPServerFeature(tokenStore: tokens, makeBackend: { _ in FakeMCPBackend() })
        feature.start(context: .testing(defaults: defaults))
        XCTAssertTrue(feature.model.permissions.enabled.isEmpty)
        feature.setPermission(.shelfRead, enabled: true)
        feature.stop()
        let again = MCPServerFeature(tokenStore: tokens, makeBackend: { _ in FakeMCPBackend() })
        again.start(context: .testing(defaults: defaults))
        XCTAssertEqual(again.model.permissions.enabled, [.shelfRead])
        again.stop()
    }

    func testTokenIsCreatedOnceAndCanBeRegenerated() throws {
        let tokens = MCPMemoryTokenStore()
        let feature = MCPServerFeature(tokenStore: tokens, makeBackend: { _ in FakeMCPBackend() })
        feature.start(context: .testing(defaults: try makeDefaults()))
        let first = feature.model.token
        XCTAssertEqual(first.count, 43)
        XCTAssertEqual(tokens.load(), first)
        feature.regenerateToken()
        XCTAssertNotEqual(feature.model.token, first)
        XCTAssertEqual(tokens.load(), feature.model.token)
        feature.stop()
    }

    func testSnippetsContainEndpointAndToken() {
        let endpoint = "http://127.0.0.1:4321/mcp"
        XCTAssertEqual(MCPServerModel.claudeCodeCommand(endpoint: endpoint, token: "T"),
                       "claude mcp add --transport http macmaxxing http://127.0.0.1:4321/mcp --header \"Authorization: Bearer T\"")
        XCTAssertTrue(MCPServerModel.cursorConfig(endpoint: endpoint, token: "T").contains("\"Authorization\": \"Bearer T\""))
        XCTAssertTrue(MCPServerModel.codexConfig(endpoint: endpoint, token: "T").contains("bearer_token_env_var"))
    }

    private func send(_ port: UInt16, body: String, bearer: String?, extra: [String: String] = [:]) async throws -> (Int, Data, HTTPURLResponse) {
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp")))
        request.httpMethod = "POST"
        request.httpBody = Data(body.utf8)
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        for (key, value) in extra { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        return (http.statusCode, data, http)
    }

    func testEndToEndOverLoopback() async throws {
        let defaults = try makeDefaults()
        let backend = FakeMCPBackend()
        let feature = MCPServerFeature(tokenStore: MCPMemoryTokenStore(token: "e2e-token"), makeBackend: { _ in backend })
        feature.start(context: .testing(defaults: defaults))
        await feature.waitUntilStarted()
        feature.setPermission(.systemHealth, enabled: true)
        feature.setPermission(.clipboardWrite, enabled: true)
        let port = try XCTUnwrap(feature.model.port, "listener did not start: \(feature.model.status)")
        XCTAssertEqual(defaults.integer(forKey: "feature.mcp-server.port"), Int(port))

        let initialize = try await send(port, body: rpc("initialize", params: "{\"protocolVersion\":\"2025-11-25\",\"capabilities\":{},\"clientInfo\":{\"name\":\"XCTest\",\"version\":\"1\"}}"), bearer: "e2e-token")
        XCTAssertEqual(initialize.0, 200)
        XCTAssertEqual(JSONValue.decode(initialize.1)?["result"]?["protocolVersion"]?.stringValue, "2025-11-25")

        let notified = try await send(port, body: "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}", bearer: "e2e-token",
                                      extra: ["MCP-Protocol-Version": "2025-11-25"])
        XCTAssertEqual(notified.0, 202)

        let list = try await send(port, body: rpc("tools/list", id: 2), bearer: "e2e-token", extra: ["MCP-Protocol-Version": "2025-11-25"])
        guard case .array(let tools)? = JSONValue.decode(list.1)?["result"]?["tools"] else { return XCTFail() }
        XCTAssertEqual(tools.compactMap { $0["name"]?.stringValue }, ["system_health", "clipboard_copy_text"])

        let call = try await send(port, body: rpc("tools/call", id: 3, params: "{\"name\":\"system_health\",\"arguments\":{}}"), bearer: "e2e-token",
                                  extra: ["MCP-Protocol-Version": "2025-11-25"])
        XCTAssertEqual(call.0, 200)
        let callJSON = try XCTUnwrap(JSONValue.decode(call.1))
        XCTAssertEqual(callJSON["result"]?["structuredContent"]?["cpu"]?["usagePercent"]?.intValue, 12)

        let copy = try await send(port, body: rpc("tools/call", id: 4, params: "{\"name\":\"clipboard_copy_text\",\"arguments\":{\"text\":\"from e2e\"}}"), bearer: "e2e-token")
        XCTAssertEqual(copy.0, 200)
        XCTAssertEqual(backend.copied, ["from e2e"])

        let unauthorized = try await send(port, body: rpc("ping"), bearer: "wrong")
        XCTAssertEqual(unauthorized.0, 401)
        let foreign = try await send(port, body: rpc("ping"), bearer: "e2e-token", extra: ["Origin": "https://evil.example"])
        XCTAssertEqual(foreign.0, 403)

        var get = URLRequest(url: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/mcp")))
        get.setValue("Bearer e2e-token", forHTTPHeaderField: "Authorization")
        let (_, getResponse) = try await URLSession(configuration: .ephemeral).data(for: get)
        XCTAssertEqual((getResponse as? HTTPURLResponse)?.statusCode, 405)

        XCTAssertGreaterThanOrEqual(feature.model.log.count, 1)

        feature.stop()
        do {
            _ = try await send(port, body: rpc("ping"), bearer: "e2e-token")
            XCTFail("the port should be closed after stop()")
        } catch {
            XCTAssertTrue(error is URLError, "\(error)")
        }
    }

    func testRestartReusesTheStoredPort() async throws {
        let defaults = try makeDefaults()
        let tokens = MCPMemoryTokenStore()
        let feature = MCPServerFeature(tokenStore: tokens, makeBackend: { _ in FakeMCPBackend() })
        feature.start(context: .testing(defaults: defaults))
        await feature.waitUntilStarted()
        let first = try XCTUnwrap(feature.model.port)
        feature.stop()
        XCTAssertEqual(feature.model.status, .stopped)
        feature.start(context: .testing(defaults: defaults))
        await feature.waitUntilStarted()
        XCTAssertEqual(feature.model.port, first)
        feature.stop()
    }

    func testBusySavedPortFallsBackAndTheUIShowsTheLivePort() async throws {
        let defaults = try makeDefaults()
        let first = MCPServerFeature(tokenStore: MCPMemoryTokenStore(), makeBackend: { _ in FakeMCPBackend() })
        first.start(context: .testing(defaults: defaults))
        await first.waitUntilStarted()
        let held = try XCTUnwrap(first.model.port)
        let second = MCPServerFeature(tokenStore: MCPMemoryTokenStore(), makeBackend: { _ in FakeMCPBackend() })
        second.start(context: .testing(defaults: defaults))
        await second.waitUntilStarted()
        let moved = try XCTUnwrap(second.model.port, "\(second.model.status)")
        XCTAssertNotEqual(moved, held, "the busy port must not be shared")
        XCTAssertEqual(second.model.endpoint, "http://127.0.0.1:\(moved)/mcp")
        XCTAssertEqual(defaults.integer(forKey: "feature.mcp-server.port"), Int(moved))
        second.stop()
        first.stop()
    }
}
