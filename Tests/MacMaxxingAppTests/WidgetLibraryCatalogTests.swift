import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import XCTest

/// The library's catalog behaviour: listing sources, badges, updates first, consent before install, unavailable states.
@MainActor
final class WidgetLibraryCatalogTests: LocalizedTestCase {
    nonisolated(unsafe) private var root: URL!
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!
    private var store: WidgetPackageStore!
    private var catalog: StubUpdateCatalog!
    private var permissions: WidgetPermissionStore!
    private var consent: PackageConsentGate!
    private var service: WidgetUpdateService!
    private var actions: WidgetLibraryCatalogActions!
    private var opened: [URL] = []

    override func setUp() async throws {
        try await super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetLibraryCatalog-\(UUID().uuidString)", isDirectory: true)
        defaults = InMemoryTestDefaults()
        store = WidgetPackageStore(
            rootURL: root.appendingPathComponent("Widgets", isDirectory: true),
            supportsCapability: { _ in true }, hostVersion: "1.2.0", log: { _ in }
        )
        catalog = StubUpdateCatalog()
        permissions = WidgetPermissionStore(defaults: defaults)
        consent = PackageConsentGate(permissions: permissions, permissionCategories: { [:] })
        service = WidgetUpdateService(
            catalog: catalog, store: store, consent: consent, permissions: permissions,
            hostVersion: "1.2.0", languages: { ["tr-TR"] }, observesNotifications: false
        )
        opened = []
        actions = WidgetLibraryCatalogActions(
            catalog: catalog, store: store, consent: consent, updates: service,
            openURL: { [unowned self] in self.opened.append($0) }
        )
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    @discardableResult
    private func publish(
        _ id: String, _ version: String, official: Bool = false, capabilities: [String] = [],
        hosts: [String] = [], minimumHostVersion: String = "1.0.0"
    ) throws -> WidgetCatalogEntry {
        let data = try UpdateTestKit.packageData(
            id: id, version: version, capabilities: capabilities, hosts: hosts, minimumHostVersion: minimumHostVersion
        )
        let entry = UpdateTestKit.entry(
            id: id, version: version, data: data, official: official, capabilities: capabilities, hosts: hosts,
            minimumHostVersion: minimumHostVersion
        )
        catalog.publish(entry, data: data)
        return entry
    }

    private func snapshot(
        _ entries: [WidgetCatalogEntry], revoked: [WidgetRevocation] = [], isStale: Bool = false
    ) -> WidgetCatalogSnapshot {
        WidgetCatalogSnapshot(
            index: WidgetCatalogIndex(sequence: 1, generatedAt: Date(timeIntervalSince1970: 0), keyID: "00000000", packages: entries),
            revocations: revoked.isEmpty ? nil : WidgetRevocationList(
                sequence: 1, generatedAt: Date(timeIntervalSince1970: 0), keyID: "00000000", revoked: revoked
            ),
            fetchedAt: Date(timeIntervalSince1970: 0), isStale: isStale
        )
    }

    private func installed(_ id: String, _ version: String, origin: WidgetInstallationOrigin = .community) async throws {
        let data = try UpdateTestKit.packageData(id: id, version: version)
        try await store.installEnvelope(data: data, origin: origin, expectedSHA256: nil)
    }

    private func model(with packages: [WidgetLibraryPackageItem]) -> (WidgetLibraryViewModel, () -> [DashboardWidgetID]) {
        let model = WidgetLibraryViewModel()
        var additions: [DashboardWidgetID] = []
        model.configure(
            settings: .default, packages: packages, consentGate: consent, targetSlot: nil,
            onVisibilityChanged: { _, _ in }, onWidgetAdded: { widget, _ in additions.append(widget); return true },
            onWidgetSelected: { _, _ in false },
            catalogActions: actions, onClose: {}
        )
        return (model, { additions })
    }

    // MARK: Sources

    func testOfflineLibraryFallsBackToEmbeddedPackages() {
        let embedded = PackageWidgetTestFixture.envelope(id: WidgetPackageID(rawValue: "app.macmaxxing.embedded"))
        let items = WidgetLibraryPackageItem.items(from: [], migrationSet: [embedded], catalog: nil)
        XCTAssertEqual(items.map(\.id.rawValue), ["app.macmaxxing.embedded"])
        XCTAssertFalse(items[0].isInstalled)
        XCTAssertNil(items[0].catalogEntry)
        XCTAssertNil(items[0].unavailable, "offline is a note, not an error")
        XCTAssertTrue(items[0].isOfficial)
        XCTAssertEqual(WidgetLibraryCatalogState(snapshot: nil), .offline)
        XCTAssertNotNil(WidgetLibraryCatalogState.offline.note)
        XCTAssertEqual(WidgetLibraryCatalogState(snapshot: snapshot([], isStale: true)), .stale)
        XCTAssertNotNil(WidgetLibraryCatalogState.stale.note)
        XCTAssertNil(WidgetLibraryCatalogState(snapshot: snapshot([])).note)
    }

    func testCatalogEntryListedAsInstallableWithOfficialBadge() throws {
        let entry = try publish("app.macmaxxing.catalog-official", "1.0.0", official: true)
        let embedded = PackageWidgetTestFixture.envelope(id: entry.id)
        let items = WidgetLibraryPackageItem.items(from: [], migrationSet: [embedded], catalog: snapshot([entry]), hostVersion: "1.2.0")
        XCTAssertEqual(items.count, 1, "catalog wins over the embedded copy")
        let item = try XCTUnwrap(items.first)
        XCTAssertTrue(item.isCatalogInstall)
        XCTAssertEqual(item.catalogEntry, entry)
        XCTAssertTrue(item.isOfficial)
        XCTAssertFalse(item.isCommunity)
        XCTAssertNil(item.unavailable)
        XCTAssertEqual(
            item.presentation.title, PackageWidgetLocale.presentation(of: embedded).title,
            "the embedded copy translates the catalog title"
        )
    }

    func testCatalogEntryUsesTheEmbeddedPackageTranslation() throws {
        let entry = try publish("app.macmaxxing.catalog-translated", "1.0.0", official: true)
        let fixture = PackageWidgetTestFixture.envelope(id: entry.id)
        let embedded = WidgetPackageEnvelope(
            manifest: fixture.manifest, views: fixture.views, script: fixture.script,
            locales: [
                "en": ["widget.title": "Archive Opener", "widget.summary": "Opens ZIP and RAR archives."],
                "tr": ["widget.title": "Arşiv Aç", "widget.summary": "ZIP ve RAR arşivlerini açar."],
                "de": ["widget.title": "Archiv öffnen"]
            ]
        )
        func item(_ languages: [String]) throws -> WidgetLibraryPackageItem {
            try XCTUnwrap(WidgetLibraryPackageItem.items(
                from: [], migrationSet: [embedded], catalog: snapshot([entry]), hostVersion: "1.2.0", languages: languages
            ).first)
        }
        let english = try item(["en-US"])
        XCTAssertTrue(english.isCatalogInstall, "the catalog entry still drives the card")
        XCTAssertEqual(english.presentation.title, "Archive Opener")
        XCTAssertEqual(english.presentation.summary, "Opens ZIP and RAR archives.")
        XCTAssertEqual(try item(["tr"]).presentation.title, "Arşiv Aç")
        let german = try item(["de"])
        XCTAssertEqual(german.presentation.title, "Archiv öffnen")
        XCTAssertEqual(german.presentation.summary, entry.summary, "an untranslated key keeps the catalog text")
        let community = try publish("com.example.catalog-untranslated", "1.0.0")
        let plain = try XCTUnwrap(WidgetLibraryPackageItem.items(
            from: [], migrationSet: [], catalog: snapshot([community]), hostVersion: "1.2.0", languages: ["en"]
        ).first)
        XCTAssertEqual(plain.presentation.title, community.title, "no embedded copy: the catalog text as published")
    }

    private func translated(
        _ entry: WidgetCatalogEntry, _ text: [String: WidgetCatalogLocalizedText]
    ) -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: entry.id, version: entry.version, packagePath: entry.packagePath, sha256: entry.sha256,
            byteCount: entry.byteCount, minimumHostVersion: entry.minimumHostVersion, title: entry.title,
            summary: entry.summary, category: entry.category, systemImageName: entry.systemImageName,
            author: entry.author, githubLogin: entry.githubLogin, isOfficial: entry.isOfficial,
            sourceURL: entry.sourceURL, capabilities: entry.capabilities, networkHosts: entry.networkHosts,
            releaseNotes: entry.releaseNotes, previewPaths: entry.previewPaths, publishedAt: entry.publishedAt,
            localizedText: text
        )
    }

    func testCommunityEntryUsesTheCatalogTranslationWithoutAnEmbeddedCopy() throws {
        let entry = translated(try publish("com.example.catalog-localized", "1.0.0"), [
            "en": WidgetCatalogLocalizedText(title: "Archive Opener", summary: "Opens ZIP and RAR archives."),
            "tr": WidgetCatalogLocalizedText(title: "Arşiv Aç", summary: "ZIP ve RAR arşivlerini açar."),
            "de": WidgetCatalogLocalizedText(title: "Archiv öffnen", summary: nil)
        ])
        func item(_ languages: [String]) throws -> WidgetLibraryPackageItem {
            try XCTUnwrap(WidgetLibraryPackageItem.items(
                from: [], migrationSet: [], catalog: snapshot([entry]), hostVersion: "1.2.0", languages: languages
            ).first)
        }
        let english = try item(["en-US"])
        XCTAssertTrue(english.isCatalogInstall)
        XCTAssertTrue(english.isCommunity)
        XCTAssertEqual(english.presentation.title, "Archive Opener")
        XCTAssertEqual(english.presentation.summary, "Opens ZIP and RAR archives.")
        XCTAssertEqual(try item(["tr-TR"]).presentation.summary, "ZIP ve RAR arşivlerini açar.")
        let german = try item(["de"])
        XCTAssertEqual(german.presentation.title, "Archiv öffnen")
        XCTAssertEqual(german.presentation.summary, entry.summary, "an untranslated key keeps the catalog text")
        XCTAssertEqual(try item(["fr"]).presentation.title, "Archive Opener", "an unlisted language falls back to en")
        XCTAssertEqual(english.manifest.presentation.title, entry.title, "only the card text is translated")
    }

    func testEmbeddedTranslationWinsOverTheCatalogTranslation() throws {
        let entry = translated(try publish("app.macmaxxing.catalog-both", "1.0.0", official: true), [
            "en": WidgetCatalogLocalizedText(title: "Catalog Title", summary: "Catalog summary."),
            "tr": WidgetCatalogLocalizedText(title: "Katalog Başlığı", summary: "Katalog özeti.")
        ])
        let fixture = PackageWidgetTestFixture.envelope(id: entry.id)
        let embedded = WidgetPackageEnvelope(
            manifest: fixture.manifest, views: fixture.views, script: fixture.script,
            locales: ["tr": ["widget.title": "Gömülü Başlık"]]
        )
        let item = try XCTUnwrap(WidgetLibraryPackageItem.items(
            from: [], migrationSet: [embedded], catalog: snapshot([entry]), hostVersion: "1.2.0", languages: ["tr"]
        ).first)
        XCTAssertEqual(item.presentation.title, "Gömülü Başlık")
        XCTAssertEqual(
            item.presentation.summary, entry.summary,
            "with an embedded copy its translation decides, as before; the catalog text is not mixed in"
        )
    }

    func testCommunityEntryShowsNoticeAndSourceLink() throws {
        let entry = try publish("com.example.catalog-community", "1.0.0", capabilities: ["test.clock"], hosts: ["api.example.com"])
        let item = try XCTUnwrap(WidgetLibraryPackageItem.items(from: [], catalog: snapshot([entry]), hostVersion: "1.2.0").first)
        XCTAssertTrue(item.isCommunity)
        XCTAssertFalse(item.isOfficial)
        XCTAssertEqual(item.sourceURL, entry.sourceURL)
        XCTAssertEqual(item.capabilityNames, ["test.clock"])
        XCTAssertEqual(item.networkHosts, ["api.example.com"])
        XCTAssertTrue(item.canReport)

        // The links open only when called (the user's click), through the injected opener.
        XCTAssertTrue(opened.isEmpty)
        actions.openSource(of: item)
        actions.report(item)
        XCTAssertEqual(opened.first, entry.sourceURL)
        XCTAssertEqual(opened.last, WidgetReportURL.make(id: entry.id, version: entry.version))
    }

    // MARK: Updates and rollback

    func testUpdatesSortedFirstWithBadgeCount() async throws {
        try await installed(UpdateTestKit.communityID, "1.0.0")
        try await installed(UpdateTestKit.otherID, "1.0.0")
        try publish(UpdateTestKit.otherID, "1.1.0")
        await service.refreshOffers()
        XCTAssertEqual(service.offers.map(\.id.rawValue), [UpdateTestKit.otherID])

        let records = try await store.installedEnvelopes()
        let items = WidgetLibraryPackageItem.items(from: records, offers: service.offers)
        XCTAssertEqual(WidgetLibraryListing.updateCount(items), 1)
        let ordered = WidgetLibraryListing.groups(packages: items).flatMap(\.packages)
        XCTAssertEqual(ordered.first?.id.rawValue, UpdateTestKit.otherID, "the package with an update comes first")
        XCTAssertEqual(WidgetLibraryListing.updatesFirst(items.reversed()).first?.id.rawValue, UpdateTestKit.otherID)
        XCTAssertEqual(ordered.first?.updateOffer?.entry.version, "1.1.0")
    }

    func testRollbackButtonOnlyWhenPreviousVersionExists() async throws {
        try await installed(UpdateTestKit.communityID, "1.0.0")
        var items = WidgetLibraryPackageItem.items(from: try await store.installedEnvelopes())
        XCTAssertEqual(items.map(\.canRollBack), [false])
        try await installed(UpdateTestKit.communityID, "1.1.0")
        items = WidgetLibraryPackageItem.items(from: try await store.installedEnvelopes())
        XCTAssertEqual(items.map(\.canRollBack), [true])

        await actions.rollback(WidgetPackageID(rawValue: UpdateTestKit.communityID))
        items = WidgetLibraryPackageItem.items(from: try await store.installedEnvelopes())
        XCTAssertEqual(items.first?.version, "1.0.0")
        XCTAssertEqual(items.map(\.canRollBack), [false], "only one previous version is kept")
    }

    // MARK: Install with consent

    func testInstallFromCatalogGoesThroughConsentBeforeStore() async throws {
        let entry = try publish(UpdateTestKit.communityID, "1.0.0", hosts: ["api.example.com"])
        await actions.requestInstall(entry)
        guard case .install(let pendingEntry, let request) = actions.pending else { return XCTFail("consent sheet expected") }
        XCTAssertEqual(pendingEntry, entry)
        XCTAssertEqual(request.newHosts, ["api.example.com"])
        XCTAssertTrue(request.isCommunity)
        var records = try await store.installedEnvelopes()
        XCTAssertTrue(records.isEmpty, "nothing is installed before approval")
        XCTAssertNil(permissions.grant(for: entry.id))

        // Cancelling leaves the store empty.
        actions.cancel()
        let cancelledApproval = await actions.approve()
        XCTAssertEqual(cancelledApproval, [])
        records = try await store.installedEnvelopes()
        XCTAssertTrue(records.isEmpty)

        await actions.requestInstall(entry)
        let ids = await actions.approve()
        XCTAssertEqual(ids, [entry.id])
        records = try await store.installedEnvelopes()
        XCTAssertEqual(records.map(\.envelope.manifest.id), [entry.id])
        XCTAssertEqual(records.first?.origin, .community)
        XCTAssertEqual(permissions.grant(for: entry.id)?.networkHosts, ["api.example.com"])
    }

    func testRevokedEntryNotInstallable() async throws {
        let entry = try publish(UpdateTestKit.communityID, "1.0.0")
        let revocation = WidgetRevocation(
            id: entry.id, versions: ["1.0.0"], reason: ["tr": "Güvensiz"], revokedAt: Date(timeIntervalSince1970: 0)
        )
        let item = try XCTUnwrap(WidgetLibraryPackageItem.items(
            from: [], catalog: snapshot([entry], revoked: [revocation]), hostVersion: "1.2.0"
        ).first)
        XCTAssertEqual(item.unavailable, .revoked(revocation))
        XCTAssertEqual(PackageUnavailableCopy(.revoked(revocation), languages: ["tr"]).detail, "Güvensiz")

        let (library, additions) = model(with: [item])
        library.add(item.widget)
        await Task.yield()
        XCTAssertNil(actions.pending)
        XCTAssertEqual(catalog.downloadCount, 0, "a revoked entry is not even downloaded")
        XCTAssertEqual(additions(), [])
        let records = try await store.installedEnvelopes()
        XCTAssertTrue(records.isEmpty)
    }

    func testHostUpdateRequiredShowsMessageAndDisablesInstall() async throws {
        let entry = try publish(UpdateTestKit.communityID, "1.0.0", minimumHostVersion: "9.0.0")
        let item = try XCTUnwrap(WidgetLibraryPackageItem.items(from: [], catalog: snapshot([entry]), hostVersion: "1.2.0").first)
        guard case .hostUpdateRequired(let needs) = item.unavailable else { return XCTFail("host update expected") }
        XCTAssertEqual(needs, ["MacMaxxing 9.0.0"])
        XCTAssertEqual(PackageUnavailableCopy(.hostUpdateRequired(needs)).title, L10n.tr("MacMaxxing güncellemesi gerekiyor"))

        let (library, additions) = model(with: [item])
        library.add(item.widget)
        await Task.yield()
        XCTAssertNil(actions.pending)
        XCTAssertEqual(catalog.downloadCount, 0)
        XCTAssertEqual(additions(), [])
    }

    func testCatalogInstallPlacesPackageOnlyAfterApproval() async throws {
        let entry = try publish(UpdateTestKit.communityID, "1.0.0")
        let item = try XCTUnwrap(WidgetLibraryPackageItem.items(from: [], catalog: snapshot([entry]), hostVersion: "1.2.0").first)
        let (library, additions) = model(with: [item])
        library.add(item.widget)
        for _ in 0..<50 where actions.pending == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertNotNil(actions.pending, "consent first")
        XCTAssertEqual(additions(), [], "not placed before approval")
        library.cancelCatalog()
        XCTAssertNil(actions.pending)
        XCTAssertEqual(additions(), [])
        let records = try await store.installedEnvelopes()
        XCTAssertTrue(records.isEmpty)
    }
}
