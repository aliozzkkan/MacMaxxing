import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// Launch-time migration (`PackageMigrationRunner`): installing the migration set, pre-granting,
/// marking raw values, capability configs, backups and the downgrade round trip.
@MainActor
final class PackageMigrationRunnerTests: LocalizedTestCase {
    private static let firstPageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    private static let secondPageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!
    private static let alpha = WidgetPackageID(rawValue: "app.macmaxxing.alpha")
    private static let calendarEntry = PackageMigrationEntry(
        legacyRawValue: "calendar",
        target: .package(alpha, bundled: false),
        settings: [.maximumRows(setting: "rows")],
        capabilityConfig: (capability: "demo.calendar", settings: [.appList(preference: ProductivityPreferences.awakeApps, setting: "apps")])
    )

    nonisolated(unsafe) private var root: URL!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("PackageMigrationRunner-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: migrationDirectory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    nonisolated private var migrationDirectory: URL { root.appendingPathComponent("MigrationWidgets", isDirectory: true) }

    // MARK: Runner

    func testEntryWhosePackageFailedToInstallKeepsTileAndRetries() async throws {
        let context = makeContext()
        try Data("{ bozuk".utf8).write(to: migrationDirectory.appendingPathComponent("\(Self.alpha.rawValue).mxwidget"))
        let settings = Self.settings(firstPage: [.legacy("calendar"), .legacy("notchHider")])
        var lines: [String] = []

        let first = await run(settings, context) { lines.append($0) }

        XCTAssertEqual(first.dashboardPages[0].visibleWidgets, [.legacy("calendar")], "the tile stays a built-in; the drop still runs")
        XCTAssertEqual(context.store.migratedLegacyWidgets, ["notchHider"])
        XCTAssertTrue(lines.contains { $0.contains(Self.alpha.rawValue) }, "the failed install is logged: \(lines)")
        XCTAssertTrue(lines.contains { $0.contains("dropped retired widget notchHider") })

        // Next launch, with a readable file: the migration runs.
        try Self.envelopeData(id: Self.alpha, version: "2.0.0")
            .write(to: migrationDirectory.appendingPathComponent("\(Self.alpha.rawValue).mxwidget"))
        let second = await run(first, context)

        XCTAssertEqual(second.dashboardPages[0].visibleWidgets, [.package(Self.alpha)])
        XCTAssertEqual(second.dashboardPages[0].widgetPlacements[.package(Self.alpha)], first.dashboardPages[0].widgetPlacements[.legacy("calendar")])
        XCTAssertEqual(context.store.migratedLegacyWidgets, ["notchHider", "calendar"])
    }

    func testV1OfficialRecordIsReplacedByV2FromMigrationFolder() async throws {
        let context = makeContext()
        try Self.writeV1Record(id: Self.alpha, version: "1.0.0", into: context.widgetsDirectory)
        try Self.envelopeData(id: Self.alpha, version: "2.0.0")
            .write(to: migrationDirectory.appendingPathComponent("\(Self.alpha.rawValue).mxwidget"))
        let before = try await context.packages.installedEnvelopes()
        XCTAssertEqual(before.map(\.envelope.manifest.version), ["1.0.0"])

        let migrated = await run(Self.settings(firstPage: [.legacy("calendar")]), context)

        let after = try await context.packages.installedEnvelopes()
        XCTAssertEqual(after.map(\.envelope.manifest.version), ["2.0.0"])
        XCTAssertNil(after.first?.envelope.legacySource, "the v2 package replaced the v1 record")
        XCTAssertEqual(after.first?.previousVersion, "1.0.0")
        XCTAssertTrue(migrated.visibleWidgets.contains(.package(Self.alpha)))
    }

    func testMigratedPackagesAreGrantedWithoutConsentSheet() async throws {
        let context = makeContext()
        let capabilities = [WidgetCapabilityRequirement(name: "demo.calendar", version: 1), WidgetCapabilityRequirement(name: "demo.files", version: 1)]
        try Self.envelopeData(id: Self.alpha, version: "2.0.0", capabilities: capabilities, hosts: ["api.example.com"])
            .write(to: migrationDirectory.appendingPathComponent("\(Self.alpha.rawValue).mxwidget"))

        _ = await run(Self.settings(firstPage: [.legacy("calendar")]), context)

        let grant = try XCTUnwrap(context.permissions.grant(for: Self.alpha))
        XCTAssertEqual(grant.capabilities, ["demo.calendar", "demo.files"])
        XCTAssertEqual(grant.networkHosts, ["api.example.com"])
        XCTAssertEqual(grant.version, "2.0.0")
        let installed = try await context.packages.installedEnvelopes()
        let manifest = try XCTUnwrap(installed.first?.envelope.manifest)
        let requests = context.permissions.newRequests(in: manifest)
        XCTAssertTrue(requests.capabilities.isEmpty && requests.hosts.isEmpty, "no consent sheet for a widget the user already had")
    }

    func testPreferencesOfUnplacedWidgetAreRekeyedWithoutInstall() async throws {
        let context = makeContext()
        try Self.envelopeData(id: Self.alpha, version: "2.0.0")
            .write(to: migrationDirectory.appendingPathComponent("\(Self.alpha.rawValue).mxwidget"))
        let preference = WidgetPreferences(maximumRows: 3)
        let settings = Self.settings(firstPage: [.legacy("mirror")], preferences: [.legacy("calendar"): preference])

        let migrated = await run(settings, context)

        XCTAssertEqual(migrated.widgetPreferences[.package(Self.alpha)], preference, "spec §8: kept for a later install")
        XCTAssertNil(migrated.widgetPreferences[.legacy("calendar")])
        let installed = try await context.packages.installedEnvelopes()
        XCTAssertTrue(installed.isEmpty, "nothing is installed for a widget on no page")
        XCTAssertNil(context.permissions.grant(for: Self.alpha), "no pre-grant without a placed tile")
        XCTAssertEqual(context.store.migratedLegacyWidgets, ["calendar"])
    }

    func testCapabilityConfigIsSeededOnceFromOldPreferences() async throws {
        let context = makeContext()
        let preference = WidgetPreferences(textOptions: [ProductivityPreferences.awakeApps: "com.b, com.a"])
        let settings = Self.settings(firstPage: [.legacy("mirror")], preferences: [.legacy("calendar"): preference])

        _ = await run(settings, context)
        XCTAssertEqual(context.configs.config(for: "demo.calendar"), .object(["apps": .array([.string("com.a"), .string("com.b")])]))

        // The capability owns it from now on: a later migration run never overwrites it.
        context.configs.setConfig(.object(["apps": .array([])]), for: "demo.calendar")
        let freshStore = SettingsStore(defaults: InMemoryTestDefaults())
        _ = await PackageMigrationRunner.run(
            settings: settings, store: freshStore, packageStore: context.packages, permissions: context.permissions,
            migrationDirectory: migrationDirectory, capabilityConfigs: context.configs, entries: [Self.calendarEntry], log: { _ in }
        )
        XCTAssertEqual(context.configs.config(for: "demo.calendar"), .object(["apps": .array([])]))
        XCTAssertEqual(context.defaults.data(forKey: "capability.demo.calendar.config").flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) },
                       .object(["apps": .array([])]))
    }

    func testOldDidMigrateSystemHealthFlagCountsAsMigrated() {
        let defaults = InMemoryTestDefaults()
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.migratedLegacyWidgets, [])
        defaults.set(true, forKey: "didMigrateSystemHealthPackage")
        XCTAssertEqual(store.migratedLegacyWidgets, ["systemHealth"])
        store.markMigrated(["notchHider"])
        XCTAssertEqual(store.migratedLegacyWidgets, ["systemHealth", "notchHider"])
        XCTAssertEqual(Set(defaults.stringArray(forKey: "migratedLegacyWidgets") ?? []), ["systemHealth", "notchHider"])
        XCTAssertEqual(PackageMigrationRunner.pendingLegacyRawValues(
            in: Self.settings(firstPage: [.legacy("systemHealth"), .legacy("notchHider"), .legacy("googleHealth")]),
            migrated: store.migratedLegacyWidgets
        ), ["googleHealth"])
    }

    func testMigrationSetPackagesAreListedAsAddable() throws {
        try Self.envelopeData(id: Self.alpha, version: "2.0.0")
            .write(to: migrationDirectory.appendingPathComponent("\(Self.alpha.rawValue).mxwidget"))
        let available = BundledWidgetPackages.migrationSet(directory: migrationDirectory)
        XCTAssertEqual(available.map(\.manifest.id), [Self.alpha])

        let items = WidgetLibraryPackageItem.items(from: [], migrationSet: available)
        XCTAssertEqual(items.map(\.id), [Self.alpha])
        XCTAssertEqual(items.first?.isInstalled, false)
        let installed = InstalledPackageRecord(envelope: available[0], origin: .bundled, installedAt: Date(), previousVersion: nil)
        let listed = WidgetLibraryPackageItem.items(from: [installed], migrationSet: available)
        XCTAssertEqual(listed.map(\.id), [Self.alpha], "an installed package is not listed twice")
        XCTAssertEqual(listed.first?.isInstalled, true)
    }

    // MARK: Downgrade round trip (Review Focus 1)

    func testLegacyEditAfterDowngradeRemapsEveryMigratedWidget() throws {
        let defaults = InMemoryTestDefaults(suiteName: "PackageMigrationRunnerTests.\(UUID().uuidString)")!
        let store = SettingsStore(defaults: defaults)
        let fileShelfLike = DashboardWidgetID.package(WidgetPackageID(rawValue: "app.macmaxxing.file-shelf"))
        let entries = PackageMigrationTable.entries.filter { $0.legacyWidget != nil }
        // 1.2 saved a migrated layout with an unmapped package on the second page.
        store.save(Self.settings(firstPage: [.legacy("mirror")], secondPage: [fileShelfLike]))
        store.markMigrated(Set(entries.map(\.legacyRawValue)))

        // 1.1.x then widens the first page, places every migrated or retired widget on it and moves
        // the mirror (itself a migrated widget now); it does not know the second page's package.
        var legacyWidgets: [String] = []
        var sizes: [String: String] = [:]
        var placements: [String: String] = [:]
        for (index, entry) in entries.enumerated() {
            legacyWidgets.append(entry.legacyRawValue)
            sizes[entry.legacyRawValue] = "2x1"
            placements[entry.legacyRawValue] = "\(index % 8 * 2),\(index / 8)"
        }
        placements["mirror"] = "14,3"
        Self.writeLegacyLayoutAsShippedApp(defaults, widgets: legacyWidgets, sizes: sizes, placements: placements)

        let loaded = store.load()

        let first = try XCTUnwrap(loaded.dashboardPages.first { $0.id == Self.firstPageID })
        for entry in entries {
            let legacy = DashboardWidgetID.legacy(entry.legacyRawValue)
            XCTAssertFalse(first.visibleWidgets.contains(legacy), "\(entry.legacyRawValue) must not come back as a built-in")
            guard let package = entry.packageID.map(DashboardWidgetID.package) else { continue }
            XCTAssertTrue(first.visibleWidgets.contains(package), "\(entry.legacyRawValue) maps to its package")
            XCTAssertEqual(first.widgetPlacements[package].map { "\($0.column),\($0.row)" }, placements[entry.legacyRawValue])
            XCTAssertEqual(first.widgetSizes[package]?.rawValue, "2x1")
        }
        let mirrorPackage = try XCTUnwrap(entries.first { $0.legacyRawValue == "mirror" }?.packageID)
        XCTAssertEqual(first.widgetPlacements[.package(mirrorPackage)], AppWidgetPlacement(column: 14, row: 3), "the older app's move wins")
        let second = try XCTUnwrap(loaded.dashboardPages.first { $0.id == Self.secondPageID })
        XCTAssertEqual(second.visibleWidgets, [fileShelfLike], "an unmapped package is re-added on its own page")
        XCTAssertEqual(Set(loaded.visibleWidgets), Set(first.visibleWidgets))
    }

    // MARK: Backups (plan decision 10)

    func testBackupRoundTripKeepsPackageSettings() throws {
        let source = InMemoryTestDefaults()
        let target = InMemoryTestDefaults()
        let package = DashboardWidgetID.package(Self.alpha)
        let instance = WidgetInstanceID(pageID: Self.firstPageID, widget: package).storageKey
        var preference = WidgetPreferences(maximumRows: 4, integerOptions: [WidgetTextSizing.optionKey: 120])
        preference.textOptions[WidgetAppearancePreferences.surfaceColorKey] = "334455"
        preference.textOptions["apiToken"] = "secret-value"
        SettingsStore(defaults: source).save(Self.settings(firstPage: [package], preferences: [package: preference])
            .replacingPackageState(packageWidgetSettings: [instance: ["rows": .number(4), "city": .string("İzmir")]]))

        let exported = SettingsTransferService.safeExportValues(from: source)
        XCTAssertNotNil(exported["packageWidgetPreferences"])
        XCTAssertNotNil(exported["packageWidgetSettings"])
        let result = SettingsTransferService.applyImportedValues(exported, to: target)
        XCTAssertEqual(result.skippedCount, 0)

        let loaded = SettingsStore(defaults: target).load()
        XCTAssertEqual(loaded.packageWidgetSettings[instance], ["rows": .number(4), "city": .string("İzmir")])
        var expected = preference
        expected.textOptions["apiToken"] = nil
        XCTAssertEqual(loaded.widgetPreferences[package], expected, "package preferences are scrubbed like built-in content")
        XCTAssertTrue(loaded.visibleWidgets.contains(package))
    }

    func testImportingLegacyOnlyBackupMigratesItsLayout() async throws {
        let context = makeContext()
        let bundled = try Data(contentsOf: Self.repositoryRoot.appendingPathComponent("Resources/BundledWidgets/app.macmaxxing.system-health.mxwidget"))
        try await context.packages.installEnvelope(data: bundled, origin: .bundled, expectedSHA256: nil)
        // The machine already runs 1.2 with a package on its home page.
        let current = DashboardWidgetID.package(WidgetPackageID(rawValue: "app.macmaxxing.file-shelf"))
        context.store.save(Self.settings(firstPage: [current]))
        context.store.markMigrated(["systemHealth"])

        // A 1.1.x backup: legacy keys only.
        let legacyPages = """
        [{
          "id": "\(Self.firstPageID.uuidString)", "name": "Ana Sayfa", "nameKind": {"home": {}},
          "visibleWidgets": ["systemHealth", "notchHider", "mirror"],
          "widgetSizes": ["systemHealth", "4x2", "notchHider", "2x1", "mirror", "2x2"],
          "widgetPlacements": ["systemHealth", {"column": 4, "row": 0}, "notchHider", {"column": 0, "row": 3}, "mirror", {"column": 0, "row": 0}],
          "canvasSize": "8x4"
        }]
        """
        SettingsTransferService.applyImportedValues([
            "dashboardPages": Data(legacyPages.utf8),
            "visibleWidgets": ["systemHealth", "notchHider", "mirror"],
            "widgetSizes": ["systemHealth": "4x2", "notchHider": "2x1", "mirror": "2x2"],
            "widgetPlacements": ["systemHealth": "4,0", "notchHider": "0,3", "mirror": "0,0"]
        ], to: context.defaults)

        var lines: [String] = []
        let migrated = await run(context.store.load(), context, entries: PackageMigrationTable.entries) { lines.append($0) }

        let page = try XCTUnwrap(migrated.dashboardPages.first { $0.id == Self.firstPageID })
        let systemHealth = DashboardWidgetID.package(LegacyPackageMapping.systemHealthPackageID)
        XCTAssertEqual(page.widgetPlacements[systemHealth], AppWidgetPlacement(column: 4, row: 0))
        XCTAssertEqual(page.widgetSizes[systemHealth], .fourByTwo)
        XCTAssertTrue(page.visibleWidgets.contains(.legacy("mirror")))
        XCTAssertFalse(page.visibleWidgets.contains(.legacy("notchHider")))
        XCTAssertTrue(page.visibleWidgets.contains(current), "the restore keeps the package placed on this machine")
        XCTAssertTrue(lines.contains { $0.contains("dropped retired widget notchHider") })
        XCTAssertTrue(context.store.migratedLegacyWidgets.isSuperset(of: ["systemHealth", "notchHider"]))
    }

    // MARK: Helpers

    private struct Context {
        let defaults: UserDefaults
        let store: SettingsStore
        let packages: WidgetPackageStore
        let permissions: WidgetPermissionStore
        let configs: CapabilityConfigStore
        let widgetsDirectory: URL
    }

    private func makeContext() -> Context {
        let defaults = InMemoryTestDefaults()
        let widgets = root.appendingPathComponent("Widgets", isDirectory: true)
        return Context(
            defaults: defaults,
            store: SettingsStore(defaults: defaults),
            packages: WidgetPackageStore(rootURL: widgets, supportsCapability: { _ in true }),
            permissions: WidgetPermissionStore(defaults: defaults),
            configs: CapabilityConfigStore(defaults: defaults),
            widgetsDirectory: widgets
        )
    }

    private func run(
        _ settings: AppSettings,
        _ context: Context,
        entries: [PackageMigrationEntry] = [calendarEntry] + PackageMigrationTable.entries.filter(\.isDropped),
        log: @escaping (String) -> Void = { _ in }
    ) async -> AppSettings {
        await PackageMigrationRunner.run(
            settings: settings,
            store: context.store,
            packageStore: context.packages,
            permissions: context.permissions,
            migrationDirectory: migrationDirectory,
            capabilityConfigs: context.configs,
            entries: entries,
            log: log
        )
    }

    static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private static func settings(
        firstPage: [DashboardWidgetID],
        secondPage: [DashboardWidgetID] = [],
        preferences: [DashboardWidgetID: WidgetPreferences] = [:]
    ) -> AppSettings {
        let canvas = WidgetCanvasSize(columns: 8, rows: 4)
        func page(_ id: UUID, _ name: String, _ kind: DashboardPage.NameKind, _ widgets: [DashboardWidgetID]) -> DashboardPage {
            var sizes: [DashboardWidgetID: AppWidgetSize] = [:]
            var placements: [DashboardWidgetID: AppWidgetPlacement] = [:]
            for (index, widget) in widgets.enumerated() {
                sizes[widget] = .twoByTwo
                placements[widget] = AppWidgetPlacement(column: index * 2, row: 0)
            }
            return DashboardPage(id: id, name: name, nameKind: kind, visibleWidgets: widgets, widgetSizes: sizes, widgetPlacements: placements, canvasSize: canvas)
        }
        let pages = [page(firstPageID, "Ana Sayfa", .home, firstPage), page(secondPageID, "Sayfa 2", .numbered(2), secondPage)]
        return AppSettings(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: pages[0].visibleWidgets,
            widgetSizes: pages[0].widgetSizes,
            widgetPlacements: pages[0].widgetPlacements,
            widgetPreferences: preferences,
            canvasSize: canvas,
            dashboardPages: pages,
            activeDashboardPageID: firstPageID
        )
    }

    static func envelopeData(
        id: WidgetPackageID,
        version: String,
        capabilities: [WidgetCapabilityRequirement] = [],
        hosts: [String] = []
    ) throws -> Data {
        let node = WidgetViewNode.vstack(spacing: nil, children: [.text("{{state.primaryText}}", style: .value)])
        let envelope = WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: id,
                version: version,
                author: WidgetPackageAuthor(name: "MacMaxxing"),
                presentation: WidgetPackagePresentation(
                    title: "Alfa", summary: "Deneme paketi.", category: "Planlama", systemImageName: "calendar",
                    defaultSize: .twoByTwo, allowedSizes: [.twoByTwo, .twoByThree, .twoByFour]
                ),
                capabilities: capabilities,
                allowedNetworkHosts: hosts
            ),
            views: ["2x2": node, "2x3": node, "2x4": node]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    /// A v1 official record as phase-0 marketplace installs left it: a top-level `<id>.mxwidget`.
    private static func writeV1Record(id: WidgetPackageID, version: String, into directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest = WidgetPackageManifest(
            id: id,
            version: version,
            author: WidgetPackageAuthor(name: "MacMaxxing"),
            presentation: WidgetPackagePresentation(
                title: "Alfa", summary: "Eski paket.", category: "Planlama", systemImageName: "calendar",
                defaultSize: .twoByTwo, allowedSizes: [.twoByTwo]
            ),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "21°", updatedAt: Date(timeIntervalSince1970: 0))),
            refreshIntervalSeconds: 60
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let package = InstalledWidgetPackage(manifest: manifest, origin: .official, installedAt: Date(), grantedCapabilities: [])
        try encoder.encode(package).write(to: directory.appendingPathComponent("\(id.rawValue).mxwidget"))
    }

    /// Writes the first page's layout keys the way the shipped 1.1.x app saves them (both pages kept).
    private static func writeLegacyLayoutAsShippedApp(
        _ defaults: UserDefaults,
        widgets: [String],
        sizes: [String: String],
        placements: [String: String]
    ) {
        func pairs(_ values: [String: String], encode: (String) -> String) -> String {
            widgets.map { "\"\($0)\", \(encode(values[$0]!))" }.joined(separator: ", ")
        }
        let pages = """
        [{
          "id": "\(firstPageID.uuidString)", "name": "Ana Sayfa", "nameKind": {"home": {}},
          "visibleWidgets": [\(widgets.map { "\"\($0)\"" }.joined(separator: ", "))],
          "widgetSizes": [\(pairs(sizes) { "\"\($0)\"" })],
          "widgetPlacements": [\(pairs(placements) { value in
              let parts = value.split(separator: ",")
              return "{\"column\": \(parts[0]), \"row\": \(parts[1])}"
          })],
          "canvasSize": "16x4"
        }, {
          "id": "\(secondPageID.uuidString)", "name": "Sayfa 2", "nameKind": {"numbered": {"_0": 2}},
          "visibleWidgets": [], "widgetSizes": [], "widgetPlacements": [],
          "canvasSize": "8x4"
        }]
        """
        defaults.set(Data(pages.utf8), forKey: "dashboardPages")
        defaults.set(widgets, forKey: "visibleWidgets")
        defaults.set(sizes, forKey: "widgetSizes")
        defaults.set(placements, forKey: "widgetPlacements")
        defaults.set("16x4", forKey: "canvasSize")
        for widget in LegacyWidgetRawValue.all {
            let prefix = "widget.preference.\(widget)"
            if let size = sizes[widget] { defaults.set(size, forKey: "\(prefix).size") } else { defaults.removeObject(forKey: "\(prefix).size") }
            if let placement = placements[widget] {
                defaults.set(placement, forKey: "\(prefix).placement")
            } else {
                defaults.removeObject(forKey: "\(prefix).placement")
            }
        }
    }
}
