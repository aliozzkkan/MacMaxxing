import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
final class PackageUpdateConsentTests: LocalizedTestCase {
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!
    private let id = WidgetPackageID(rawValue: UpdateTestKit.communityID)

    override func setUp() {
        super.setUp()
        defaults = InMemoryTestDefaults()
    }

    private func gate() -> (PackageConsentGate, WidgetPermissionStore) {
        let permissions = WidgetPermissionStore(defaults: defaults)
        return (PackageConsentGate(permissions: permissions, permissionCategories: { [:] }), permissions)
    }

    private func manifest(capabilities: [String], hosts: [String]) throws -> (WidgetPackageV2Manifest, Data) {
        let data = try UpdateTestKit.packageData(id: UpdateTestKit.communityID, version: "2.0.0", capabilities: capabilities, hosts: hosts)
        return (try WidgetPackageDocument.decode(data).upgradedEnvelope().manifest, data)
    }

    func testUpdateRequestListsOnlyNewCapabilitiesAndHosts() throws {
        let (gate, permissions) = gate()
        permissions.save(WidgetPackageGrant(
            packageID: id, version: "1.0.0", capabilities: ["demo.alpha"], networkHosts: ["a.example.com"],
            grantedAt: Date(timeIntervalSince1970: 0)
        ))
        let (manifest, data) = try manifest(capabilities: ["demo.alpha", "demo.beta"], hosts: ["a.example.com", "b.example.com"])
        let entry = UpdateTestKit.entry(
            id: UpdateTestKit.communityID, version: "2.0.0", data: data, capabilities: ["demo.alpha", "demo.beta"],
            hosts: ["a.example.com", "b.example.com"], notes: ["tr": "Yeni sürüm", "en": "New version"]
        )
        let request = gate.requestForUpdating(entry: entry, manifest: manifest, languages: ["en"])
        XCTAssertEqual(request.newCapabilities.map(\.name), ["demo.beta"])
        XCTAssertEqual(request.newHosts, ["b.example.com"])
        XCTAssertEqual(request.grantedCapabilityNames, ["demo.beta"])
        XCTAssertEqual(request.releaseNotes, "New version")
        XCTAssertTrue(request.isUpdate)
        XCTAssertEqual(request.origin, .community)
    }

    func testUpdateWithoutNewPermissionsStillNeedsUserTap() throws {
        let (gate, permissions) = gate()
        permissions.save(WidgetPackageGrant(
            packageID: id, version: "1.0.0", capabilities: ["demo.alpha"], networkHosts: [], grantedAt: Date(timeIntervalSince1970: 0)
        ))
        let (manifest, data) = try manifest(capabilities: ["demo.alpha"], hosts: [])
        let entry = UpdateTestKit.entry(id: UpdateTestKit.communityID, version: "2.0.0", data: data, capabilities: ["demo.alpha"])
        let request = gate.requestForUpdating(entry: entry, manifest: manifest, languages: ["tr"])
        XCTAssertTrue(request.newCapabilities.isEmpty)
        XCTAssertTrue(request.newHosts.isEmpty)
        XCTAssertTrue(request.isUpdate, "the update sheet is still shown; nothing installs until the user taps Güncelle")
        XCTAssertNil(permissions.grant(for: id)?.capabilities.subtracting(["demo.alpha"]).first)
    }
}
