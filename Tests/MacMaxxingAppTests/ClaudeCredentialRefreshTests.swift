import Foundation
@testable import MacMaxxingApp
import XCTest

final class ClaudeCredentialRefreshTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func credential(expiresAt: Double?, refreshToken: String? = "fixture-refresh") -> Data {
        var oauth: [String: Any] = ["accessToken": "fixture-old", "scopes": ["user:inference"], "subscriptionType": "max"]
        if let expiresAt { oauth["expiresAt"] = expiresAt }
        if let refreshToken { oauth["refreshToken"] = refreshToken }
        return try! JSONSerialization.data(withJSONObject: ["claudeAiOauth": oauth, "mcpOAuth": ["kept": true]])
    }

    func testOnlyExpiredOrSoonExpiringTokensWithRefreshTokenNeedRefresh() {
        let nowMilliseconds = now.timeIntervalSince1970 * 1_000
        XCTAssertTrue(NativeAIUsageDataReader.claudeTokenNeedsRefresh(credential(expiresAt: nowMilliseconds - 1), now: now))
        XCTAssertTrue(NativeAIUsageDataReader.claudeTokenNeedsRefresh(credential(expiresAt: nowMilliseconds + 60_000), now: now))
        XCTAssertFalse(NativeAIUsageDataReader.claudeTokenNeedsRefresh(credential(expiresAt: nowMilliseconds + 3_600_000), now: now))
        XCTAssertFalse(NativeAIUsageDataReader.claudeTokenNeedsRefresh(credential(expiresAt: nil), now: now))
        XCTAssertFalse(NativeAIUsageDataReader.claudeTokenNeedsRefresh(
            credential(expiresAt: nowMilliseconds - 1, refreshToken: nil), now: now))
    }

    func testExpiryIsDistinguishedFromTheRefreshMargin() {
        let nowMilliseconds = now.timeIntervalSince1970 * 1_000
        XCTAssertTrue(NativeAIUsageDataReader.claudeTokenIsExpired(credential(expiresAt: nowMilliseconds - 1), now: now))
        XCTAssertFalse(NativeAIUsageDataReader.claudeTokenIsExpired(credential(expiresAt: nowMilliseconds + 60_000), now: now))
        XCTAssertFalse(NativeAIUsageDataReader.claudeTokenIsExpired(credential(expiresAt: nil), now: now))
    }

    func testRefreshResponseUpdatesTokensAndExpiryWhilePreservingOtherFields() throws {
        let response = Data(#"{"access_token":"fixture-new","refresh_token":"fixture-rotated","expires_in":28800,"scope":"user:profile user:inference"}"#.utf8)
        let refreshed = try XCTUnwrap(NativeAIUsageDataReader.refreshedClaudeCredential(
            credential(expiresAt: 1), response: response, now: now))
        XCTAssertEqual(refreshed.accessToken, "fixture-new")

        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: refreshed.credential) as? [String: Any])
        let oauth = try XCTUnwrap(root["claudeAiOauth"] as? [String: Any])
        XCTAssertEqual(oauth["accessToken"] as? String, "fixture-new")
        XCTAssertEqual(oauth["refreshToken"] as? String, "fixture-rotated")
        XCTAssertEqual((oauth["expiresAt"] as? NSNumber)?.int64Value, Int64((now.timeIntervalSince1970 + 28_800) * 1_000))
        XCTAssertEqual(oauth["scopes"] as? [String], ["user:profile", "user:inference"])
        XCTAssertEqual(oauth["subscriptionType"] as? String, "max")
        XCTAssertEqual((root["mcpOAuth"] as? [String: Any])?["kept"] as? Bool, true)
        XCTAssertFalse(NativeAIUsageDataReader.claudeTokenNeedsRefresh(refreshed.credential, now: now))
    }

    func testRefreshWithoutRotatedTokenKeepsExistingRefreshToken() throws {
        let response = Data(#"{"access_token":"fixture-new","expires_in":3600}"#.utf8)
        let refreshed = try XCTUnwrap(NativeAIUsageDataReader.refreshedClaudeCredential(
            credential(expiresAt: 1), response: response, now: now))
        let oauth = try XCTUnwrap((JSONSerialization.jsonObject(with: refreshed.credential) as? [String: Any])?["claudeAiOauth"] as? [String: Any])
        XCTAssertEqual(oauth["refreshToken"] as? String, "fixture-refresh")
    }

    func testErrorResponsesDoNotProduceCredentials() {
        for text in [#"{"error":"invalid_grant"}"#, #"{"access_token":"  "}"#, "<html>error</html>"] {
            XCTAssertNil(NativeAIUsageDataReader.refreshedClaudeCredential(
                credential(expiresAt: 1), response: Data(text.utf8), now: now), text)
        }
    }

    func testKeychainAccountAttributeIsReadFromAttributeListing() {
        let listing = """
        keychain: "/Users/fixture/Library/Keychains/login.keychain-db"
        attributes:
            "acct"<blob>="fixture-user"
            "svce"<blob>="Claude Code-credentials"
        """
        XCTAssertEqual(NativeAIUsageDataReader.keychainAccountAttribute(listing), "fixture-user")
        XCTAssertNil(NativeAIUsageDataReader.keychainAccountAttribute(#"    "acct"<blob>=<NULL>"#))
    }

    func testKeychainAddCommandKeepsSecretOutOfPlainTextAndRejectsUnsafeNames() throws {
        let secret = Data(#"{"claudeAiOauth":{"refreshToken":"fixture-secret"}}"#.utf8)
        let command = try XCTUnwrap(NativeAIUsageDataReader.keychainAddCommand(
            account: "fixture-user", service: "Claude Code-credentials", credential: secret))
        XCTAssertFalse(command.contains("fixture-secret"))
        XCTAssertTrue(command.hasPrefix(#"add-generic-password -U -a "fixture-user" -s "Claude Code-credentials" -X "#))
        XCTAssertTrue(command.hasSuffix("\n"))
        XCTAssertEqual(command.split(separator: "\n").count, 1)
        let hex = secret.map { String(format: "%02x", $0) }.joined()
        XCTAssertTrue(command.contains(" -X \(hex)"))
        for bad in ["a\"b", "a\\b", "a\nb", "a'b", ""] {
            XCTAssertNil(NativeAIUsageDataReader.keychainAddCommand(account: bad, service: "svc", credential: secret))
            XCTAssertNil(NativeAIUsageDataReader.keychainAddCommand(account: "acct", service: bad, credential: secret))
        }
    }
}
