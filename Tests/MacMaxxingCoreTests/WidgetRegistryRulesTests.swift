import Foundation
import MacMaxxingCore
import XCTest

final class WidgetRegistryRulesTests: LocalizedTestCase {
    private let id = WidgetPackageID(rawValue: "community.alice.clock")
    private var registry: [String: WidgetRegistryEntry] {
        ["community.alice.clock": WidgetRegistryEntry(owner: "alice", official: false, bundled: false)]
    }

    private func check(
        id: WidgetPackageID? = nil,
        version: String = "1.1.0",
        submitter: String = "alice",
        registry: [String: WidgetRegistryEntry]? = nil,
        published: (version: String, sha256: String)? = nil,
        sha: String = "aaa"
    ) -> [WidgetCheckFinding] {
        WidgetRegistryRules.check(
            id: id ?? self.id, version: version, submitter: submitter,
            registry: registry ?? self.registry, published: published, candidateSHA256: sha
        )
    }

    func testSecondAccountCannotPublishExistingID() {
        let findings = check(submitter: "mallory")
        XCTAssertEqual(findings.map(\.code), ["registry.idOwned"])
    }

    func testCommunityCannotUseOfficialPrefix() {
        let official = WidgetPackageID(rawValue: "app.macmaxxing.fake")
        XCTAssertEqual(check(id: official, submitter: "mallory", registry: [:]).map(\.code), ["registry.officialPrefix"])
    }

    func testOfficialPrefixAllowedForOwnerOnly() {
        let official = WidgetPackageID(rawValue: "app.macmaxxing.clock")
        let registry = ["app.macmaxxing.clock": WidgetRegistryEntry(owner: "appnor", official: true, bundled: false)]
        XCTAssertTrue(check(id: official, submitter: "appnor", registry: registry).isEmpty)
        XCTAssertFalse(check(id: official, submitter: "mallory", registry: registry).isEmpty)
    }

    func testNewIDIsClaimedByFirstSubmitter() {
        XCTAssertTrue(check(registry: [:]).isEmpty)
    }

    func testVersionMustIncreaseOverPublished() {
        XCTAssertEqual(check(version: "1.0.0", published: ("1.0.1", "aaa")).map(\.code), ["registry.versionNotIncreasing"])
        XCTAssertEqual(check(version: "1.9.0", published: ("1.10.0", "aaa")).map(\.code), ["registry.versionNotIncreasing"])
        XCTAssertTrue(check(version: "1.10.0", published: ("1.9.0", "aaa")).isEmpty)
    }

    func testSameVersionDifferentBytesRejected() {
        XCTAssertEqual(check(version: "1.0.0", published: ("1.0.0", "bbb"), sha: "aaa").map(\.code), ["registry.versionImmutable"])
    }

    func testSameVersionSameBytesAccepted() {
        XCTAssertTrue(check(version: "1.0.0", published: ("1.0.0", "AAA"), sha: "aaa").isEmpty)
    }
}
