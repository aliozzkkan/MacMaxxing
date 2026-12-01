import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// Reads one value under a lock; the fake reader and alert sink are called from the capability's actor.
private final class Recorder<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Value] = []
    var all: [Value] { lock.withLock { values } }
    func append(_ value: Value) { lock.withLock { values.append(value) } }
}

/// System Health as the first bundled widget package: settings migration, legacy-key
/// projection for older app versions, the `system.health` capability and the bundled file.
@MainActor
final class SystemHealthPackageMigrationTests: LocalizedTestCase {
    private static let firstPageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private static let secondPageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A2")!
    private static let builtIn = DashboardWidgetID.legacy("systemHealth")
    private static let package = DashboardWidgetID.package(LegacyPackageMapping.systemHealthPackageID)

    nonisolated(unsafe) private var storageDirectory: URL!

    override func setUp() {
        super.setUp()
        storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SystemHealthPackageTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: storageDirectory)
        super.tearDown()
    }

    // MARK: Migration

    func testMigrationMovesSystemHealthPlacementSizeAndPreferences() throws {
        let preference = WidgetPreferences(
            refreshIntervalSeconds: 5,
            maximumRows: 8,
            booleanOptions: [ProductivityPreferences.systemHealthAlerts: true, "showGPU": false],
            integerOptions: [WidgetTextSizing.optionKey: 120]
        )
        let settings = Self.twoPageSettings(preferences: [Self.builtIn: preference])

        let migrated = settings.migratingSystemHealthToPackage()

        for (pageID, size, placement) in [
            (Self.firstPageID, AppWidgetSize.fourByTwo, AppWidgetPlacement(column: 3, row: 0)),
            (Self.secondPageID, AppWidgetSize.twoByThree, AppWidgetPlacement(column: 0, row: 0))
        ] {
            let page = try XCTUnwrap(migrated.dashboardPages.first { $0.id == pageID })
            XCTAssertFalse(page.visibleWidgets.contains(Self.builtIn))
            XCTAssertTrue(page.visibleWidgets.contains(Self.package))
            XCTAssertEqual(page.widgetSizes[Self.package], size)
            XCTAssertEqual(page.widgetPlacements[Self.package], placement)
            XCTAssertNil(page.widgetSizes[Self.builtIn])
            XCTAssertNil(page.widgetPlacements[Self.builtIn])
            let key = WidgetInstanceID(pageID: pageID, widget: Self.package).storageKey
            XCTAssertEqual(migrated.packageWidgetSettings[key]?["alerts"], .bool(true))
            XCTAssertEqual(migrated.packageWidgetSettings[key]?["showGPU"], .bool(false))
        }
        // Other widgets and their order are untouched.
        let first = try XCTUnwrap(migrated.dashboardPages.first { $0.id == Self.firstPageID })
        XCTAssertEqual(first.visibleWidgets, [.legacy("calendar"), Self.package])
        XCTAssertEqual(first.widgetPlacements[.legacy("calendar")], AppWidgetPlacement(column: 0, row: 0))
        // The active page mirror follows.
        XCTAssertEqual(migrated.visibleWidgets, [.legacy("calendar"), Self.package])
        XCTAssertEqual(migrated.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 0))
        XCTAssertEqual(migrated.widgetPreferences[Self.package], preference)
        XCTAssertNil(migrated.widgetPreferences[Self.builtIn])
    }

    func testMigrationRunsOnceAndIsIdempotent() async throws {
        let settings = Self.twoPageSettings(preferences: [
            Self.builtIn: WidgetPreferences(booleanOptions: [ProductivityPreferences.systemHealthAlerts: true])
        ])
        let once = settings.migratingSystemHealthToPackage()
        XCTAssertEqual(once.migratingSystemHealthToPackage(), once)

        let defaults = InMemoryTestDefaults()
        let store = SettingsStore(defaults: defaults)
        let packages = WidgetPackageStore(rootURL: storageDirectory.appendingPathComponent("Widgets"), supportsCapability: { _ in true })
        func run(_ settings: AppSettings) async -> AppSettings {
            await PackageMigrationRunner.run(
                settings: settings, store: store, packageStore: packages,
                permissions: WidgetPermissionStore(defaults: defaults),
                migrationDirectory: storageDirectory.appendingPathComponent("MigrationWidgets"),
                capabilityConfigs: CapabilityConfigStore(defaults: defaults), log: { _ in }
            )
        }
        // Never before the bundled package is installed.
        let beforeInstall = await run(settings)
        XCTAssertEqual(beforeInstall, settings)
        XCTAssertFalse(store.migratedLegacyWidgets.contains("systemHealth"))
        let bundled = try Data(contentsOf: Self.repositoryRoot.appendingPathComponent("Resources/BundledWidgets/app.macmaxxing.system-health.mxwidget"))
        try await packages.installEnvelope(data: bundled, origin: .bundled, expectedSHA256: nil)
        let due = await run(settings)
        XCTAssertEqual(due, once)
        XCTAssertTrue(store.migratedLegacyWidgets.contains("systemHealth"))
        // Done once: a later launch does not run it again, even on a layout with the built-in.
        let later = await run(settings)
        XCTAssertEqual(later, settings)
    }

    func testMigrationKeepsSettingsOfUnplacedSystemHealth() {
        let preference = WidgetPreferences(booleanOptions: [ProductivityPreferences.systemHealthAlerts: true, "showDisk": false])
        let settings = AppSettings(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("calendar")],
            widgetSizes: [.legacy("calendar"): .threeByTwo],
            widgetPlacements: [.legacy("calendar"): AppWidgetPlacement(column: 0, row: 0)],
            widgetPreferences: [Self.builtIn: preference]
        )

        let migrated = settings.migratingSystemHealthToPackage()

        XCTAssertEqual(migrated.widgetPreferences[Self.package], preference, "spec §8: kept for a later install")
        XCTAssertNil(migrated.widgetPreferences[Self.builtIn])
        XCTAssertEqual(migrated.visibleWidgets, [.legacy("calendar")])
        XCTAssertTrue(migrated.packageWidgetSettings.isEmpty, "no instance exists to carry package settings")
    }

    func testMigrationKeepsEveryOldSizeIncludingLargeAndOneRowSizes() throws {
        let presentation = try Self.pilotEnvelope().manifest.presentation
        let canvas = WidgetCanvasSize(columns: 16, rows: 4)
        for size in WidgetCatalog.allWidgetSizes {
            let placement = AppWidgetPlacement(column: 2, row: 0)
            let page = DashboardPage(
                id: Self.firstPageID, name: "Ana Sayfa", nameKind: .home,
                visibleWidgets: [Self.builtIn], widgetSizes: [Self.builtIn: size], widgetPlacements: [Self.builtIn: placement],
                canvasSize: canvas
            )
            let migrated = AppSettings(
                refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
                visibleWidgets: page.visibleWidgets, widgetSizes: page.widgetSizes, widgetPlacements: page.widgetPlacements,
                canvasSize: canvas, dashboardPages: [page], activeDashboardPageID: Self.firstPageID
            ).migratingSystemHealthToPackage()
            // What the app does next: sanitize with the installed package's presentation.
            let sanitized = AppSettings.sanitized(
                refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
                visibleWidgets: migrated.visibleWidgets, widgetSizes: migrated.widgetSizes,
                widgetPlacements: migrated.widgetPlacements, canvasSize: canvas,
                dashboardPages: migrated.dashboardPages, activeDashboardPageID: Self.firstPageID,
                packages: [LegacyPackageMapping.systemHealthPackageID: presentation]
            )
            XCTAssertEqual(sanitized.widgetSizes[Self.package], size, size.rawValue)
            XCTAssertEqual(sanitized.widgetPlacements[Self.package], placement, size.rawValue)
        }
    }

    func testMigrationCarriesTheOldRefreshInterval() {
        let migrated = Self.twoPageSettings(preferences: [Self.builtIn: WidgetPreferences(refreshIntervalSeconds: 30)])
            .migratingSystemHealthToPackage()
        let key = WidgetInstanceID(pageID: Self.firstPageID, widget: Self.package).storageKey
        XCTAssertEqual(migrated.packageWidgetSettings[key]?["refreshIntervalSeconds"], .number(30))
    }

    func testReaddedPackageIsSeededFromMigratedPreferencesButResetSticks() {
        let preference = WidgetPreferences(booleanOptions: [ProductivityPreferences.systemHealthAlerts: true])
        let removed = AppSettings(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: [.legacy("calendar")],
            widgetSizes: [.legacy("calendar"): .threeByTwo],
            widgetPlacements: [.legacy("calendar"): AppWidgetPlacement(column: 0, row: 0)],
            widgetPreferences: [Self.package: preference],
            activeDashboardPageID: Self.firstPageID
        )
        let readded = AppSettings(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: [.legacy("calendar"), Self.package],
            widgetSizes: [.legacy("calendar"): .threeByTwo, Self.package: .fourByTwo],
            widgetPlacements: [.legacy("calendar"): AppWidgetPlacement(column: 0, row: 0), Self.package: AppWidgetPlacement(column: 3, row: 0)],
            widgetPreferences: [Self.package: preference],
            activeDashboardPageID: Self.firstPageID
        )
        let key = WidgetInstanceID(pageID: readded.activeDashboardPageID, widget: Self.package).storageKey

        let seeded = readded.seedingNewMigratedPackageInstances(previous: removed)
        XCTAssertEqual(seeded.packageWidgetSettings[key]?["alerts"], .bool(true), "a re-added widget keeps the alerts opt-in")

        // "Varsayılana dön" on an instance that stays placed drops its values and is not re-seeded.
        let reset = seeded.replacingPackageState(packageWidgetSettings: [:])
        XCTAssertNil(reset.seedingNewMigratedPackageInstances(previous: seeded).packageWidgetSettings[key])
    }

    func testImportedLegacyBackupAfterMigrationShowsThePackage() throws {
        try Self.withIsolatedDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            store.save(Self.twoPageSettings(preferences: [:]).migratingSystemHealthToPackage())
            store.markMigrated(["systemHealth"])
            let legacyPages = """
            [{
              "id": "\(Self.firstPageID.uuidString)", "name": "Ana Sayfa", "nameKind": {"home": {}},
              "visibleWidgets": ["systemHealth", "mirror"],
              "widgetSizes": ["systemHealth", "4x4", "mirror", "2x2"],
              "widgetPlacements": ["systemHealth", {"column": 0, "row": 0}, "mirror", {"column": 4, "row": 0}],
              "canvasSize": "8x4"
            }]
            """

            SettingsTransferService.applyImportedValues(
                [
                    "dashboardPages": Data(legacyPages.utf8),
                    "visibleWidgets": ["systemHealth", "mirror"],
                    "widgetSizes": ["systemHealth": "4x4", "mirror": "2x2"],
                    "widgetPlacements": ["systemHealth": "0,0", "mirror": "4,0"],
                    "widget.preference.systemHealth.size": "4x4",
                    "widget.preference.systemHealth.placement": "0,0",
                    "canvasSize": "8x4"
                ],
                to: defaults
            )
            let loaded = store.load()

            let page = try XCTUnwrap(loaded.dashboardPages.first { $0.id == Self.firstPageID })
            XCTAssertEqual(page.visibleWidgets, [Self.package, .legacy("mirror")])
            XCTAssertEqual(page.widgetSizes[Self.package], .fourByFour)
            XCTAssertFalse(loaded.dashboardPages.flatMap(\.visibleWidgets).contains(Self.builtIn))
            XCTAssertEqual(loaded.visibleWidgets, [Self.package, .legacy("mirror")])
        }
    }

    func testFullLayoutDerivedFromLegacyBackupIsReadAsThePackage() throws {
        // SettingsTransferService derives V2 from a legacy-only backup, so V2 and legacy match and
        // V2 is used as is; after the migration its built-in must still be read as the package.
        let page = DashboardPage(
            id: Self.firstPageID, name: "Ana Sayfa", nameKind: .home,
            visibleWidgets: [Self.builtIn], widgetSizes: [Self.builtIn: .fourByFour],
            widgetPlacements: [Self.builtIn: AppWidgetPlacement(column: 0, row: 0)], canvasSize: .default
        )
        let layout = SettingsStore.reconciledDashboardLayout(
            legacyPages: [page],
            fullPages: [page],
            legacyActivePage: SettingsStore.DashboardActivePageContent(page),
            activePageID: Self.firstPageID,
            migratedLegacyWidgets: ["systemHealth"]
        )
        let loaded = try XCTUnwrap(layout.pages?.first)
        XCTAssertEqual(loaded.visibleWidgets, [Self.package])
        XCTAssertEqual(loaded.widgetSizes[Self.package], .fourByFour)
        XCTAssertEqual(layout.activePage.visibleWidgets, [Self.package])
    }

    func testHiddenDashboardStopsSamplingAndShowingResumesIt() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = SystemHealthCapability(interval: .milliseconds(50), read: { Self.snapshot(cpu: 38, memory: 67) }, alerts: { _, _ in })
        await registry.register(capability)
        let host = makeHost(registry: registry)
        let record = InstalledPackageRecord(envelope: try Self.pilotEnvelope(), origin: .bundled, installedAt: Date(), previousVersion: nil)
        let instance = WidgetInstanceID(pageID: Self.firstPageID, widget: Self.package)
        host.sync(pages: [PackageWidgetTestFixture.page(id: Self.firstPageID, widgets: [Self.package])], records: [record], settings: [:])
        await waitUntil("pilot state") { host.tiles[instance]?.state["summary"] == .string("CPU %38") }

        host.setPanelVisible(false)
        await host.waitForVisibility()
        let hiddenSampling = await capability.isSampling
        XCTAssertFalse(hiddenSampling, "no sampling while the dashboard is hidden")
        XCTAssertEqual(host.tiles[instance]?.status, .running, "the card keeps its last state")
        XCTAssertEqual(host.tiles[instance]?.state["summary"], .string("CPU %38"))

        host.setPanelVisible(true)
        await host.waitForVisibility()
        let shownSampling = await capability.isSampling
        XCTAssertTrue(shownSampling)
        host.stopAll()
        await host.waitForLifecycle()
    }

    func testInstanceStartedWhileHiddenOptsInAndRefreshesWhenTheDashboardShows() async throws {
        let registry = WidgetCapabilityRegistry()
        let alerts = Recorder<Bool>()
        // The next capability sample after the show evaluates alerts with the re-sent opt-in.
        let capability = SystemHealthCapability(
            interval: .milliseconds(100),
            read: { Self.snapshot(cpu: 38, memory: 67) },
            alerts: { _, enabled in alerts.append(enabled) }
        )
        await registry.register(capability)
        let host = makeHost(registry: registry)
        let record = InstalledPackageRecord(envelope: try Self.pilotEnvelope(), origin: .bundled, installedAt: Date(), previousVersion: nil)
        let instance = WidgetInstanceID(pageID: Self.firstPageID, widget: Self.package)
        // As at launch: the dashboard is hidden before any package starts.
        host.setPanelVisible(false)
        await host.waitForVisibility()
        host.sync(
            pages: [PackageWidgetTestFixture.page(id: Self.firstPageID, widgets: [Self.package])],
            records: [record],
            // A long poll interval, so only the show event can bring data within the test.
            settings: [instance.storageKey: ["alerts": .bool(true), "refreshIntervalSeconds": .number(600)]]
        )
        await waitUntil("script running") { host.tiles[instance]?.status == .running }
        await host.waitForLifecycle()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(host.tiles[instance]?.state["summary"], "nothing is sampled while hidden")
        XCTAssertTrue(alerts.all.isEmpty)

        host.setPanelVisible(true)
        await host.waitForVisibility()

        await waitUntil(timeout: 3, "refresh right when the dashboard shows") {
            host.tiles[instance]?.state["summary"] == .string("CPU %38")
        }
        await waitUntil(timeout: 3, "the alerts opt-in made while hidden reaches the capability") { alerts.all.contains(true) }
        host.stopAll()
        await host.waitForLifecycle()
    }

    func testAlertsStayOnWhileAnyInstanceOptsInAndFollowShownRows() async throws {
        let alerts = Recorder<(Bool, [String])>()
        let capability = SystemHealthCapability(interval: .seconds(60), read: { Self.snapshot(cpu: 38, memory: 67) }, alerts: { snapshot, enabled in
            alerts.append((enabled, snapshot.rows.map(\.id)))
        })
        let first = WidgetInstanceID(pageID: Self.firstPageID, widget: Self.package)
        let second = WidgetInstanceID(pageID: Self.secondPageID, widget: Self.package)
        _ = try await capability.invoke(method: "setAlerts", arguments: .object(["enabled": .bool(true), "shown": .array([.string("cpu")])]), from: first)
        _ = try await capability.invoke(method: "setAlerts", arguments: .object(["enabled": .bool(false)]), from: second)
        await capability.start()
        _ = try await capability.invoke(method: "snapshot", arguments: .null, from: second)
        XCTAssertEqual(alerts.all.last?.0, true, "one opted-in instance keeps alerts on")
        XCTAssertEqual(alerts.all.last?.1, ["cpu"], "alerts consider only the rows that instance shows")
        await capability.stop()

        await capability.instanceReleased(first)
        let evaluations = alerts.all.count
        await capability.start()  // samples right away
        await waitUntil("a new sample") { alerts.all.count > evaluations }
        await capability.stop()
        XCTAssertEqual(alerts.all.last?.0, false, "the removed instance's opt-in is dropped")
    }

    func testStatusConsidersOnlyShownRows() {
        let snapshot = Self.snapshot(cpu: 95, memory: 20)
        XCTAssertEqual(SystemHealthCapability.value(for: snapshot, history: [])["status"], .string("critical"))
        XCTAssertEqual(
            SystemHealthCapability.value(for: snapshot, history: [], shown: ["memory", "disk", "thermal"])["status"],
            .string("ok"),
            "a hidden CPU row does not raise the status"
        )
    }

    func testMigratedPackageKeepsStoredInstanceSettings() {
        let key = WidgetInstanceID(pageID: Self.firstPageID, widget: Self.package).storageKey
        let settings = Self.twoPageSettings(
            preferences: [Self.builtIn: WidgetPreferences(booleanOptions: [ProductivityPreferences.systemHealthAlerts: true])]
        ).replacingPackageState(packageWidgetSettings: [key: ["alerts": .bool(false)]])

        let migrated = settings.migratingSystemHealthToPackage()

        XCTAssertEqual(migrated.packageWidgetSettings[key]?["alerts"], .bool(false), "a newer package value wins")
    }

    // MARK: Ruling 24 — the legacy keys keep showing System Health to an older app

    func testMigratedLayoutStaysVisibleToShippedApp() throws {
        try Self.withIsolatedDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            let preference = WidgetPreferences(booleanOptions: [ProductivityPreferences.systemHealthAlerts: true])
            store.save(Self.twoPageSettings(preferences: [Self.builtIn: preference]).migratingSystemHealthToPackage())
            store.markMigrated(["systemHealth"])

            let pagesData = try XCTUnwrap(defaults.data(forKey: "dashboardPages"))
            let pages = try JSONDecoder().decode([ShippedDashboardPage].self, from: pagesData)
            let first = try XCTUnwrap(pages.first { $0.id == Self.firstPageID })
            XCTAssertEqual(first.visibleWidgets, ["calendar", "systemHealth"])
            XCTAssertEqual(first.widgetSizes["systemHealth"], .fourByTwo)
            XCTAssertEqual(first.widgetPlacements["systemHealth"], AppWidgetPlacement(column: 3, row: 0))
            let second = try XCTUnwrap(pages.first { $0.id == Self.secondPageID })
            XCTAssertEqual(second.widgetSizes["systemHealth"], .twoByThree)
            XCTAssertEqual(second.widgetPlacements["systemHealth"], AppWidgetPlacement(column: 0, row: 0))
            XCTAssertFalse(String(decoding: pagesData, as: UTF8.self).contains("app.macmaxxing.system-health"))

            XCTAssertEqual(defaults.stringArray(forKey: "visibleWidgets"), ["calendar", "systemHealth"])
            XCTAssertEqual((defaults.dictionary(forKey: "widgetSizes") as? [String: String])?["systemHealth"], "4x2")
            XCTAssertEqual((defaults.dictionary(forKey: "widgetPlacements") as? [String: String])?["systemHealth"], "3,0")
            XCTAssertEqual(defaults.string(forKey: "widget.preference.systemHealth.placement"), "3,0")
            let content = try XCTUnwrap(defaults.data(forKey: "widget.preference.systemHealth.content"))
            XCTAssertEqual(try JSONDecoder().decode(WidgetPreferences.self, from: content), preference)
        }
    }

    func testMigratedLayoutLoadSaveLoadIsStable() throws {
        try Self.withIsolatedDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            let preference = WidgetPreferences(booleanOptions: ["showUptime": false])
            store.save(Self.twoPageSettings(preferences: [Self.builtIn: preference]).migratingSystemHealthToPackage())
            store.markMigrated(["systemHealth"])

            let loaded = store.load()
            let first = try XCTUnwrap(loaded.dashboardPages.first { $0.id == Self.firstPageID })
            XCTAssertEqual(first.visibleWidgets, [.legacy("calendar"), Self.package])
            XCTAssertEqual(first.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 0))
            XCTAssertEqual(first.widgetSizes[Self.package], .fourByTwo)
            XCTAssertFalse(loaded.dashboardPages.flatMap(\.visibleWidgets).contains(Self.builtIn))
            XCTAssertEqual(loaded.widgetPreferences[Self.package], preference)
            XCTAssertNil(loaded.widgetPreferences[Self.builtIn])

            store.save(loaded)
            let reloaded = store.load()
            XCTAssertEqual(reloaded, loaded)
        }
    }

    func testOlderAppMovingSystemHealthMovesThePackage() throws {
        try Self.withIsolatedDefaults { defaults in
            let store = SettingsStore(defaults: defaults)
            store.save(Self.twoPageSettings(preferences: [:]).migratingSystemHealthToPackage())
            store.markMigrated(["systemHealth"])
            // 1.1.x moves System Health on the first page and removes it from the second.
            Self.writeLegacyLayoutAsShippedApp(
                defaults,
                pages: """
                [{
                  "id": "\(Self.firstPageID.uuidString)", "name": "Ana Sayfa", "nameKind": {"home": {}},
                  "visibleWidgets": ["calendar", "systemHealth"],
                  "widgetSizes": ["calendar", "3x2", "systemHealth", "4x2"],
                  "widgetPlacements": ["calendar", {"column": 0, "row": 0}, "systemHealth", {"column": 3, "row": 2}],
                  "canvasSize": "8x4"
                }, {
                  "id": "\(Self.secondPageID.uuidString)", "name": "Sayfa 2", "nameKind": {"numbered": {"_0": 2}},
                  "visibleWidgets": [], "widgetSizes": [], "widgetPlacements": [],
                  "canvasSize": "8x4"
                }]
                """,
                visible: ["calendar", "systemHealth"],
                sizes: ["calendar": "3x2", "systemHealth": "4x2"],
                placements: ["calendar": "0,0", "systemHealth": "3,2"]
            )

            let loaded = store.load()

            let first = try XCTUnwrap(loaded.dashboardPages.first { $0.id == Self.firstPageID })
            XCTAssertEqual(first.visibleWidgets, [.legacy("calendar"), Self.package])
            XCTAssertEqual(first.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 2))
            XCTAssertFalse(first.visibleWidgets.contains(Self.builtIn))
            let second = try XCTUnwrap(loaded.dashboardPages.first { $0.id == Self.secondPageID })
            XCTAssertFalse(second.visibleWidgets.contains(Self.package), "a removal made by the older app sticks")
            XCTAssertEqual(loaded.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 2))
        }
    }

    func testFirstLaunchProfilePlacesThePackage() async {
        await MainActor.run {
            let domain = "SystemHealthPackageTests.\(UUID().uuidString)"
            let defaults = InMemoryTestDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            FirstLaunchPreferences.applyIfNeeded(to: defaults, domain: domain)
            let store = SettingsStore(defaults: defaults)
            let settings = store.load()
            let everyWidget = settings.dashboardPages.flatMap(\.visibleWidgets)
            XCTAssertTrue(everyWidget.contains(Self.package))
            XCTAssertFalse(everyWidget.contains(Self.builtIn))
            XCTAssertFalse(
                PackageMigrationRunner.pendingLegacyRawValues(in: settings, migrated: store.migratedLegacyWidgets).contains("systemHealth"),
                "a fresh install never runs the migration"
            )
        }
    }

    func testSystemHealthStillLoadsAsLegacyUntilItsPackageReplacesIt() {
        XCTAssertEqual(PackageMigrationTable.entry(forLegacy: "systemHealth")?.packageID, LegacyPackageMapping.systemHealthPackageID)
        // A layout that has not been migrated yet keeps its built-in until the package replaces it.
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [Self.builtIn],
            widgetSizes: [Self.builtIn: .fourByTwo],
            widgetPlacements: [Self.builtIn: AppWidgetPlacement(column: 0, row: 0)]
        )
        XCTAssertTrue(settings.visibleWidgets.contains(Self.builtIn))
    }

    // MARK: Capability

    func testRemovingPilotStopsSystemHealthSampling() async throws {
        let registry = WidgetCapabilityRegistry()
        let capability = SystemHealthCapability(interval: .milliseconds(50), read: { Self.snapshot(cpu: 38, memory: 67) }, alerts: { _, _ in })
        await registry.register(capability)
        let host = makeHost(registry: registry)
        let record = InstalledPackageRecord(envelope: try Self.pilotEnvelope(), origin: .bundled, installedAt: Date(), previousVersion: nil)
        let page = PackageWidgetTestFixture.page(id: Self.firstPageID, widgets: [Self.package])
        let instance = WidgetInstanceID(pageID: Self.firstPageID, widget: Self.package)

        host.sync(pages: [page], records: [record], settings: [:])
        await waitUntil("pilot state") { host.tiles[instance]?.state["summary"] == .string("CPU %38") }
        let sampling = await capability.isSampling
        XCTAssertTrue(sampling)

        host.sync(pages: [PackageWidgetTestFixture.page(id: Self.firstPageID, widgets: [])], records: [record], settings: [:])
        await host.waitForLifecycle()
        let stillSampling = await capability.isSampling
        XCTAssertFalse(stillSampling, "the last instance left, so sampling stops")
    }

    func testPilotScriptBuildsViewStateFromTheCapability() async throws {
        let registry = WidgetCapabilityRegistry()
        let alerts = Recorder<Bool>()
        let capability = SystemHealthCapability(
            interval: .milliseconds(50),
            read: { Self.snapshot(cpu: 92, memory: 67) },
            alerts: { _, enabled in alerts.append(enabled) }
        )
        await registry.register(capability)
        let host = makeHost(registry: registry)
        let record = InstalledPackageRecord(envelope: try Self.pilotEnvelope(), origin: .bundled, installedAt: Date(), previousVersion: nil)
        let instance = WidgetInstanceID(pageID: Self.firstPageID, widget: Self.package)
        let settings = [instance.storageKey: ["alerts": JSONValue.bool(true), "showGPU": .bool(false)]]

        host.sync(pages: [PackageWidgetTestFixture.page(id: Self.firstPageID, widgets: [Self.package])], records: [record], settings: settings)
        await waitUntil("pilot state") { host.tiles[instance]?.state["isCritical"] == .bool(true) }

        let state = try XCTUnwrap(host.tiles[instance]?.state)
        XCTAssertEqual(state["isOk"], .bool(false))
        XCTAssertEqual(state["peak"]?["label"], .string("CPU"))
        XCTAssertEqual(state["pressure"]?["label"], .string("CPU"))
        let rowIDs = (state["rows"].flatMap { value -> [JSONValue]? in
            if case .array(let rows) = value { return rows }
            return nil
        } ?? []).compactMap { $0["id"]?.stringValue }
        XCTAssertEqual(rowIDs, ["cpu", "memory", "disk", "network", "thermal", "uptime"], "showGPU off hides the GPU row")
        XCTAssertEqual(host.tiles[instance]?.title, "Sistem Sağlığı")
        await waitUntil("alerts follow the setting") { alerts.all.contains(true) }
        host.stopAll()
        await host.waitForLifecycle()
    }

    func testSnapshotHistoryContainsOnlyMeasuredSamples() async throws {
        let capability = SystemHealthCapability(interval: .seconds(60), read: { Self.snapshot(cpu: 38, memory: 67) }, alerts: { _, _ in })
        await capability.start()
        let first = try await capability.invoke(method: "snapshot", arguments: .null)
        let history = try XCTUnwrap(Self.array(first["history"]))
        XCTAssertLessThanOrEqual(history.count, 1, "right after start there is at most the one real sample")
        for point in history {
            XCTAssertEqual(point["cpu"], .number(38))
            XCTAssertEqual(point["memory"], .number(67))
        }
        await capability.stop()

        let unmeasured = SystemHealthCapability(interval: .seconds(60), read: { Self.snapshot(cpu: nil, memory: nil) }, alerts: { _, _ in })
        await unmeasured.start()
        let value = try await unmeasured.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(Self.array(value["history"])?.count, 0, "no reading → no fabricated series")
        XCTAssertNil(value["cpu"]?["value"])
        XCTAssertEqual(value["cpu"]?["text"], .string("--"))
        await unmeasured.stop()
    }

    func testSnapshotEncodesMeasurementsAndStatus() {
        let value = SystemHealthCapability.value(for: Self.snapshot(cpu: 38, memory: 67), history: [
            SystemHealthCapability.Sample(time: 10, cpu: 38, memory: 67)
        ])
        XCTAssertEqual(value["cpu"]?["value"], .number(38))
        XCTAssertEqual(value["cpu"]?["label"], .string("CPU"))
        XCTAssertEqual(value["cpu"]?["text"], .string("%38"))
        XCTAssertEqual(value["cpu"]?["detail"], .string("Yük ortalaması 1.84, 2.01, 1.92"))
        XCTAssertEqual(value["network"]?["down"], .string("8,4 MB/sn"))
        XCTAssertEqual(value["network"]?["up"], .string("1,2 MB/sn"))
        XCTAssertEqual(value["thermal"]?["label"], .string("Normal"))
        XCTAssertEqual(value["summary"], .string("CPU %38"))
        XCTAssertEqual(value["status"], .string("ok"))
        XCTAssertEqual(Self.array(value["history"]), [.object(["t": .number(10), "cpu": .number(38), "memory": .number(67)])])
        XCTAssertEqual(Self.array(value["rows"])?.count, 7)

        XCTAssertEqual(SystemHealthCapability.value(for: Self.snapshot(cpu: 20, memory: 80), history: [])["status"], .string("warning"))
        XCTAssertEqual(SystemHealthCapability.value(for: Self.snapshot(cpu: 95, memory: 20), history: [])["status"], .string("critical"))
        XCTAssertEqual(
            SystemHealthCapability.value(for: Self.snapshot(cpu: 10, memory: 20, thermal: "Kritik"), history: [])["status"],
            .string("critical")
        )
        XCTAssertEqual(SystemHealthCapability.value(for: Self.snapshot(cpu: 10, memory: 20, disk: 91), history: [])["status"], .string("warning"))
    }

    func testSetAlertsDrivesTheAlertMonitorAndRejectsBadArguments() async throws {
        let alerts = Recorder<Bool>()
        let capability = SystemHealthCapability(interval: .seconds(60), read: { Self.snapshot(cpu: 38, memory: 67) }, alerts: { _, enabled in
            alerts.append(enabled)
        })
        _ = try await capability.invoke(method: "setAlerts", arguments: .object(["enabled": .bool(true)]))
        await capability.start()
        _ = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(alerts.all.first, true)
        await capability.stop()

        do {
            _ = try await capability.invoke(method: "setAlerts", arguments: .object(["enabled": .string("yes")]))
            XCTFail("expected invalid arguments")
        } catch let error as SystemHealthCapabilityError {
            XCTAssertEqual(error, .invalidArguments)
        }
        do {
            _ = try await capability.invoke(method: "reboot", arguments: .null)
            XCTFail("expected unknown method")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .unknownMethod("reboot"))
        }
    }

    // MARK: Bundled package

    func testPilotPackageValidates() throws {
        let url = Self.repositoryRoot.appendingPathComponent("Resources/BundledWidgets/app.macmaxxing.system-health.mxwidget")
        let data = try Data(contentsOf: url)
        guard case .v2(let envelope) = try WidgetPackageDocument.decode(data) else { return XCTFail("not a v2 package") }
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(envelope, byteCount: data.count))

        let manifest = envelope.manifest
        XCTAssertEqual(manifest.id, LegacyPackageMapping.systemHealthPackageID)
        XCTAssertEqual(manifest.version, "2.5.0")
        // Ruling 25: every size the built-in allowed, so no user's size changes on migration.
        XCTAssertEqual(Set(manifest.presentation.allowedSizes), Set(WidgetCatalog.allWidgetSizes))
        XCTAssertEqual(manifest.presentation.defaultSize, .fourByTwo)
        XCTAssertEqual(manifest.capabilities, [WidgetCapabilityRequirement(name: SystemHealthCapability.name, version: SystemHealthCapability.version)])
        XCTAssertNil(SystemHealthCapability.permission, "no consent needed")
        XCTAssertTrue(manifest.allowedNetworkHosts.isEmpty)
        // Ruling 25: every language the app ships.
        // Bundle localization names are lowercased by some toolchains (pt-br); the app matches them case-insensitively.
        XCTAssertEqual(Set(manifest.languages.map { $0.lowercased() }),
                       Set(L10n.availableLanguages.filter { $0 != "Base" }.map { $0.lowercased() }))
        for key in try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "systemHealth")).settings.map(\.setting) {
            XCTAssertNotNil(manifest.defaultSettings[key], "migrated setting \(key) must be declared")
        }

        // Every language translates every key.
        let keys = Set(try XCTUnwrap(envelope.locales["tr"]).keys)
        for language in manifest.languages {
            let locale = try XCTUnwrap(envelope.locales[language], language)
            XCTAssertEqual(Set(locale.keys), keys, language)
            XCTAssertFalse(locale.values.contains { $0.trimmingCharacters(in: .whitespaces).isEmpty }, language)
        }
        XCTAssertEqual(envelope.locales["en"]?["widget.title"], "System Health")

        // The bundled views are the recipe fixture the component kit renders in its tests.
        let fixtureURL = Self.repositoryRoot.appendingPathComponent("Tests/MacMaxxingWidgetsTests/Fixtures/system-health-recipes.json")
        let fixture = try JSONDecoder().decode(RecipeFixture.self, from: Data(contentsOf: fixtureURL))
        XCTAssertEqual(fixture.views, envelope.views)
        XCTAssertEqual(fixture.locale, envelope.locales["tr"])
    }

    // MARK: Helpers

    private struct RecipeFixture: Decodable {
        let views: [String: WidgetViewNode]
        let locale: [String: String]
    }

    static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func pilotEnvelope() throws -> WidgetPackageEnvelope {
        let url = repositoryRoot.appendingPathComponent("Resources/BundledWidgets/app.macmaxxing.system-health.mxwidget")
        return try WidgetPackageDocument.decode(Data(contentsOf: url)).upgradedEnvelope()
    }

    nonisolated static func snapshot(cpu: Int?, memory: Int?, disk: Int = 72, thermal: String = "Normal") -> OfficialWidgetSnapshot {
        OfficialWidgetSnapshot(
            primaryText: "CPU \(cpu.map { "%\($0)" } ?? "--")",
            secondaryText: "RAM \(memory.map { "%\($0)" } ?? "--") · \(thermal)",
            rows: [
                OfficialWidgetRow(id: "cpu", title: "CPU", value: cpu.map { "%\($0)" } ?? "--", detail: "Load Avg: 1.84, 2.01, 1.92", utilizationPercent: cpu),
                OfficialWidgetRow(id: "memory", title: "Bellek", value: memory.map { "%\($0)" } ?? "--", detail: "17G used (2G wired), 7G unused.", utilizationPercent: memory),
                OfficialWidgetRow(id: "gpu", title: "GPU", value: "%18", detail: "Apple grafik birimi", utilizationPercent: 18),
                OfficialWidgetRow(id: "disk", title: "Disk", value: "%\(disk)", detail: "142 GB boş", utilizationPercent: disk),
                OfficialWidgetRow(id: "network", title: "Ağ", value: "↓ 8,4 MB/sn", detail: "↑ 1,2 MB/sn"),
                OfficialWidgetRow(id: "thermal", title: "Termal durum", value: thermal, detail: "Sistem rahat çalışıyor"),
                OfficialWidgetRow(id: "uptime", title: "Çalışma süresi", value: "3 gün 7 sa", detail: "Son yeniden başlatmadan beri")
            ]
        )
    }

    static func array(_ value: JSONValue?) -> [JSONValue]? {
        guard case .array(let items)? = value else { return nil }
        return items
    }

    private func makeHost(registry: WidgetCapabilityRegistry) -> PackageWidgetHost {
        PackageWidgetHost(
            registry: registry,
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: PackageWidgetStorage(directory: storageDirectory),
            languages: { ["tr"] }
        )
    }

    private func waitUntil(timeout: TimeInterval = 5, _ message: String, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("Timed out: \(message)") }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private static func twoPageSettings(preferences: [DashboardWidgetID: WidgetPreferences]) -> AppSettings {
        let firstVisible: [DashboardWidgetID] = [.legacy("calendar"), builtIn]
        let firstSizes: [DashboardWidgetID: AppWidgetSize] = [.legacy("calendar"): .threeByTwo, builtIn: .fourByTwo]
        let firstPlacements: [DashboardWidgetID: AppWidgetPlacement] = [
            .legacy("calendar"): AppWidgetPlacement(column: 0, row: 0),
            builtIn: AppWidgetPlacement(column: 3, row: 0)
        ]
        let canvas = WidgetCanvasSize(columns: 8, rows: 4)
        return AppSettings(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: firstVisible,
            widgetSizes: firstSizes,
            widgetPlacements: firstPlacements,
            widgetPreferences: preferences,
            canvasSize: canvas,
            dashboardPages: [
                DashboardPage(
                    id: firstPageID, name: "Ana Sayfa", nameKind: .home,
                    visibleWidgets: firstVisible, widgetSizes: firstSizes, widgetPlacements: firstPlacements,
                    canvasSize: canvas
                ),
                DashboardPage(
                    id: secondPageID, name: "Sayfa 2", nameKind: .numbered(2),
                    visibleWidgets: [builtIn],
                    widgetSizes: [builtIn: .twoByThree],
                    widgetPlacements: [builtIn: AppWidgetPlacement(column: 0, row: 0)],
                    canvasSize: canvas
                )
            ],
            activeDashboardPageID: firstPageID
        )
    }

    /// Writes the layout keys the way the shipped 1.1.x app saves them.
    private static func writeLegacyLayoutAsShippedApp(
        _ defaults: UserDefaults,
        pages: String,
        visible: [String],
        sizes: [String: String],
        placements: [String: String]
    ) {
        defaults.set(Data(pages.utf8), forKey: "dashboardPages")
        defaults.set(visible, forKey: "visibleWidgets")
        defaults.set(sizes, forKey: "widgetSizes")
        defaults.set(placements, forKey: "widgetPlacements")
        for widget in LegacyWidgetRawValue.all {
            let prefix = "widget.preference.\(widget)"
            if let size = sizes[widget] {
                defaults.set(size, forKey: "\(prefix).size")
            } else {
                defaults.removeObject(forKey: "\(prefix).size")
            }
            if let placement = placements[widget] {
                defaults.set(placement, forKey: "\(prefix).placement")
            } else {
                defaults.removeObject(forKey: "\(prefix).placement")
            }
        }
    }

    private static func withIsolatedDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suiteName = "MacMaxxingAppTests.SystemHealthPackage.\(UUID().uuidString)"
        guard let defaults = InMemoryTestDefaults(suiteName: suiteName) else {
            XCTFail("İzole UserDefaults oluşturulamadı")
            return
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        try body(defaults)
    }
}

private extension AppSettings {
    /// Phase 1's System Health migration is the table's first row.
    func migratingSystemHealthToPackage() -> AppSettings {
        migratingBuiltIns(PackageMigrationTable.entries.filter { $0.legacyRawValue == "systemHealth" }) { _ in }
    }
}
