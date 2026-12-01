import XCTest
@testable import MacMaxxingApp

/// The Gemini CLI OAuth client is read from the installed CLI, never shipped in MacMaxxing's source.
final class GeminiCLIOAuthClientTests: XCTestCase {
    func testParsesTheClientConstantsOfTheCLIModule() {
        let source = """
        // fixture shaped like @google/gemini-cli-core/dist/src/code_assist/oauth2.js
        const OAUTH_CLIENT_ID = '1234567890-fixture.apps.googleusercontent.com';
        const OAUTH_CLIENT_SECRET = "fixture-not-a-real-secret";
        """
        XCTAssertEqual(GeminiCLIOAuthClient.parse(source),
                       GeminiCLIOAuthClient(id: "1234567890-fixture.apps.googleusercontent.com", secret: "fixture-not-a-real-secret"))
    }

    func testRejectsModulesWithoutAGoogleClient() {
        XCTAssertNil(GeminiCLIOAuthClient.parse("const OAUTH_CLIENT_SECRET = 'fixture-not-a-real-secret';"))
        XCTAssertNil(GeminiCLIOAuthClient.parse("const OAUTH_CLIENT_ID = 'not-a-google-client'; const OAUTH_CLIENT_SECRET = 'fixture-secret';"))
        XCTAssertNil(GeminiCLIOAuthClient.parse(""))
    }

    func testFindsTheModuleUnderAGlobalNpmPrefixInHome() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("gemini-cli-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let module = home.appendingPathComponent(".npm-global/lib/node_modules/@google/gemini-cli-core")
            .appendingPathComponent(GeminiCLIOAuthClient.modulePath)
        try FileManager.default.createDirectory(at: module.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: module)
        XCTAssertTrue(GeminiCLIOAuthClient.candidateModules(home: home).contains(module))
    }
}
