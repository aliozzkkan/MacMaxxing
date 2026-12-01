import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private struct CountingNetwork: PackageWidgetNetwork {
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var _count = 0
        var count: Int { lock.withLock { _count } }
        func record() { lock.withLock { _count += 1 } }
    }

    var log = Log()
    func fetch(_ request: WidgetFetchRequest, allowedHosts: [String]) async throws -> WidgetFetchResponse {
        log.record()
        return WidgetFetchResponse(status: 200, body: #"{"primaryText":"Canlı"}"#)
    }
}

private final class ConsentCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.calendar"
    static let version = 1
    static let permission: WidgetPackageCapability? = .calendar
    func start() async {}
    func stop() async {}
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .null }
}

@MainActor
final class PackageUnavailableTileTests: LocalizedTestCase {
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!
    nonisolated(unsafe) private var storageDirectory: URL!
    private let instanceWidget = DashboardWidgetID.package(PackageWidgetTestFixture.packageID)
    private let hostURL = URL(string: "https://data.example.com/widget.json")!

    override func setUp() {
        super.setUp()
        defaults = InMemoryTestDefaults()
        storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnavailableTile-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: storageDirectory)
        super.tearDown()
    }

    private func makeHost(
        registry: WidgetCapabilityRegistry = WidgetCapabilityRegistry(),
        network: any PackageWidgetNetwork = CountingNetwork(),
        categories: [String: WidgetPackageCapability] = [:]
    ) -> PackageWidgetHost {
        PackageWidgetHost(
            registry: registry,
            permissions: WidgetPermissionStore(defaults: defaults),
            network: network,
            storage: PackageWidgetStorage(directory: storageDirectory),
            languages: { ["tr"] },
            permissionCategories: { categories }
        )
    }

    private func waitUntil(_ message: String, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            if Date() > deadline { return XCTFail("Timed out: \(message)") }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private func hostPackage(version: String = "1.0.0") -> InstalledPackageRecord {
        PackageWidgetTestFixture.record(PackageWidgetTestFixture.envelope(
            version: version, script: nil, legacySource: .httpJSON(url: hostURL), allowedNetworkHosts: ["data.example.com"]
        ))
    }

    func testHostBearingPackageWithoutGrantShowsPermissionTileAndNeverFetches() async {
        let network = CountingNetwork()
        let host = makeHost(network: network)
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        host.sync(pages: [page], records: [hostPackage()], settings: [:])
        XCTAssertEqual(host.tiles[instance]?.unavailable, .needsPermission(capabilities: [], hosts: ["data.example.com"]))
        XCTAssertNil(host.instances[instance])
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(network.log.count, 0)
        host.stopAll()
    }

    func testGrantingFromTileStartsInstance() async {
        let host = makeHost()
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        let record = hostPackage()
        host.sync(pages: [page], records: [record], settings: [:])
        var reviewed: WidgetPackageID?
        host.onReviewPermissions = { reviewed = $0 }
        host.requestPermissionReview(for: PackageWidgetTestFixture.packageID)
        XCTAssertEqual(reviewed, PackageWidgetTestFixture.packageID)

        // The existing consent flow grants what the tile named, then rebinds.
        let permissions = WidgetPermissionStore(defaults: defaults)
        let gate = PackageConsentGate(permissions: permissions, permissionCategories: { [:] }, onGrantsChanged: { host.refreshGrants() })
        let request = gate.requestForAdding(record.envelope.manifest)
        XCTAssertEqual(request?.newHosts, ["data.example.com"])
        gate.approve(request!)

        XCTAssertNotNil(host.instances[instance])
        await waitUntil("polled state arrived") { host.tiles[instance]?.state["primaryText"] == .string("Canlı") }
        XCTAssertNil(host.tiles[instance]?.unavailable)
        host.stopAll()
    }

    func testBundledVersionBumpWithNewCapabilityShowsPermissionTile() async {
        let permissions = WidgetPermissionStore(defaults: defaults)
        let id = PackageWidgetTestFixture.packageID
        permissions.save(WidgetPackageGrant(packageID: id, version: "1.0.0", capabilities: [], networkHosts: [], grantedAt: Date()))
        let registry = WidgetCapabilityRegistry()
        await registry.register(ConsentCapability())
        let host = makeHost(registry: registry, categories: [ConsentCapability.name: .calendar])
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)

        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(PackageWidgetTestFixture.envelope(version: "1.0.0"), origin: .bundled)], settings: [:])
        XCTAssertNil(host.tiles[instance]?.unavailable)

        let bumped = PackageWidgetTestFixture.envelope(
            version: "1.1.0",
            capabilities: [WidgetCapabilityRequirement(name: ConsentCapability.name, version: 1)]
        )
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(bumped, origin: .bundled)], settings: [:])
        XCTAssertEqual(host.tiles[instance]?.unavailable, .needsPermission(capabilities: [ConsentCapability.name], hosts: []))
        XCTAssertNil(host.instances[instance])
        host.stopAll()
    }

    func testHostUpdateRequiredTileNamesUpdateNeed() async {
        let host = makeHost()
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        let envelope = PackageWidgetTestFixture.envelope(capabilities: [WidgetCapabilityRequirement(name: "future.thing", version: 3)])
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        await waitUntil("support check finished") { host.tiles[instance]?.unavailable == .hostUpdateRequired(["future.thing"]) }
        XCTAssertNil(host.instances[instance])

        let copy = PackageUnavailableCopy(.hostUpdateRequired(["future.thing"]), languages: ["tr"])
        XCTAssertEqual(copy.title, L10n.tr("MacMaxxing güncellemesi gerekiyor"))
        XCTAssertTrue(copy.detail?.contains("future.thing") == true)
        XCTAssertFalse(copy.offersPermissionReview)
        host.stopAll()
    }

    func testUnavailableCopyPerReason() {
        let permission = PackageUnavailableCopy(.needsPermission(capabilities: ["calendar"], hosts: ["a.example.com"]), languages: ["tr"])
        XCTAssertTrue(permission.offersPermissionReview)
        XCTAssertTrue(permission.detail?.contains("a.example.com") == true)

        let revocation = WidgetRevocation(
            id: PackageWidgetTestFixture.packageID, versions: ["*"],
            reason: ["en": "Unsafe", "tr": "Güvensiz"], revokedAt: Date(timeIntervalSince1970: 0)
        )
        XCTAssertEqual(PackageUnavailableCopy(.revoked(revocation), languages: ["tr-TR"]).detail, "Güvensiz")
        XCTAssertEqual(PackageUnavailableCopy(.revoked(revocation), languages: ["de"]).detail, "Unsafe")
        XCTAssertFalse(PackageUnavailableCopy(.revoked(revocation), languages: ["en"]).offersPermissionReview)
    }
}
