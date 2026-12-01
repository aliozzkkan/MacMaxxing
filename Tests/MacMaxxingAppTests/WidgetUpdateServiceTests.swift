import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// Catalog stub: serves entries and (optionally altered) package bytes without a network.
final class StubUpdateCatalog: WidgetUpdateCatalog, @unchecked Sendable {
    private let lock = NSLock()
    private var _entries: [WidgetCatalogEntry] = []
    private let _revocations: WidgetRevocationList? = nil
    private var _data: [String: Data] = [:]
    private var _failing: Set<String> = []
    private var _alteredAfterFirst: Set<String> = []
    private var _downloads: [String: Int] = [:]

    var downloadCount: Int { lock.withLock { _downloads.values.reduce(0, +) } }

    func publish(_ entry: WidgetCatalogEntry, data: Data) {
        lock.withLock {
            _entries.removeAll { $0.id == entry.id && $0.version == entry.version }
            _entries.append(entry)
            _data[key(entry)] = data
        }
    }

    func fail(_ entry: WidgetCatalogEntry) { lock.withLock { _ = _failing.insert(key(entry)) } }
    func alterBytesAfterFirstDownload(_ entry: WidgetCatalogEntry) { lock.withLock { _ = _alteredAfterFirst.insert(key(entry)) } }

    func snapshot() async -> WidgetCatalogSnapshot? {
        lock.withLock {
            let index = WidgetCatalogIndex(sequence: 1, generatedAt: Date(timeIntervalSince1970: 0), keyID: "00000000", packages: _entries)
            return WidgetCatalogSnapshot(index: index, revocations: _revocations, fetchedAt: Date(timeIntervalSince1970: 0), isStale: false)
        }
    }

    func download(_ entry: WidgetCatalogEntry) async throws -> Data {
        let k = key(entry)
        let result: Data? = lock.withLock {
            _downloads[k, default: 0] += 1
            if _failing.contains(k) { return nil }
            var data = _data[k] ?? Data()
            if _alteredAfterFirst.contains(k), _downloads[k, default: 0] > 1 { data.append(Data(" ".utf8)) }
            return data
        }
        guard let result else { throw CatalogClientError.network }
        return result
    }

    private func key(_ entry: WidgetCatalogEntry) -> String { "\(entry.id.rawValue)@\(entry.version)" }
}

enum UpdateTestKit {
    static let communityID = "com.example.update-fixture"
    static let otherID = "com.example.update-other"
    static let officialID = "app.macmaxxing.update-official"

    static func packageData(
        id: String, version: String, capabilities: [String] = [], hosts: [String] = [], minimumHostVersion: String = "1.0.0"
    ) throws -> Data {
        let node = WidgetViewNode.vstack(spacing: nil, children: [.text("{{state.primaryText}}", style: .value)])
        let envelope = WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: id),
                version: version,
                minimumHostVersion: minimumHostVersion,
                author: WidgetPackageAuthor(name: "Example"),
                presentation: WidgetPackagePresentation(
                    title: "Örnek", summary: "Örnek paket.", category: "Sistem", systemImageName: "heart",
                    defaultSize: .twoByThree, allowedSizes: [.twoByThree, .twoByFour]
                ),
                capabilities: capabilities.map { WidgetCapabilityRequirement(name: $0, version: 1) },
                allowedNetworkHosts: hosts
            ),
            views: ["2x3": node, "2x4": node]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    static func entry(
        id: String, version: String, data: Data, official: Bool = false, capabilities: [String] = [],
        hosts: [String] = [], minimumHostVersion: String = "1.0.0", notes: [String: String] = [:]
    ) -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: id), version: version, packagePath: "packages/\(id)/\(version).mxwidget",
            sha256: WidgetPackageStore.sha256(data), byteCount: data.count, minimumHostVersion: minimumHostVersion,
            title: "Örnek \(id)", summary: "Örnek paket.", category: "Sistem", systemImageName: "heart",
            author: WidgetPackageAuthor(name: "Example"), githubLogin: "example", isOfficial: official,
            sourceURL: URL(string: "https://github.com/example/widget")!, capabilities: capabilities, networkHosts: hosts,
            releaseNotes: notes, previewPaths: [:], publishedAt: Date(timeIntervalSince1970: 0)
        )
    }
}

@MainActor
final class WidgetUpdateServiceTests: LocalizedTestCase {
    nonisolated(unsafe) private var root: URL!
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!
    private var store: WidgetPackageStore!
    private var catalog: StubUpdateCatalog!
    private var permissions: WidgetPermissionStore!
    private var consent: PackageConsentGate!
    private var gate: WidgetRevocationGate!
    private var service: WidgetUpdateService!

    private var id: WidgetPackageID { WidgetPackageID(rawValue: UpdateTestKit.communityID) }

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetUpdate-\(UUID().uuidString)", isDirectory: true)
        defaults = InMemoryTestDefaults()
        store = WidgetPackageStore(
            rootURL: root.appendingPathComponent("Widgets", isDirectory: true),
            supportsCapability: { _ in true }, hostVersion: "1.2.0", log: { _ in }
        )
        catalog = StubUpdateCatalog()
        permissions = WidgetPermissionStore(defaults: defaults)
        consent = PackageConsentGate(permissions: permissions, permissionCategories: { [:] })
        gate = WidgetRevocationGate()
        makeService(languages: ["tr-TR"])
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private func makeService(languages: [String]) {
        service = WidgetUpdateService(
            catalog: catalog, store: store, consent: consent, permissions: permissions, revocations: gate,
            hostVersion: "1.2.0", languages: { languages }, observesNotifications: false
        )
    }

    @discardableResult
    private func install(
        _ version: String, origin: WidgetInstallationOrigin = .community, capabilities: [String] = [], hosts: [String] = []
    ) async throws -> Data {
        try await install(UpdateTestKit.communityID, version, origin: origin, capabilities: capabilities, hosts: hosts)
    }

    @discardableResult
    private func install(
        _ rawID: String, _ version: String, origin: WidgetInstallationOrigin = .community,
        capabilities: [String] = [], hosts: [String] = []
    ) async throws -> Data {
        let data = try UpdateTestKit.packageData(id: rawID, version: version, capabilities: capabilities, hosts: hosts)
        try await store.installEnvelope(data: data, origin: origin, expectedSHA256: nil)
        return data
    }

    @discardableResult
    private func publish(
        _ version: String, capabilities: [String] = [], hosts: [String] = [], minimumHostVersion: String = "1.0.0",
        notes: [String: String] = [:]
    ) throws -> WidgetCatalogEntry {
        try publish(
            UpdateTestKit.communityID, version, capabilities: capabilities, hosts: hosts,
            minimumHostVersion: minimumHostVersion, notes: notes
        )
    }

    @discardableResult
    private func publish(
        _ rawID: String, _ version: String, official: Bool = false, capabilities: [String] = [],
        hosts: [String] = [], minimumHostVersion: String = "1.0.0", notes: [String: String] = [:]
    ) throws -> WidgetCatalogEntry {
        let data = try UpdateTestKit.packageData(
            id: rawID, version: version, capabilities: capabilities, hosts: hosts, minimumHostVersion: minimumHostVersion
        )
        let entry = UpdateTestKit.entry(
            id: rawID, version: version, data: data, official: official, capabilities: capabilities, hosts: hosts,
            minimumHostVersion: minimumHostVersion, notes: notes
        )
        catalog.publish(entry, data: data)
        return entry
    }

    private func installedVersion(_ rawID: String = UpdateTestKit.communityID) async throws -> String? {
        try await store.installedEnvelopes().first { $0.envelope.manifest.id.rawValue == rawID }?.envelope.manifest.version
    }

    private func installedRecord(_ rawID: String = UpdateTestKit.communityID) async throws -> InstalledPackageRecord? {
        try await store.installedEnvelopes().first { $0.envelope.manifest.id.rawValue == rawID }
    }

    private func approvedUpdate(_ offer: WidgetUpdateOffer) async throws {
        let request = try await service.prepare(offer)
        try await service.update(offer, approving: request)
    }

    // MARK: Offers

    func testOfferAppearsForNewerCatalogVersion() async throws {
        try await install("1.0.0")
        try publish("1.1.0")
        await service.refreshOffers()
        XCTAssertEqual(service.availableCount, 1)
        XCTAssertEqual(service.offers.first?.installedVersion, "1.0.0")
        XCTAssertEqual(service.offers.first?.entry.version, "1.1.0")
    }

    func testNoOfferForEqualOrOlderVersion() async throws {
        try await install("1.1.0")
        try publish("1.1.0")
        try publish("1.0.0")
        await service.refreshOffers()
        XCTAssertTrue(service.offers.isEmpty)
    }

    func testOfferHiddenForVersionUserRolledBackFromUntilNewerExists() async throws {
        try await install("1.0.0")
        try await install("2.0.0")
        try publish("2.0.0")
        try await service.rollback(id)
        let awaited1 = try await installedVersion()
        XCTAssertEqual(awaited1, "1.0.0")
        XCTAssertTrue(service.offers.isEmpty, "the version the user rolled back from is not offered again")
        try publish("2.1.0")
        await service.refreshOffers()
        XCTAssertEqual(service.offers.first?.entry.version, "2.1.0")
    }

    func testOfferNeedsHostUpdateWhenMinimumHostNewer() async throws {
        try await install("1.0.0")
        try publish("1.1.0", minimumHostVersion: "9.0.0")
        await service.refreshOffers()
        XCTAssertEqual(service.offers.first?.needsHostUpdate, true)
    }

    func testRevokedPackageGetsNoOffer() async throws {
        try await install("1.0.0")
        try publish("1.1.0")
        gate.update(WidgetRevocationList(
            sequence: 1, generatedAt: Date(timeIntervalSince1970: 0), keyID: "00000000",
            revoked: [WidgetRevocation(id: id, versions: ["1.1.0"], reason: ["en": "Unsafe"], revokedAt: Date(timeIntervalSince1970: 0))]
        ))
        await service.refreshOffers()
        XCTAssertTrue(service.offers.isEmpty)
    }

    func testDeveloperOriginPackageNeverOffered() async throws {
        try await install("1.0.0", origin: .developer)
        try publish("1.1.0")
        await service.refreshOffers()
        XCTAssertTrue(service.offers.isEmpty)
    }

    func testReleaseNotesPicksAppLanguageThenEnglishThenTurkish() async throws {
        let notes = ["tr": "Türkçe not", "en": "English note", "de": "Deutsche Notiz"]
        XCTAssertEqual(WidgetUpdateOffer.releaseNote(from: notes, languages: ["de-DE", "en"]), "Deutsche Notiz")
        XCTAssertEqual(WidgetUpdateOffer.releaseNote(from: notes, languages: ["fr-FR"]), "English note")
        XCTAssertEqual(WidgetUpdateOffer.releaseNote(from: ["tr": "Türkçe not"], languages: ["fr"]), "Türkçe not")
        XCTAssertEqual(WidgetUpdateOffer.releaseNote(from: notes, languages: ["tr-TR"]), "Türkçe not")

        try await install("1.0.0")
        try publish("1.1.0", notes: notes)
        makeService(languages: ["en-US"])
        await service.refreshOffers()
        XCTAssertEqual(service.offers.first?.releaseNotes, "English note")
    }

    // MARK: Approval

    func testNoUpdateIsInstalledWithoutExplicitApproval() async throws {
        try await install("1.0.0")
        try publish("1.1.0")
        await service.refreshOffers()
        await service.refreshOffers()
        service.recompute()
        let awaited2 = try await installedVersion()
        XCTAssertEqual(awaited2, "1.0.0")
        XCTAssertEqual(catalog.downloadCount, 0, "a refresh never downloads or installs")
    }

    func testDeclinedUpdateKeepsInstalledVersion() async throws {
        try await install("1.0.0")
        try publish("1.1.0")
        await service.refreshOffers()
        let offer = try XCTUnwrap(service.offers.first)
        do {
            try await service.update(offer, approving: nil)
            XCTFail("declined update must not install")
        } catch {
            XCTAssertEqual(error as? WidgetUpdateError, .approvalRequired)
        }
        let awaited3 = try await installedVersion()
        XCTAssertEqual(awaited3, "1.0.0")
        XCTAssertEqual(catalog.downloadCount, 0)
    }

    func testUpdateAllDoesNotGrantUnlistedCapabilities() async throws {
        try await install("1.0.0", capabilities: ["demo.alpha"])
        permissions.save(WidgetPackageGrant(
            packageID: id, version: "1.0.0", capabilities: ["demo.alpha"], networkHosts: [], grantedAt: Date(timeIntervalSince1970: 0)
        ))
        try publish("1.1.0", capabilities: ["demo.alpha", "demo.beta"], hosts: ["api.example.com"])
        await service.refreshOffers()
        let offer = try XCTUnwrap(service.offers.first)
        XCTAssertEqual(offer.newCapabilities, ["demo.beta"])
        XCTAssertEqual(offer.newHosts, ["api.example.com"])

        let request = try await service.prepare(offer)
        let results = await service.updateAll([offer], approving: [request])
        XCTAssertNoThrow(try results[id]?.get())
        let grant = try XCTUnwrap(permissions.grant(for: id))
        XCTAssertEqual(grant.capabilities, ["demo.alpha", "demo.beta"])
        XCTAssertEqual(grant.networkHosts, ["api.example.com"])
        XCTAssertEqual(grant.version, "1.1.0")
    }

    func testApprovalCoveringLessThanDownloadedPackageIsRejected() async throws {
        try await install("1.0.0")
        try publish("1.1.0", capabilities: ["demo.beta"])
        await service.refreshOffers()
        let offer = try XCTUnwrap(service.offers.first)
        let real = try await service.prepare(offer)
        let narrowed = PackageConsentRequest(
            manifest: real.manifest, newCapabilities: [], newHosts: [], grantedCapabilityNames: [],
            origin: real.origin, isUpdate: true, releaseNotes: ""
        )
        do {
            try await service.update(offer, approving: narrowed)
            XCTFail("the package asks for more than the user saw")
        } catch {
            XCTAssertEqual(error as? WidgetUpdateError, .approvalMismatch)
        }
        let awaited4 = try await installedVersion()
        XCTAssertEqual(awaited4, "1.0.0")
        XCTAssertNil(permissions.grant(for: id))
    }

    func testUpdateAllContinuesAfterOneFailure() async throws {
        let otherID = WidgetPackageID(rawValue: UpdateTestKit.otherID)
        try await install("1.0.0")
        try await install(UpdateTestKit.otherID, "1.0.0")
        let first = try publish("1.1.0")
        let second = try publish(UpdateTestKit.otherID, "1.1.0")
        await service.refreshOffers()
        XCTAssertEqual(service.offers.count, 2)
        let firstOffer = try XCTUnwrap(service.offer(for: id))
        let secondOffer = try XCTUnwrap(service.offer(for: otherID))
        let requests = [try await service.prepare(firstOffer), try await service.prepare(secondOffer)]
        catalog.fail(first)
        _ = second
        let results = await service.updateAll([firstOffer, secondOffer], approving: requests)
        XCTAssertEqual(results.count, 2)
        if case .success = try XCTUnwrap(results[id]) { XCTFail("the failing package must report a failure") }
        if case .failure = try XCTUnwrap(results[otherID]) { XCTFail("the second package must still update") }
        let awaited5 = try await installedVersion()
        XCTAssertEqual(awaited5, "1.0.0")
        let awaited6 = try await installedVersion(UpdateTestKit.otherID)
        XCTAssertEqual(awaited6, "1.1.0")
    }

    func testUpdateDownloadedBytesChangedAfterApprovalIsRejected() async throws {
        try await install("1.0.0")
        let entry = try publish("1.1.0")
        await service.refreshOffers()
        let offer = try XCTUnwrap(service.offers.first)
        let request = try await service.prepare(offer)
        catalog.alterBytesAfterFirstDownload(entry)
        do {
            try await service.update(offer, approving: request)
            XCTFail("changed bytes must fail the digest check")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .digestMismatch)
        }
        let awaited7 = try await installedVersion()
        XCTAssertEqual(awaited7, "1.0.0")
    }

    // MARK: Preservation

    func testUpdatePreservesSettingsSizeAndPlacement() async throws {
        try await install("1.0.0", capabilities: ["demo.alpha"])
        permissions.save(WidgetPackageGrant(
            packageID: id, version: "1.0.0", capabilities: ["demo.alpha"], networkHosts: [], grantedAt: Date(timeIntervalSince1970: 0)
        ))
        // Settings, sizes and placements are keyed by the package id and live outside the package store.
        defaults.set(Data("settings".utf8), forKey: "packageWidgetSettings")
        try publish("1.1.0", capabilities: ["demo.alpha"])
        await service.refreshOffers()
        try await approvedUpdate(try XCTUnwrap(service.offers.first))
        let awaited8 = try await installedVersion()
        XCTAssertEqual(awaited8, "1.1.0")
        let awaited9 = try await installedRecord()?.envelope.manifest.id
        XCTAssertEqual(awaited9, id)
        XCTAssertEqual(defaults.data(forKey: "packageWidgetSettings"), Data("settings".utf8))
        XCTAssertEqual(permissions.grant(for: id)?.capabilities, ["demo.alpha"], "earlier grants survive the update")
    }

    func testBundledPackageUpdatedFromCatalogBecomesOfficialOrigin() async throws {
        try await install(UpdateTestKit.officialID, "1.0.0", origin: .bundled)
        try publish(UpdateTestKit.officialID, "1.1.0", official: true)
        await service.refreshOffers()
        try await approvedUpdate(try XCTUnwrap(service.offers.first))
        let maybeRecord = try await installedRecord(UpdateTestKit.officialID)
        let record = try XCTUnwrap(maybeRecord)
        XCTAssertEqual(record.origin, .official)
        XCTAssertEqual(record.envelope.manifest.version, "1.1.0")
        XCTAssertTrue(record.isTrustedOfficial)
    }

    func testSparkleBundledOlderDoesNotOverwriteCatalogUpdate() async throws {
        try await install(UpdateTestKit.officialID, "1.0.0", origin: .bundled)
        try publish(UpdateTestKit.officialID, "1.1.0", official: true)
        await service.refreshOffers()
        try await approvedUpdate(try XCTUnwrap(service.offers.first))

        let bundleDirectory = root.appendingPathComponent("Bundled", isDirectory: true)
        try FileManager.default.createDirectory(at: bundleDirectory, withIntermediateDirectories: true)
        try UpdateTestKit.packageData(id: UpdateTestKit.officialID, version: "1.0.0")
            .write(to: bundleDirectory.appendingPathComponent("\(UpdateTestKit.officialID).mxwidget"))
        await BundledWidgetPackages.installMissing(store: store, removedByUser: [], directory: bundleDirectory)
        let maybeRecord = try await installedRecord(UpdateTestKit.officialID)
        let record = try XCTUnwrap(maybeRecord)
        XCTAssertEqual(record.envelope.manifest.version, "1.1.0")
        XCTAssertEqual(record.origin, .official)
    }

    // MARK: Rollback

    func testRollbackRestoresPreviousVersionAndPlacement() async throws {
        try await install("1.0.0")
        try publish("1.1.0")
        await service.refreshOffers()
        try await approvedUpdate(try XCTUnwrap(service.offers.first))
        let awaited10 = try await installedVersion()
        XCTAssertEqual(awaited10, "1.1.0")

        try await service.rollback(id)
        let maybeRecord = try await installedRecord()
        let record = try XCTUnwrap(maybeRecord)
        XCTAssertEqual(record.envelope.manifest.version, "1.0.0")
        XCTAssertEqual(record.envelope.manifest.id, id, "the id, and with it every placement, stays the same")
        XCTAssertEqual(record.rolledBackFrom, "1.1.0")
    }

    func testRollbackWithoutPreviousVersionThrowsNoPreviousVersion() async throws {
        try await install("1.0.0")
        do {
            try await service.rollback(id)
            XCTFail("nothing to roll back to")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .noPreviousVersion)
        }
    }
}
