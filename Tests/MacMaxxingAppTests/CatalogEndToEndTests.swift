import CryptoKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import MacMaxxingWidgetTooling
import XCTest

/// End to end: the real 35 official packages -> signed static site (`CatalogSiteBuilder`) -> served through
/// `StubURLProtocol` -> `WidgetCatalogClient` (test key injected instead of the embedded one) -> install,
/// update and rollback through `WidgetUpdateService`. No network, nothing outside temp directories.
@MainActor
final class CatalogEndToEndTests: XCTestCase {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let calendarID = "app.macmaxxing.calendar"

    private let key = Curve25519.Signing.PrivateKey()
    private var keyID: String { CatalogTrust.keyID(for: key.publicKey.rawRepresentation) }
    private var base = URL(string: "https://catalog.invalid/")!
    nonisolated(unsafe) private var work = URL(fileURLWithPath: "/")
    private var packages: URL { work.appendingPathComponent("packages", isDirectory: true) }
    private var registry: [String: WidgetRegistryEntry] = [:]

    override func setUpWithError() throws {
        base = URL(string: "https://catalog-\(UUID().uuidString.lowercased()).test/")!
        work = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatalogEndToEnd-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.copyItem(
            at: Self.repositoryRoot.appendingPathComponent("Catalog/packages"), to: packages)
        let data = try Data(contentsOf: Self.repositoryRoot.appendingPathComponent("Catalog/registry/packages.json"))
        registry = try JSONDecoder().decode([String: WidgetRegistryEntry].self, from: data)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: work)
    }

    // MARK: Helpers

    private func setCalendarVersion(_ version: String) throws {
        let url = packages.appendingPathComponent("\(Self.calendarID)/manifest.json")
        var text = try String(contentsOf: url, encoding: .utf8)
        let range = try XCTUnwrap(text.range(of: #""version": "[0-9.]+","#, options: .regularExpression))
        text.replaceSubrange(range, with: "\"version\": \"\(version)\",")
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @discardableResult
    private func buildSite(named name: String, previous: URL? = nil) throws -> URL {
        try CatalogSiteBuilder.build(
            packagesDirectory: packages, registry: registry, previousSite: previous, baseURL: base,
            signingKey: key, now: Date(), outputDirectory: work.appendingPathComponent(name, isDirectory: true))
    }

    /// Serves every file under `site` at `base` + relative path.
    private func serve(_ site: URL, revocations: URL? = nil) throws {
        for directory in [site, revocations].compactMap({ $0 }) {
            let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey]))
            for case let file as URL in enumerator where (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let relative = String(file.standardizedFileURL.path.dropFirst(directory.standardizedFileURL.path.count + 1))
                let data = try Data(contentsOf: file)
                StubURLProtocol.register(base.appendingPathComponent(relative), .ok(data, etag: "\"\(UUID().uuidString)\""))
            }
        }
    }

    private func makeClient(cache: String = "cache") -> WidgetCatalogClient {
        WidgetCatalogClient(
            baseURL: base, session: StubURLProtocol.makeSession(),
            cache: WidgetCatalogCache(directory: work.appendingPathComponent(cache, isDirectory: true)),
            trusted: [keyID: key.publicKey.rawRepresentation])
    }

    private func makeStore(client: WidgetCatalogClient) -> WidgetPackageStore {
        WidgetPackageStore(
            rootURL: work.appendingPathComponent("Widgets", isDirectory: true),
            supportsCapability: { _ in true }, hostVersion: "1.2.0",
            revocationCheck: { id, version in await client.currentRevocations()?.revocation(for: id, version: version) },
            log: { _ in })
    }

    private func makeService(client: WidgetCatalogClient, store: WidgetPackageStore) -> WidgetUpdateService {
        let permissions = WidgetPermissionStore(defaults: InMemoryTestDefaults())
        return WidgetUpdateService(
            catalog: client, store: store,
            consent: PackageConsentGate(permissions: permissions, permissionCategories: { [:] }),
            permissions: permissions, hostVersion: "1.2.0", languages: { ["en"] }, observesNotifications: false)
    }

    private func installedVersion(_ store: WidgetPackageStore) async throws -> String? {
        try await store.installedEnvelopes().first { $0.envelope.manifest.id.rawValue == Self.calendarID }?.envelope.manifest.version
    }

    private func calendarEntry(_ client: WidgetCatalogClient) async throws -> WidgetCatalogEntry {
        let snapshot = await client.snapshot()
        return try XCTUnwrap(snapshot?.index.packages.first { $0.id.rawValue == Self.calendarID })
    }

    private static func canonicalJSON(_ data: Data) throws -> NSDictionary? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let envelope = try WidgetPackageDocument.decode(data).upgradedEnvelope()
        return sortingLanguages(try JSONSerialization.jsonObject(with: try encoder.encode(envelope)))
    }

    private static func sortingLanguages(_ object: Any) -> NSDictionary? {
        guard var root = object as? [String: Any], var manifest = root["manifest"] as? [String: Any] else { return nil }
        manifest["languages"] = (manifest["languages"] as? [String])?.sorted()
        root["manifest"] = manifest
        return root as NSDictionary
    }

    // MARK: Tests

    func testFullFlowIndexVerifyInstallUpdateRollback() async throws {
        let site1 = try buildSite(named: "site1")
        try serve(site1)
        let client = makeClient()
        let refreshed = await client.refreshIndex()
        XCTAssertEqual(refreshed, .updated)
        let snapshot = await client.snapshot()
        XCTAssertEqual(snapshot?.index.packages.count, 38)
        XCTAssertEqual(snapshot?.index.keyID, keyID)

        let store = makeStore(client: client)
        let service = makeService(client: client, store: store)
        let first = try await calendarEntry(client)
        XCTAssertEqual(first.version, "2.1.0")
        let firstData = try await client.download(first)
        try await store.installFromCatalog(entry: first, data: firstData)
        let afterInstall = try await installedVersion(store)
        XCTAssertEqual(afterInstall, "2.1.0")
        await service.refreshOffers()
        XCTAssertTrue(service.offers.isEmpty)

        // The maintainers publish 2.0.1: the old files carry over, the index sequence grows.
        try setCalendarVersion("2.1.1")
        let site2 = try buildSite(named: "site2", previous: site1)
        try serve(site2)
        let second = await client.refreshIndex()
        XCTAssertEqual(second, .updated)
        await service.refreshOffers()
        let offer = try XCTUnwrap(service.offers.first)
        XCTAssertEqual(offer.id.rawValue, Self.calendarID)
        XCTAssertEqual(offer.installedVersion, "2.1.0")
        XCTAssertEqual(offer.entry.version, "2.1.1")
        let notUpdated = try await installedVersion(store)
        XCTAssertEqual(notUpdated, "2.1.0", "an offer alone installs nothing")

        let request = try await service.prepare(offer)
        try await service.update(offer, approving: request)
        let updated = try await installedVersion(store)
        XCTAssertEqual(updated, "2.1.1")
        XCTAssertTrue(service.offers.isEmpty)

        try await service.rollback(WidgetPackageID(rawValue: Self.calendarID))
        let rolledBack = try await installedVersion(store)
        XCTAssertEqual(rolledBack, "2.1.0")
        XCTAssertTrue(service.offers.isEmpty, "the version rolled back from is not offered again")
    }

    /// The embedded `.mxwidget` files (built by `scripts/build_widget_packages.py`) and the Swift packer's output for
    /// `Catalog/packages` carry the same envelope. (The two writers order JSON keys differently, so the raw bytes of an
    /// embedded file are not the published bytes; the decoded envelope is the contract.)
    func testEmbeddedPackagesBytesMatchCatalogSource() throws {
        var checked = 0
        for folder in ["Resources/BundledWidgets", "Resources/MigrationWidgets"] {
            let directory = Self.repositoryRoot.appendingPathComponent(folder)
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "mxwidget" }
            for file in files {
                let id = file.deletingPathExtension().lastPathComponent
                let source = try WidgetPackageDirectoryReader.read(
                    directory: Self.repositoryRoot.appendingPathComponent("Catalog/packages/\(id)"))
                let packed = try WidgetPackageDocument.decode(try WidgetPackageDirectoryReader.pack(source)).upgradedEnvelope()
                let embedded = try WidgetPackageDocument.decode(try Data(contentsOf: file)).upgradedEnvelope()
                // Python lists `manifest.languages` in app-language order, the Swift packer sorts them: the set is the contract.
                XCTAssertEqual(Set(embedded.manifest.languages), Set(packed.manifest.languages), id)
                XCTAssertEqual(embedded.manifest.id, packed.manifest.id, id)
                XCTAssertEqual(embedded.manifest.version, packed.manifest.version, id)
                XCTAssertEqual(embedded.manifest.capabilities, packed.manifest.capabilities, id)
                XCTAssertEqual(embedded.views, packed.views, "\(id) views differ from the catalog source")
                XCTAssertEqual(embedded.script, packed.script, "\(id) script differs from the catalog source")
                XCTAssertEqual(embedded.locales, packed.locales, "\(id) locales differ from the catalog source")
                checked += 1
            }
        }
        XCTAssertEqual(checked, 38)
    }

    /// Both envelopes go through the same Swift decode + canonical encode, so key order, formatting and default-valued
    /// fields (`legend: false`, `menu: []`) do not matter; only what the app would actually load does.
    func testPythonBuilderAndSwiftPackerProduceEqualEnvelopes() throws {
        let sources = try FileManager.default.contentsOfDirectory(
            at: Self.repositoryRoot.appendingPathComponent("Catalog/packages"), includingPropertiesForKeys: nil)
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
        XCTAssertEqual(sources.count, 38)
        for folder in sources {
            let id = folder.lastPathComponent
            let packed = try WidgetPackageDirectoryReader.pack(try WidgetPackageDirectoryReader.read(directory: folder))
            let bundled = registry[id]?.bundled == true
            let embedded = try Data(contentsOf: Self.repositoryRoot
                .appendingPathComponent(bundled ? "Resources/BundledWidgets" : "Resources/MigrationWidgets")
                .appendingPathComponent("\(id).mxwidget"))
            let swiftJSON = try Self.canonicalJSON(packed)
            let pythonJSON = try Self.canonicalJSON(embedded)
            XCTAssertNotNil(swiftJSON)
            XCTAssertEqual(swiftJSON, pythonJSON, "\(id): Python and Swift envelopes differ")
        }
    }

    func testRevokedPackageLifecycleAcrossRefresh() async throws {
        let site1 = try buildSite(named: "site1")
        try serve(site1)
        let client = makeClient()
        _ = await client.refreshIndex()
        let store = makeStore(client: client)
        let service = makeService(client: client, store: store)
        let first = try await calendarEntry(client)
        try await store.installFromCatalog(entry: first, data: try await client.download(first))

        try setCalendarVersion("2.1.1")
        let site2 = try buildSite(named: "site2", previous: site1)

        func revocationSite(sequence: Int, revoked: String) throws -> URL {
            let source = work.appendingPathComponent("revocations-\(sequence).json")
            try Data(#"{"sequence": \#(sequence), "revoked": [\#(revoked)]}"#.utf8).write(to: source)
            return try CatalogSiteBuilder.buildRevocations(
                source: source, signingKey: key, now: Date(),
                outputDirectory: work.appendingPathComponent("revocations-site-\(sequence)", isDirectory: true))
        }
        let revoke = #"{"id": "\#(Self.calendarID)", "versions": ["2.1.1"], "reason": {"en": "Unsafe"}, "revokedAt": "2026-10-26T00:00:00Z"}"#

        // 2.0.1 is published and revoked at the same time: no offer, and installing it is refused.
        try serve(site2, revocations: try revocationSite(sequence: 1, revoked: revoke))
        _ = await client.refreshIndex()
        let revocationRefresh = await client.refreshRevocations()
        XCTAssertEqual(revocationRefresh, .updated)
        await service.refreshOffers()
        XCTAssertTrue(service.offers.isEmpty)
        let revokedEntry = try await calendarEntry(client)
        XCTAssertEqual(revokedEntry.version, "2.1.1")
        do {
            _ = try await store.installFromCatalog(entry: revokedEntry, data: try await client.download(revokedEntry))
            XCTFail("a revoked version must not install")
        } catch {
            guard case WidgetPackageStoreError.revoked = error else { return XCTFail("unexpected error \(error)") }
        }
        let stillOld = try await installedVersion(store)
        XCTAssertEqual(stillOld, "2.1.0")

        // The revocation is lifted by a newer list: the offer appears at the next refresh.
        try serve(site2, revocations: try revocationSite(sequence: 2, revoked: ""))
        _ = await client.refreshRevocations()
        await service.refreshOffers()
        XCTAssertEqual(service.offers.first?.entry.version, "2.1.1")
    }
}
