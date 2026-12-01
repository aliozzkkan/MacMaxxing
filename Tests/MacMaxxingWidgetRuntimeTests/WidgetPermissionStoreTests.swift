import Foundation
import MacMaxxingCore
@testable import MacMaxxingWidgetRuntime
import XCTest

final class WidgetPermissionStoreTests: XCTestCase {
    private let id = WidgetPackageID(rawValue: "com.example.demo")

    private func makeStore() -> WidgetPermissionStore {
        WidgetPermissionStore(defaults: InMemoryTestDefaults(suiteName: UUID().uuidString)!)
    }

    private func manifest(caps: [String], hosts: [String] = []) -> WidgetPackageV2Manifest {
        WidgetPackageV2Manifest(
            id: id, version: "1.0.0",
            author: WidgetPackageAuthor(name: "T"),
            presentation: WidgetPackagePresentation(title: "Demo", summary: "d", category: "x", systemImageName: "star", defaultSize: .twoByThree, allowedSizes: [.twoByThree]),
            capabilities: caps.map { WidgetCapabilityRequirement(name: $0, version: 1) },
            allowedNetworkHosts: hosts
        )
    }

    func testSaveGrantRevokeRoundTrip() {
        let store = makeStore()
        let grant = WidgetPackageGrant(packageID: id, version: "1.0.0", capabilities: ["a"], networkHosts: ["x.com"], grantedAt: Date(timeIntervalSince1970: 100))
        XCTAssertNil(store.grant(for: id))
        store.save(grant)
        XCTAssertEqual(store.grant(for: id), grant)
        store.revoke(id)
        XCTAssertNil(store.grant(for: id))
    }

    func testGrantsPersistAcrossStoreInstances() {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let grant = WidgetPackageGrant(packageID: id, version: "1", capabilities: [], networkHosts: [], grantedAt: Date(timeIntervalSince1970: 5))
        WidgetPermissionStore(defaults: defaults).save(grant)
        XCTAssertEqual(WidgetPermissionStore(defaults: defaults).grant(for: id), grant)
    }

    func testNewRequestsListsOnlyAdditions() {
        let store = makeStore()
        store.save(WidgetPackageGrant(packageID: id, version: "1", capabilities: ["system.health"], networkHosts: ["a.com"], grantedAt: Date()))
        let result = store.newRequests(in: manifest(caps: ["system.health", "calendar.events"], hosts: ["a.com", "b.com"]))
        XCTAssertEqual(result.capabilities, ["calendar.events"])
        XCTAssertEqual(result.hosts, ["b.com"])
    }

    func testNewRequestsWithoutGrantListsEverything() {
        let result = makeStore().newRequests(in: manifest(caps: ["a"], hosts: ["h.com"]))
        XCTAssertEqual(result.capabilities, ["a"])
        XCTAssertEqual(result.hosts, ["h.com"])
    }
}
