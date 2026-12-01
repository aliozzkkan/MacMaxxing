import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
@testable import MacMaxxingApp
import XCTest

private final class ReportBox: @unchecked Sendable {
    private let lock = NSLock()
    private var report = WidgetCheckReport()
    var value: WidgetCheckReport {
        get { lock.withLock { report } }
        set { lock.withLock { report = newValue } }
    }
}

@MainActor
final class WidgetFileInstallerTests: LocalizedTestCase {
    nonisolated(unsafe) private var root: URL!
    private var store: WidgetPackageStore!
    private var catalog: StubUpdateCatalog!
    private var consent: PackageConsentGate!
    private var permissions: WidgetPermissionStore!
    private var developerMode = false
    private var revoked: WidgetRevocation?
    private let checkReport = ReportBox()

    private let communityID = "community.example.file-widget"

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetFile-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Files"), withIntermediateDirectories: true)
        store = WidgetPackageStore(
            rootURL: root.appendingPathComponent("Widgets", isDirectory: true),
            supportsCapability: { $0.name != "unsupported.thing" }, hostVersion: "1.2.0", log: { _ in }
        )
        catalog = StubUpdateCatalog()
        permissions = WidgetPermissionStore(defaults: InMemoryTestDefaults())
        consent = PackageConsentGate(permissions: permissions, permissionCategories: { [:] })
        developerMode = false
        revoked = nil
        checkReport.value = WidgetCheckReport()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func makeInstaller() -> WidgetFileInstaller {
        let box = checkReport
        return WidgetFileInstaller(
            catalog: catalog,
            store: store,
            consent: consent,
            developerModeEnabled: { [unowned self] in developerMode },
            revocation: { [unowned self] _, _ in revoked },
            checks: { _ in box.value }
        )
    }

    @discardableResult
    private func writeFile(_ data: Data, named name: String = "widget.mxwidget") throws -> URL {
        let url = root.appendingPathComponent("Files").appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    private func installedRecords() async throws -> [InstalledPackageRecord] {
        try await store.installedEnvelopes()
    }

    // MARK: Catalog-matched files

    func testCatalogMatchedFileInstallsLikeACatalogInstallWithoutDeveloperMode() async throws {
        let data = try UpdateTestKit.packageData(id: communityID, version: "1.0.0")
        catalog.publish(UpdateTestKit.entry(id: communityID, version: "1.0.0", data: data), data: data)
        let installer = makeInstaller()
        let file = try writeFile(data)

        await installer.prepare(fileURL: file)

        let pending = try XCTUnwrap(installer.pending)
        XCTAssertEqual(pending.request.origin, .community)
        if case .catalog = pending.trust {} else { XCTFail("a catalog-matched file takes the catalog path") }
        let beforeApproval = try await installedRecords()
        XCTAssertTrue(beforeApproval.isEmpty, "nothing touches the store before approval")

        let ids = await installer.approve()
        XCTAssertEqual(ids.map(\.rawValue), [communityID])
        let records = try await installedRecords()
        XCTAssertEqual(records.map(\.origin), [.community])
        XCTAssertEqual(installer.statusText, L10n.tr("Örnek kuruldu."))
        XCTAssertNil(installer.pending)
    }

    func testOfficialCatalogEntryInstallsAsOfficial() async throws {
        let id = UpdateTestKit.officialID
        let data = try UpdateTestKit.packageData(id: id, version: "1.0.0")
        catalog.publish(UpdateTestKit.entry(id: id, version: "1.0.0", data: data, official: true), data: data)
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(data))
        XCTAssertEqual(installer.pending?.request.origin, .official)
        _ = await installer.approve()

        let records = try await installedRecords()
        XCTAssertEqual(records.map(\.origin), [.official])
        XCTAssertTrue(records.allSatisfy(\.isTrustedOfficial))
    }

    func testSameIDAndVersionWithDifferentBytesIsNotTrustedAsCatalog() async throws {
        let signed = try UpdateTestKit.packageData(id: communityID, version: "1.0.0")
        catalog.publish(UpdateTestKit.entry(id: communityID, version: "1.0.0", data: signed), data: signed)
        let tampered = try UpdateTestKit.packageData(id: communityID, version: "1.0.0", hosts: ["evil.example.com"])
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(tampered))

        XCTAssertNil(installer.pending, "different bytes are a local file and need developer mode")
        XCTAssertEqual(installer.lastError as? WidgetPackageStoreError, .developerModeRequired)
    }

    // MARK: Local, unsigned files

    func testUnsignedFileWithDeveloperModeOffIsRefusedAndNeverWritten() async throws {
        let data = try UpdateTestKit.packageData(id: communityID, version: "1.0.0")
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(data))

        XCTAssertNil(installer.pending)
        XCTAssertEqual(installer.lastError as? WidgetPackageStoreError, .developerModeRequired)
        XCTAssertTrue(installer.offersDeveloperPanel)
        XCTAssertTrue(installer.statusText?.contains(L10n.tr("Yerel veya imzasız widget kurmak için geliştirici modu gerekli.")) == true)
        let records = try await installedRecords()
        XCTAssertTrue(records.isEmpty)
    }

    func testUnsignedFileWithDeveloperModeAsksThenInstallsAsDeveloper() async throws {
        developerMode = true
        let data = try UpdateTestKit.packageData(id: communityID, version: "1.0.0")
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(data))

        let pending = try XCTUnwrap(installer.pending)
        XCTAssertEqual(pending.request.origin, .developer)
        XCTAssertTrue(pending.request.isCommunity, "a local file shows the community warning")
        XCTAssertEqual(pending.trust, .local)
        let beforeApproval = try await installedRecords()
        XCTAssertTrue(beforeApproval.isEmpty)

        let ids = await installer.approve()
        XCTAssertEqual(ids.map(\.rawValue), [communityID])
        let records = try await installedRecords()
        XCTAssertEqual(records.map(\.origin), [.developer])
        XCTAssertFalse(records[0].isTrustedOfficial)
    }

    func testDeveloperModeSwitchedOffWhileTheSheetIsOpenBlocksTheInstall() async throws {
        developerMode = true
        let installer = makeInstaller()
        await installer.prepare(fileURL: try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.0.0")))
        XCTAssertNotNil(installer.pending)

        developerMode = false
        let ids = await installer.approve()

        XCTAssertTrue(ids.isEmpty)
        XCTAssertEqual(installer.lastError as? WidgetPackageStoreError, .developerModeRequired)
        let records = try await installedRecords()
        XCTAssertTrue(records.isEmpty)
    }

    func testCancelInstallsNothing() async throws {
        developerMode = true
        let installer = makeInstaller()
        await installer.prepare(fileURL: try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.0.0")))
        XCTAssertNotNil(installer.pending)

        installer.cancel()

        XCTAssertNil(installer.pending)
        let records = try await installedRecords()
        XCTAssertTrue(records.isEmpty)
        let grant = permissions.grant(for: WidgetPackageID(rawValue: communityID))
        XCTAssertNil(grant)
    }

    func testOfficialIDFromALocalFileFollowsTheBuildConfiguration() async throws {
        developerMode = true
        let data = try UpdateTestKit.packageData(id: UpdateTestKit.officialID, version: "1.0.0")
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(data))

        #if DEBUG
        XCTAssertEqual(installer.pending?.request.origin, .developer)
        _ = await installer.approve()
        let records = try await installedRecords()
        XCTAssertEqual(records.map(\.origin), [.developer])
        XCTAssertFalse(records[0].isTrustedOfficial)
        #else
        XCTAssertNil(installer.pending)
        XCTAssertEqual(installer.lastError as? WidgetPackageStoreError, .reservedIdentifier)
        #endif
    }

    // MARK: Refusals

    func testFailingChecksPreventInstallAndShowTheFindings() async throws {
        developerMode = true
        checkReport.value = WidgetCheckReport(findings: [WidgetCheckFinding(code: "capability.unused", message: "Kullanılmayan yetenek")])
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.0.0")))

        XCTAssertNil(installer.pending)
        XCTAssertEqual(installer.lastError as? WidgetFileInstallError, .checksFailed(["Kullanılmayan yetenek"]))
        XCTAssertTrue(installer.statusText?.contains("Kullanılmayan yetenek") == true)
        let records = try await installedRecords()
        XCTAssertTrue(records.isEmpty)
    }

    func testUnsupportedCapabilityAsksForAHostUpdate() async throws {
        developerMode = true
        let data = try UpdateTestKit.packageData(id: communityID, version: "1.0.0", capabilities: ["unsupported.thing"])
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(data))

        XCTAssertNil(installer.pending)
        XCTAssertEqual(installer.lastError as? WidgetPackageStoreError, .hostUpdateRequired(["unsupported.thing"]))
    }

    func testRevokedVersionIsRefused() async throws {
        developerMode = true
        revoked = WidgetRevocation(
            id: WidgetPackageID(rawValue: communityID), versions: ["1.0.0"], reason: ["tr": "x"],
            revokedAt: Date(timeIntervalSince1970: 0)
        )
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.0.0")))

        XCTAssertNil(installer.pending)
        if case .revoked? = installer.lastError as? WidgetPackageStoreError {} else { XCTFail("revoked version must be refused") }
    }

    func testOtherExtensionsAreIgnored() async throws {
        developerMode = true
        let data = try UpdateTestKit.packageData(id: communityID, version: "1.0.0")
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(data, named: "widget.json"))
        await installer.prepare(fileURL: try writeFile(data, named: "widget.mxwidget.txt"))

        XCTAssertNil(installer.pending)
        XCTAssertNil(installer.statusText)
        XCTAssertNil(installer.lastError)
    }

    func testExtensionIsCaseInsensitive() async throws {
        developerMode = true
        let installer = makeInstaller()
        await installer.prepare(fileURL: try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.0.0"), named: "WIDGET.MXWIDGET"))
        XCTAssertNotNil(installer.pending)
    }

    func testOversizedFileIsRefusedBeforeReading() async throws {
        developerMode = true
        let big = Data(repeating: 0x20, count: WidgetPackageV2Validator.maximumEnvelopeBytes + 1)
        let installer = makeInstaller()

        await installer.prepare(fileURL: try writeFile(big))

        XCTAssertNil(installer.pending)
        XCTAssertEqual(installer.lastError as? WidgetPackageStoreError, .packageTooLarge)
    }

    func testGarbageFileIsRefused() async throws {
        developerMode = true
        let installer = makeInstaller()
        await installer.prepare(fileURL: try writeFile(Data("not json".utf8)))
        XCTAssertNil(installer.pending)
        XCTAssertEqual(installer.lastError as? WidgetFileInstallError, .unreadable)
    }

    // MARK: Queue

    func testSeveralFilesAreHandledOneAfterAnother() async throws {
        developerMode = true
        let first = try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.0.0"), named: "a.mxwidget")
        let second = try writeFile(try UpdateTestKit.packageData(id: UpdateTestKit.otherID, version: "1.0.0"), named: "b.mxwidget")
        let installer = makeInstaller()

        await installer.prepare(fileURL: first)
        await installer.prepare(fileURL: second)
        XCTAssertEqual(installer.pending?.request.manifest.id.rawValue, communityID, "the second file waits for the first")

        _ = await installer.approve()
        for _ in 0..<100 where installer.pending == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(installer.pending?.request.manifest.id.rawValue, UpdateTestKit.otherID)

        installer.cancel()
        let records = try await installedRecords()
        XCTAssertEqual(records.map(\.envelope.manifest.id.rawValue), [communityID])
    }

    func testReplacingAnInstalledPackageKeepsThePreviousVersion() async throws {
        developerMode = true
        let installer = makeInstaller()
        await installer.prepare(fileURL: try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.0.0"), named: "v1.mxwidget"))
        _ = await installer.approve()
        await installer.prepare(fileURL: try writeFile(try UpdateTestKit.packageData(id: communityID, version: "1.1.0"), named: "v2.mxwidget"))
        _ = await installer.approve()

        let records = try await installedRecords()
        XCTAssertEqual(records.map(\.envelope.manifest.version), ["1.1.0"])
        XCTAssertEqual(records.first?.previousVersion, "1.0.0")
    }
}
