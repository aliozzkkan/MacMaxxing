import Darwin
import XCTest
@testable import MacMaxxingNetworkGuardShared

final class NetworkGuardSharedTests: XCTestCase {
    func testHelperBelongsToOutermostApp() {
        let path = "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        XCTAssertEqual(NetworkAppIdentity.outermostAppBundle(forExecutablePath: path)?.path, "/Applications/Google Chrome.app")
        let identity = NetworkAppIdentity.resolve(executablePath: path, processName: "Google Chrome He") { _ in ("com.google.Chrome", "Google Chrome") }
        XCTAssertEqual(identity, NetworkAppIdentity(id: "com.google.Chrome", name: "Google Chrome", bundleURL: URL(fileURLWithPath: "/Applications/Google Chrome.app", isDirectory: true)))
    }

    func testDaemonKeepsProcessName() {
        let identity = NetworkAppIdentity.resolve(executablePath: "/usr/sbin/mDNSResponder", processName: "mDNSResponder") { _ in (nil, nil) }
        XCTAssertEqual(identity.id, "mDNSResponder")
        XCTAssertNil(identity.bundleURL)
    }

    func testSignedHelperKeepsAppIdentityButForgedPlistDoesNot() {
        let helper = "/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"
        let info: (URL) -> (id: String?, name: String?) = { _ in ("com.google.Chrome", "Google Chrome") }
        let signedHelper = NetworkAppIdentity.resolve(
            executablePath: helper, processName: "h",
            signing: CodeSigningInfo(identifier: "com.google.Chrome.helper", teamIdentifier: "EQHXZ8M8AV"), bundleInfo: info
        )
        XCTAssertEqual(signedHelper.id, "com.google.Chrome")
        let forgedInfo: (URL) -> (id: String?, name: String?) = { _ in ("com.local.MacMaxxing", "MacMaxxing") }
        let forged = NetworkAppIdentity.resolve(
            executablePath: "/tmp/X.app/Contents/MacOS/evil", processName: "evil",
            signing: CodeSigningInfo(identifier: "evil", teamIdentifier: nil), bundleInfo: forgedInfo
        )
        XCTAssertEqual(forged.id, "evil")
    }

    func testUnsignedProcessOutsideAdminLocationsCannotClaimBundleId() {
        let info: (URL) -> (id: String?, name: String?) = { _ in ("com.local.MacMaxxing", "MacMaxxing") }
        let planted = NetworkAppIdentity.resolve(
            executablePath: "/tmp/X.app/Contents/MacOS/evil", processName: "evil", signing: nil, bundleInfo: info
        )
        XCTAssertEqual(planted.id, "evil")
        XCTAssertNil(planted.bundleURL)
        let legacy = NetworkAppIdentity.resolve(
            executablePath: "/Applications/Old.app/Contents/MacOS/Old", processName: "Old", signing: nil, bundleInfo: info
        )
        XCTAssertEqual(legacy.id, "com.local.MacMaxxing")
    }

    func testHostRequirementNeedsTeamIdentifier() {
        XCTAssertNil(CodeSignature.hostRequirement(bundleIdentifier: "com.local.MacMaxxing", team: nil))
        XCTAssertNil(CodeSignature.hostRequirement(bundleIdentifier: "com.local.MacMaxxing", team: "A\" or true"))
        XCTAssertEqual(
            CodeSignature.hostRequirement(bundleIdentifier: "com.local.MacMaxxing", team: "ABCDE12345"),
            "identifier \"com.local.MacMaxxing\" and anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\""
        )
    }

    func testAuditTokenIdentityDistinguishesExec() {
        func data(pid: UInt32, version: UInt32) -> Data {
            var token = audit_token_t()
            token.val.5 = pid
            token.val.7 = version
            return withUnsafeBytes(of: &token) { Data($0) }
        }
        let first = AuditTokenIdentity(data: data(pid: 4242, version: 3))
        let reexec = AuditTokenIdentity(data: data(pid: 4242, version: 4))
        XCTAssertEqual(first?.pid, 4242)
        XCTAssertNotEqual(first, reexec)
        XCTAssertNil(AuditTokenIdentity(data: Data([1, 2, 3])))
    }

    func testEmptyRulesAreDropped() throws {
        var rules = NetworkGuardRules()
        rules.set(NetworkGuardRule(blocked: true), for: "a")
        rules.set(NetworkGuardRule(limitKBps: 512), for: "b")
        rules.set(NetworkGuardRule(), for: "a")
        XCTAssertEqual(rules.apps.keys.sorted(), ["b"])
        XCTAssertTrue(rules.needsProxy)
        XCTAssertEqual(try NetworkGuardRules.decode(rules.encoded()), rules)
    }

    func testMachServiceNameIsReadFromInfoPlist() {
        XCTAssertEqual(NetworkGuardIdentifiers.machServiceName(in: ["NetworkExtension": ["NEMachServiceName": "T.x"]]), "T.x")
        XCTAssertNil(NetworkGuardIdentifiers.machServiceName(in: [:]))
    }

    func testTokenBucketDelaysOverLimit() {
        let clock = Clock()
        let bucket = TokenBucket(bytesPerSecond: 1000, now: { clock.value })
        XCTAssertEqual(bucket.reserve(1000), 0)
        XCTAssertEqual(bucket.reserve(500), 0.5, accuracy: 0.0001)
        clock.value = 1.5
        XCTAssertEqual(bucket.reserve(1000), 0, accuracy: 0.0001)
    }
}

private final class Clock: @unchecked Sendable {
    var value: TimeInterval = 0
}
