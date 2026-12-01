import Combine
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
final class WidgetRevocationGateTests: LocalizedTestCase {
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!
    nonisolated(unsafe) private var storageDirectory: URL!
    private let instanceWidget = DashboardWidgetID.package(PackageWidgetTestFixture.packageID)

    override func setUp() {
        super.setUp()
        defaults = InMemoryTestDefaults()
        storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RevocationGate-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: storageDirectory)
        super.tearDown()
    }

    private func revocation(versions: [String]) -> WidgetRevocation {
        WidgetRevocation(
            id: PackageWidgetTestFixture.packageID, versions: versions,
            reason: ["en": "Unsafe", "tr": "Güvensiz"], revokedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func list(_ revoked: [WidgetRevocation], sequence: Int = 1) -> WidgetRevocationList {
        WidgetRevocationList(sequence: sequence, generatedAt: Date(timeIntervalSince1970: 0), keyID: "00000000", revoked: revoked)
    }

    private func makeHost(gate: WidgetRevocationGate) -> PackageWidgetHost {
        PackageWidgetHost(
            registry: WidgetCapabilityRegistry(),
            permissions: WidgetPermissionStore(defaults: defaults),
            storage: PackageWidgetStorage(directory: storageDirectory),
            languages: { ["tr"] },
            revocations: gate
        )
    }

    private func waitUntil(_ message: String, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            if Date() > deadline { return XCTFail("Timed out: \(message)") }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testGateAnswersPerVersionAndPublishesChanges() {
        let gate = WidgetRevocationGate()
        var changes = 0
        let cancellable = gate.changes.sink { changes += 1 }
        let id = PackageWidgetTestFixture.packageID
        XCTAssertNil(gate.revocation(for: id, version: "1.0.0"))
        gate.update(list([revocation(versions: ["1.0.0"])]))
        XCTAssertNotNil(gate.revocation(for: id, version: "1.0.0"))
        gate.update(list([revocation(versions: ["1.0.0"])]))
        XCTAssertEqual(changes, 1, "An unchanged list is not a change")
        gate.update(nil)
        XCTAssertNil(gate.revocation(for: id, version: "1.0.0"))
        XCTAssertEqual(changes, 2)
        cancellable.cancel()
    }

    func testRevokedVersionOnlyBlocksThatVersion() {
        let gate = WidgetRevocationGate()
        gate.update(list([revocation(versions: ["2.0.0"])]))
        let id = PackageWidgetTestFixture.packageID
        XCTAssertNil(gate.revocation(for: id, version: "1.0.0"))
        XCTAssertNotNil(gate.revocation(for: id, version: "2.0.0"))
        gate.update(list([revocation(versions: ["*"])], sequence: 2))
        XCTAssertNotNil(gate.revocation(for: id, version: "1.0.0"))
    }

    func testRevocationDisablesRunningInstanceAndKeepsPlacement() async {
        let gate = WidgetRevocationGate()
        let host = makeHost(gate: gate)
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        let settings: [String: [String: JSONValue]] = [instance.storageKey: ["mode": .string("b")]]
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record()], settings: settings)
        XCTAssertNotNil(host.instances[instance])

        let blocked = revocation(versions: ["1.0.0"])
        gate.update(list([blocked]))
        XCTAssertNil(host.instances[instance], "The running instance stops")
        XCTAssertEqual(host.tiles[instance]?.unavailable, .revoked(blocked))
        XCTAssertEqual(page.visibleWidgets, [instanceWidget], "Placement data is untouched")
        XCTAssertEqual(settings[instance.storageKey]?["mode"], .string("b"))
        host.stopAll()
    }

    func testUnrevokedPackageResumesOnNextRefresh() async {
        let gate = WidgetRevocationGate()
        gate.update(list([revocation(versions: ["*"])]))
        let host = makeHost(gate: gate)
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record()], settings: [:])
        XCTAssertNil(host.instances[instance])
        guard case .revoked? = host.tiles[instance]?.unavailable else { return XCTFail("expected revoked tile") }

        gate.update(list([], sequence: 2))
        XCTAssertNotNil(host.instances[instance])
        await waitUntil("instance running") { host.tiles[instance]?.status == .running }
        XCTAssertNil(host.tiles[instance]?.unavailable)
        host.stopAll()
    }

    func testRollbackToNonRevokedPreviousVersionClearsRevokedState() async {
        let gate = WidgetRevocationGate()
        gate.update(list([revocation(versions: ["2.0.0"])]))
        let host = makeHost(gate: gate)
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(PackageWidgetTestFixture.envelope(version: "2.0.0"))], settings: [:])
        guard case .revoked? = host.tiles[instance]?.unavailable else { return XCTFail("2.0.0 is revoked") }

        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(PackageWidgetTestFixture.envelope(version: "1.0.0"))], settings: [:])
        XCTAssertNil(host.tiles[instance]?.unavailable)
        XCTAssertNotNil(host.instances[instance])
        host.stopAll()
    }
}
