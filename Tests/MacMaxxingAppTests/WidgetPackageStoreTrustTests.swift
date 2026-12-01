import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class WidgetPackageStoreTrustTests: LocalizedTestCase {
    private var root: URL!
    private var widgets: URL { root.appendingPathComponent("Widgets", isDirectory: true) }

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetStoreTrust-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeStore(
        hostVersion: String = "1.2.0",
        revocation: @escaping @Sendable (WidgetPackageID, String) async -> WidgetRevocation? = { _, _ in nil }
    ) -> WidgetPackageStore {
        WidgetPackageStore(
            rootURL: widgets,
            supportsCapability: { _ in true },
            hostVersion: hostVersion,
            revocationCheck: revocation,
            log: { _ in }
        )
    }

    private func envelopeData(
        id: String,
        version: String = "1.0.0",
        capabilities: [String] = [],
        hosts: [String] = [],
        minimumHostVersion: String = "1.0.0"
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

    private func entry(
        id: String,
        version: String = "1.0.0",
        data: Data,
        official: Bool,
        capabilities: [String] = [],
        hosts: [String] = [],
        minimumHostVersion: String = "1.0.0"
    ) -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: id), version: version, packagePath: "packages/\(id)/\(version).mxwidget",
            sha256: WidgetPackageStore.sha256(data), byteCount: data.count, minimumHostVersion: minimumHostVersion,
            title: "Örnek", summary: "Örnek paket.", category: "Sistem", systemImageName: "heart",
            author: WidgetPackageAuthor(name: "Example"), githubLogin: "example", isOfficial: official,
            sourceURL: URL(string: "https://github.com/example/widget")!, capabilities: capabilities, networkHosts: hosts,
            releaseNotes: [:], previewPaths: [:], publishedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func quarantined() -> [String] {
        let url = widgets.appendingPathComponent(".quarantine", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
    }

    /// Lays out a package directory by hand with the given record (what a tampered disk looks like).
    private func plant(
        id: String,
        origin: WidgetInstallationOrigin,
        directoryName: String? = nil
    ) throws {
        let target = widgets.appendingPathComponent(directoryName ?? id, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let data = try envelopeData(id: id)
        try data.write(to: target.appendingPathComponent("current.mxwidget"))
        let envelope = try WidgetPackageDocument.decode(data).upgradedEnvelope()
        let record = InstalledPackageRecord(envelope: envelope, origin: origin, installedAt: Date(), previousVersion: nil)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: target.appendingPathComponent("record.json"))
    }

    // MARK: Persisted records

    func testRecordWhoseIDDiffersFromDirectoryIsQuarantined() async throws {
        try plant(id: "community.example.other", origin: .community, directoryName: "community.example.victim")
        let installed = try await makeStore().installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertEqual(quarantined().count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: widgets.appendingPathComponent("community.example.victim").path))
    }

    func testPersistedOfficialPrefixWithCommunityOriginIsQuarantined() async throws {
        try plant(id: "app.macmaxxing.fake", origin: .community)
        let installed = try await makeStore().installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertEqual(quarantined().count, 1)
    }

    func testDeveloperOriginWithOfficialPrefixFollowsTheBuildConfiguration() async throws {
        let data = try envelopeData(id: "app.macmaxxing.local-test")
        #if DEBUG
        let record = try await makeStore().installEnvelope(data: data, origin: .developer, expectedSHA256: nil)
        XCTAssertEqual(record.origin, .developer)
        XCTAssertFalse(record.isTrustedOfficial, "A local official-id package never earns the Resmi trust")
        let installed = try await makeStore().installedEnvelopes()
        XCTAssertEqual(installed.map(\.origin), [.developer])
        XCTAssertTrue(quarantined().isEmpty)
        #else
        do {
            _ = try await makeStore().installEnvelope(data: data, origin: .developer, expectedSHA256: nil)
            XCTFail("release builds keep the official prefix reserved")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .reservedIdentifier)
        }
        try plant(id: "app.macmaxxing.fake", origin: .developer)
        let installed = try await makeStore().installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertEqual(quarantined().count, 1)
        #endif
    }

    func testCurrentMxwidgetNotMatchingRecordIsQuarantined() async throws {
        try plant(id: "community.example.clock", origin: .community)
        let directory = widgets.appendingPathComponent("community.example.clock", isDirectory: true)
        try envelopeData(id: "community.example.clock", version: "9.9.9").write(to: directory.appendingPathComponent("current.mxwidget"))
        let installed = try await makeStore().installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertEqual(quarantined().count, 1)
    }

    func testValidRecordsStayListed() async throws {
        let store = makeStore()
        _ = try await store.installEnvelope(data: envelopeData(id: "app.macmaxxing.clock"), origin: .bundled, expectedSHA256: nil)
        _ = try await store.installEnvelope(data: envelopeData(id: "community.example.clock"), origin: .community, expectedSHA256: nil)
        let installed = try await store.installedEnvelopes()
        XCTAssertEqual(installed.count, 2)
        XCTAssertTrue(quarantined().isEmpty)
    }

    // MARK: Install rules

    func testOfficialPrefixWithCommunityOriginRejectedAtInstall() async throws {
        let data = try envelopeData(id: "app.macmaxxing.clock")
        do {
            _ = try await makeStore().installEnvelope(data: data, origin: .community, expectedSHA256: nil)
            XCTFail("community origin must not take the official prefix")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .reservedIdentifier)
        }
    }

    func testNonOfficialIDWithOfficialOriginRejected() async throws {
        let data = try envelopeData(id: "community.example.clock")
        do {
            _ = try await makeStore().installEnvelope(data: data, origin: .official, expectedSHA256: nil)
            XCTFail("official origin needs the official prefix")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .officialIdentifierRequired)
        }
    }

    func testBundledPackagesStillInstallWithOfficialPrefix() async throws {
        let record = try await makeStore().installEnvelope(data: envelopeData(id: "app.macmaxxing.clock"), origin: .bundled, expectedSHA256: nil)
        XCTAssertTrue(record.isTrustedOfficial)
    }

    func testRuntimeTrustFollowsRecordNotIDPrefix() async throws {
        let envelope = try WidgetPackageDocument.decode(envelopeData(id: "app.macmaxxing.x")).upgradedEnvelope()
        func record(_ origin: WidgetInstallationOrigin) -> InstalledPackageRecord {
            InstalledPackageRecord(envelope: envelope, origin: origin, installedAt: Date(), previousVersion: nil)
        }
        XCTAssertTrue(record(.bundled).isTrustedOfficial)
        XCTAssertTrue(record(.official).isTrustedOfficial)
        XCTAssertFalse(record(.developer).isTrustedOfficial, "A developer record with the official prefix is community trust")
        XCTAssertFalse(record(.community).isTrustedOfficial)

        // And on disk a community record with an official id is quarantined instead of loading.
        try plant(id: "app.macmaxxing.x", origin: .community)
        let installed = try await makeStore().installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
    }

    // MARK: Catalog install

    func testCatalogOfficialInstallRequiresOfficialEntryAndPrefix() async throws {
        let official = try envelopeData(id: "app.macmaxxing.clock")
        let record = try await makeStore().installFromCatalog(entry: entry(id: "app.macmaxxing.clock", data: official, official: true), data: official)
        XCTAssertEqual(record.origin, .official)
        XCTAssertTrue(record.isTrustedOfficial)

        // Prefixed id in a community entry, or a non-prefixed id in an official entry.
        for (id, flag) in [("app.macmaxxing.other", false), ("community.example.other", true)] {
            let data = try envelopeData(id: id)
            do {
                _ = try await makeStore().installFromCatalog(entry: entry(id: id, data: data, official: flag), data: data)
                XCTFail("\(id) official=\(flag) must be rejected")
            } catch {
                let error = error as? WidgetPackageStoreError
                XCTAssertTrue(error == .reservedIdentifier || error == .officialIdentifierRequired)
            }
        }

        let community = try envelopeData(id: "community.example.clock")
        let installed = try await makeStore().installFromCatalog(entry: entry(id: "community.example.clock", data: community, official: false), data: community)
        XCTAssertEqual(installed.origin, .community)
        XCTAssertFalse(installed.isTrustedOfficial)
    }

    func testEntryDeclaringFewerCapabilitiesThanPackageIsRejected() async throws {
        let data = try envelopeData(id: "community.example.clock", capabilities: ["system.health", "clipboard.history"])
        do {
            _ = try await makeStore().installFromCatalog(
                entry: entry(id: "community.example.clock", data: data, official: false, capabilities: ["system.health"]),
                data: data
            )
            XCTFail("capability sets must match")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .catalogMetadataMismatch)
        }
        let installed = try await makeStore().installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
    }

    func testEntryHostsMustEqualManifestHosts() async throws {
        let data = try envelopeData(id: "community.example.clock", hosts: ["api.example.com"])
        do {
            _ = try await makeStore().installFromCatalog(
                entry: entry(id: "community.example.clock", data: data, official: false, hosts: ["api.example.com", "cdn.example.com"]),
                data: data
            )
            XCTFail("network hosts must match")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .catalogMetadataMismatch)
        }
        let ok = try await makeStore().installFromCatalog(
            entry: entry(id: "community.example.clock", data: data, official: false, hosts: ["api.example.com"]),
            data: data
        )
        XCTAssertEqual(ok.envelope.manifest.allowedNetworkHosts, ["api.example.com"])
    }

    func testEntryMinimumHostVersionNewerThanAppFailsWithHostUpdateRequired() async throws {
        let data = try envelopeData(id: "community.example.clock")
        do {
            _ = try await makeStore(hostVersion: "1.2.0").installFromCatalog(
                entry: entry(id: "community.example.clock", data: data, official: false, minimumHostVersion: "1.3.0"),
                data: data
            )
            XCTFail("host too old")
        } catch {
            guard case .hostUpdateRequired? = error as? WidgetPackageStoreError else { return XCTFail("got \(error)") }
        }
    }

    func testCatalogInstallChecksIdentityVersionAndDigest() async throws {
        let data = try envelopeData(id: "community.example.clock")
        let other = try envelopeData(id: "community.example.other")
        func attempt(_ entry: WidgetCatalogEntry, _ data: Data) async -> WidgetPackageStoreError? {
            do { _ = try await makeStore().installFromCatalog(entry: entry, data: data) } catch { return error as? WidgetPackageStoreError }
            return nil
        }
        let digestResult = await attempt(entry(id: "community.example.clock", data: other, official: false), data)
        XCTAssertEqual(digestResult, .digestMismatch)
        let versionResult = await attempt(entry(id: "community.example.clock", version: "2.0.0", data: data, official: false), data)
        XCTAssertEqual(versionResult, .versionMismatch)
        let idResult = await attempt(entry(id: "community.example.other", data: data, official: false), data)
        XCTAssertEqual(idResult, .identifierMismatch)
    }

    func testRevokedPackageCannotBeInstalledFromCatalog() async throws {
        let data = try envelopeData(id: "community.example.clock")
        let revocation = WidgetRevocation(
            id: WidgetPackageID(rawValue: "community.example.clock"), versions: ["1.0.0"], reason: ["en": "Unsafe"], revokedAt: Date()
        )
        let store = makeStore { id, version in id == revocation.id && version == "1.0.0" ? revocation : nil }
        do {
            _ = try await store.installFromCatalog(entry: entry(id: "community.example.clock", data: data, official: false), data: data)
            XCTFail("revoked version must not install")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .revoked(revocation))
        }
        let installed = try await store.installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
    }
}
