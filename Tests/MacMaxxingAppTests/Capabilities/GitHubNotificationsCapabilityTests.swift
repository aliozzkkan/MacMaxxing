import Foundation
import XCTest
@testable import MacMaxxingApp
import MacMaxxingCore
import MacMaxxingWidgetRuntime

final class GitHubNotificationsCapabilityTests: LocalizedTestCase {
    private static func page(_ range: Range<Int>) -> String {
        let items = range.map {
            #"{"id":"\#($0)","reason":"subscribed","subject":{"title":"T\#($0)","url":"https://api.github.com/repos/a/b/issues/\#($0)"},"repository":{"full_name":"a/b"}}"#
        }
        return "[" + items.joined(separator: ",") + "]"
    }

    func testSignedOutOnlyWhenNoGitHubLogin() async throws {
        let signedOut = ScriptedProcessRunner { _, _ in nil }
        let result = await GitHubNotificationsCapability(runner: signedOut, executable: { "/x/gh" }).latestSnapshot()
        XCTAssertEqual(result.status, "signedOut")
        XCTAssertTrue(signedOut.calls.contains(["/x/gh", "auth", "token", "--hostname", "github.com"]))

        let offline = ScriptedProcessRunner { _, arguments in arguments.first == "auth" ? "token-value\n" : nil }
        let failed = await GitHubNotificationsCapability(runner: offline, executable: { "/x/gh" }).latestSnapshot()
        XCTAssertEqual(failed.status, "failed", "a login exists, so a failed call is not signed out")
    }

    func testHealthyPollSpawnsOnlyOneProcess() async throws {
        let runner = ScriptedProcessRunner { _, _ in Self.page(0..<3) }
        let capability = GitHubNotificationsCapability(runner: runner, executable: { "/x/gh" })
        _ = await capability.latestSnapshot()
        XCTAssertEqual(runner.calls.count, 1)
        XCTAssertFalse(runner.calls.flatMap { $0 }.contains("auth"))
    }

    func testUnreadCountIsCappedAtTwoHundred() async throws {
        let runner = ScriptedProcessRunner { _, arguments in
            arguments.contains("page=1") ? Self.page(0..<100) : Self.page(100..<200)
        }
        let capability = GitHubNotificationsCapability(runner: runner, executable: { "/x/gh" })
        let result = try await capability.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(result["unread"], .number(200))
        XCTAssertEqual(result["capped"], .bool(true))
        guard case .array(let items)? = result["items"] else { return XCTFail("items") }
        XCTAssertEqual(items.count, GitHubNotificationsCapability.maximumItems)
        XCTAssertEqual(runner.calls.count, 2, "pagination stops at the cap")

        let short = ScriptedProcessRunner { _, arguments in
            arguments.contains("page=1") ? Self.page(0..<100) : Self.page(100..<130)
        }
        let partial = await GitHubNotificationsCapability(runner: short, executable: { "/x/gh" }).latestSnapshot()
        XCTAssertEqual(partial.notifications.count, 130)
        XCTAssertFalse(partial.capped)
    }

    func testSnapshotIsCachedForTheTTL() async throws {
        let clock = LockedDate(Date(timeIntervalSince1970: 1_000))
        let runner = ScriptedProcessRunner { _, _ in Self.page(0..<2) }
        let capability = GitHubNotificationsCapability(runner: runner, executable: { "/x/gh" }, now: { clock.value })
        _ = await capability.latestSnapshot()
        _ = await capability.latestSnapshot()
        XCTAssertEqual(runner.calls.count, 1)
        clock.value = clock.value.addingTimeInterval(GitHubNotificationsCapability.cacheTTL + 1)
        _ = await capability.latestSnapshot()
        XCTAssertEqual(runner.calls.count, 2)
    }

    func testExecutableResolutionUsesCommonLocationsThenLoginShell() {
        let home = "/Users/t"
        let mise = "\(home)/.local/share/mise/shims/gh"
        XCTAssertEqual(
            GitHubNotificationsCapability.resolveExecutable(
                home: home, isExecutable: { $0 == mise }, loginShellLookup: { XCTFail("not needed"); return nil }
            ), mise
        )
        XCTAssertEqual(
            GitHubNotificationsCapability.resolveExecutable(
                home: home, isExecutable: { $0 == "/custom/gh" }, loginShellLookup: { "noise\n/custom/gh\n" }
            ), "/custom/gh"
        )
        XCTAssertNil(GitHubNotificationsCapability.resolveExecutable(
            home: home, isExecutable: { _ in false }, loginShellLookup: { "/custom/gh" }
        ))
    }

    func testCIReasonIsLabelledAsActivity() {
        XCTAssertEqual(GitHubNotificationsCapability.group(of: "ci_activity").key, "ci")
        XCTAssertNotEqual(GitHubNotificationsCapability.groupLabel("ci"), "Başarısız CI")
    }
}

private final class LockedDate: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Date
    init(_ date: Date) { stored = date }
    var value: Date {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
