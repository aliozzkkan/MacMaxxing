import Foundation
import MacMaxxingCore
import XCTest

/// The table-driven built-in → package migration (`PackageMigrationTable`, `migratingBuiltIns`).
final class PackageMigrationTableTests: XCTestCase {
    private static let pageIDs = [
        UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!,
        UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!,
        UUID(uuidString: "00000000-0000-0000-0000-0000000000B3")!
    ]
    private static let alphaPackage = WidgetPackageID(rawValue: "app.macmaxxing.alpha")
    private static let betaPackage = WidgetPackageID(rawValue: "app.macmaxxing.beta")
    /// A synthetic two-row table: calendar → alpha (bundled), reminders → beta (migration set).
    private static let syntheticTable = [
        PackageMigrationEntry(
            legacyRawValue: "calendar",
            target: .package(alphaPackage, bundled: true),
            settings: [.maximumRows(setting: "rows")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "reminders",
            target: .package(betaPackage, bundled: false),
            settings: [.bool(preference: "showCompleted", setting: "showCompleted")]
        )
    ]

    func testEveryEntryHasUniqueLegacyRawValueAndPackageID() {
        let rawValues = PackageMigrationTable.entries.map(\.legacyRawValue)
        XCTAssertEqual(Set(rawValues).count, rawValues.count, "duplicate legacy raw value")
        let packageIDs = PackageMigrationTable.entries.compactMap(\.packageID)
        XCTAssertEqual(Set(packageIDs).count, packageIDs.count, "duplicate package id")
        for entry in PackageMigrationTable.entries {
            XCTAssertTrue(LegacyWidgetRawValue.all.contains(entry.legacyRawValue), "\(entry.legacyRawValue) is not a legacy widget")
            XCTAssertEqual(PackageMigrationTable.entry(forLegacy: entry.legacyRawValue)?.target, entry.target)
            if let id = entry.packageID {
                XCTAssertTrue(id.isOfficial, "\(id.rawValue) is not official")
                let settingKeys = entry.settings.map(\.setting)
                XCTAssertEqual(Set(settingKeys).count, settingKeys.count, "\(id.rawValue) maps a setting twice")
            } else {
                XCTAssertTrue(entry.settings.isEmpty, "a dropped widget has no package settings")
            }
        }
        XCTAssertEqual(
            Set(PackageMigrationTable.entries.filter(\.isDropped).map(\.legacyRawValue)),
            ["notchHider", "googleHealth", "quickTranslate"]
        )
        XCTAssertEqual(LegacyPackageMapping.packageID(replacing: "systemHealth"), LegacyPackageMapping.systemHealthPackageID)
        XCTAssertNil(LegacyPackageMapping.packageID(replacing: "notchHider"), "a dropped widget has no package pair")
    }

    func testSystemHealthEntryReproducesPhaseOneSettings() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "systemHealth"))
        XCTAssertEqual(entry.target, .package(LegacyPackageMapping.systemHealthPackageID, bundled: true))
        let preference = WidgetPreferences(
            refreshIntervalSeconds: 30,
            maximumRows: 8,
            density: .compact,
            booleanOptions: [
                ProductivityPreferences.systemHealthAlerts: true, "showCPU": false, "showMemory": true, "showGPU": false,
                "showDisk": true, "showNetwork": false, "showThermal": true, "showUptime": false, "unrelated": true
            ],
            integerOptions: [WidgetTextSizing.optionKey: 120],
            textOptions: ["note": "x"]
        )
        // Exactly what phase 1's `packageSettings(from:)` produced: the refresh interval plus the
        // eight mapped booleans the user set; nothing else.
        XCTAssertEqual(entry.packageSettings(from: preference), [
            "refreshIntervalSeconds": .number(30),
            "alerts": .bool(true), "showCPU": .bool(false), "showMemory": .bool(true), "showGPU": .bool(false),
            "showDisk": .bool(true), "showNetwork": .bool(false), "showThermal": .bool(true), "showUptime": .bool(false)
        ])
        XCTAssertEqual(entry.packageSettings(from: WidgetPreferences(refreshIntervalSeconds: 5)), ["refreshIntervalSeconds": .number(5)])
    }

    func testIntegerTextAppListMaximumRowsAndDensityMappingsCopyUserValues() {
        let entry = PackageMigrationEntry(
            legacyRawValue: "calendar",
            target: .package(Self.alphaPackage, bundled: false),
            settings: [
                .integer(preference: "limit", setting: "limit"),
                .text(preference: "format", setting: "format"),
                .appList(preference: ProductivityPreferences.awakeApps, setting: "apps"),
                .maximumRows(setting: "rows"),
                .density(setting: "density")
            ],
            capabilityConfig: (capability: "demo.service", settings: [.appList(preference: ProductivityPreferences.awakeApps, setting: "apps")])
        )
        let defaults = legacyDefaults("calendar")
        let changedDensity: WidgetDisplayDensity = defaults.density == .compact ? .detailed : .compact
        let preference = WidgetPreferences(
            maximumRows: defaults.maximumRows == 9 ? 8 : 9,
            density: changedDensity,
            integerOptions: ["limit": 42],
            textOptions: ["format": "mp4", ProductivityPreferences.awakeApps: "com.b.app, com.a.app;com.b.app"]
        )

        XCTAssertEqual(entry.packageSettings(from: preference), [
            "limit": .number(42),
            "format": .string("mp4"),
            "apps": .array([.string("com.a.app"), .string("com.b.app")]),
            "rows": .number(Double(preference.maximumRows)),
            "density": .string(changedDensity.rawValue)
        ])
        XCTAssertEqual(entry.capabilityConfigValue(from: preference), .object(["apps": .array([.string("com.a.app"), .string("com.b.app")])]))
    }

    func testUnsetPreferencesStayOutSoPackageDefaultsApply() {
        let entry = PackageMigrationEntry(
            legacyRawValue: "calendar",
            target: .package(Self.alphaPackage, bundled: false),
            settings: [
                .bool(preference: "flag", setting: "flag"),
                .integer(preference: "limit", setting: "limit"),
                .text(preference: "format", setting: "format"),
                .appList(preference: "apps", setting: "apps"),
                .maximumRows(setting: "rows"),
                .density(setting: "density")
            ]
        )
        XCTAssertEqual(entry.packageSettings(from: legacyDefaults("calendar")), [:])
        XCTAssertNil(PackageMigrationEntry(legacyRawValue: "calendar", target: .dropped).capabilityConfigValue(from: WidgetPreferences()))
    }

    func testDroppedEntriesRemoveTileSizePlacementAndPreferences() throws {
        let notchHider = DashboardWidgetID.legacy("notchHider")
        let settings = Self.threePageSettings(
            pageWidgets: [[.legacy("mirror")], [.legacy("mirror"), notchHider], []],
            preferences: [notchHider: WidgetPreferences(booleanOptions: ["x": true]), .legacy("googleHealth"): WidgetPreferences()]
        )
        var lines: [String] = []

        let migrated = settings.migratingBuiltIns(PackageMigrationTable.entries.filter(\.isDropped)) { lines.append($0) }

        for page in migrated.dashboardPages {
            XCTAssertFalse(page.visibleWidgets.contains(notchHider))
            XCTAssertNil(page.widgetSizes[notchHider])
            XCTAssertNil(page.widgetPlacements[notchHider])
        }
        XCTAssertEqual(try XCTUnwrap(migrated.dashboardPages.first { $0.id == Self.pageIDs[1] }).visibleWidgets, [.legacy("mirror")])
        XCTAssertNil(migrated.widgetPreferences[notchHider])
        XCTAssertNil(migrated.widgetPreferences[.legacy("googleHealth")], "preferences of an unplaced retired widget go too")
        XCTAssertEqual(lines, ["MacMaxxing: dropped retired widget notchHider from page \(Self.pageIDs[1].uuidString)"])
    }

    func testMigrationKeepsPlacementAndSizeOnEveryPage() throws {
        let calendar = DashboardWidgetID.legacy("calendar")
        let reminders = DashboardWidgetID.legacy("reminders")
        let settings = Self.threePageSettings(
            pageWidgets: [[calendar, .legacy("mirror")], [reminders], [calendar, reminders]],
            preferences: [calendar: WidgetPreferences(maximumRows: 3), reminders: WidgetPreferences(booleanOptions: ["showCompleted": true])]
        )

        let migrated = settings.migratingBuiltIns(Self.syntheticTable) { XCTFail("unexpected log \($0)") }

        for (index, page) in settings.dashboardPages.enumerated() {
            let after = try XCTUnwrap(migrated.dashboardPages.first { $0.id == page.id })
            XCTAssertEqual(after.visibleWidgets.count, page.visibleWidgets.count, "page \(index)")
            for (old, new) in [(calendar, DashboardWidgetID.package(Self.alphaPackage)), (reminders, .package(Self.betaPackage))]
            where page.visibleWidgets.contains(old) {
                XCTAssertEqual(after.visibleWidgets.firstIndex(of: new), page.visibleWidgets.firstIndex(of: old), "order on page \(index)")
                XCTAssertEqual(after.widgetSizes[new], page.widgetSizes[old], "size on page \(index)")
                XCTAssertEqual(after.widgetPlacements[new], page.widgetPlacements[old], "placement on page \(index)")
                XCTAssertNil(after.widgetSizes[old])
                XCTAssertFalse(after.visibleWidgets.contains(old))
            }
        }
        let alphaOnThird = WidgetInstanceID(pageID: Self.pageIDs[2], widget: .package(Self.alphaPackage)).storageKey
        XCTAssertEqual(migrated.packageWidgetSettings[alphaOnThird], ["rows": .number(3)])
        let betaOnSecond = WidgetInstanceID(pageID: Self.pageIDs[1], widget: .package(Self.betaPackage)).storageKey
        XCTAssertEqual(migrated.packageWidgetSettings[betaOnSecond], ["showCompleted": .bool(true)])
        XCTAssertEqual(migrated.widgetPreferences[.package(Self.alphaPackage)], WidgetPreferences(maximumRows: 3))
        XCTAssertNil(migrated.widgetPreferences[calendar])
        // The active-page mirror follows the first page.
        XCTAssertEqual(migrated.visibleWidgets, [.package(Self.alphaPackage), .legacy("mirror")])
        XCTAssertEqual(migrated.widgetPlacements[.package(Self.alphaPackage)], settings.widgetPlacements[calendar])
    }

    func testMigrationIsIdempotent() {
        let settings = Self.threePageSettings(
            pageWidgets: [[.legacy("calendar"), .legacy("notchHider")], [.legacy("reminders")], []],
            preferences: [.legacy("calendar"): WidgetPreferences(maximumRows: 3)]
        )
        let table = Self.syntheticTable + PackageMigrationTable.entries.filter(\.isDropped)
        let once = settings.migratingBuiltIns(table) { _ in }
        var lines: [String] = []
        XCTAssertEqual(once.migratingBuiltIns(table) { lines.append($0) }, once)
        XCTAssertEqual(lines, [], "nothing left to drop")
        XCTAssertNotEqual(once, settings)
    }

    func testOrphanSettingsOfDeletedPageAreDropped() {
        let package = DashboardWidgetID.package(Self.alphaPackage)
        let kept = WidgetInstanceID(pageID: Self.pageIDs[0], widget: package).storageKey
        let removedFromPage = WidgetInstanceID(pageID: Self.pageIDs[1], widget: package).storageKey
        let deletedPage = WidgetInstanceID(pageID: UUID(), widget: package).storageKey
        let settings = Self.threePageSettings(pageWidgets: [[package], [], []], preferences: [:])
            .replacingPackageState(packageWidgetSettings: [kept: ["a": .bool(true)], removedFromPage: ["b": .bool(true)], deletedPage: ["c": .bool(true)]])

        let cleaned = settings.droppingOrphanPackageSettings()

        XCTAssertEqual(Set(cleaned.packageWidgetSettings.keys), [kept, removedFromPage], "only the deleted page's entry goes")
        XCTAssertEqual(cleaned.droppingOrphanPackageSettings(), cleaned)
    }

    /// Ledger T10: seeding a re-added migrated package must not bring back a value the user
    /// changed in the package after the migration.
    func testSeedingUsesLastSavedPackageSettingsNotStalePreference() throws {
        let package = DashboardWidgetID.package(LegacyPackageMapping.systemHealthPackageID)
        let instance = WidgetInstanceID(pageID: Self.pageIDs[0], widget: package).storageKey
        let migratedPreference = WidgetPreferences(booleanOptions: [ProductivityPreferences.systemHealthAlerts: true])
        let placed = Self.threePageSettings(pageWidgets: [[package], [], []], preferences: [package: migratedPreference])
            .replacingPackageState(packageWidgetSettings: [instance: ["alerts": .bool(true), "refreshIntervalSeconds": .number(10)]])
        // The user turns alerts off in the package's own settings.
        let changed = placed.replacingPackageState(packageWidgetSettings: [instance: ["alerts": .bool(false), "refreshIntervalSeconds": .number(10)]])
            .seedingNewMigratedPackageInstances(previous: placed)
        XCTAssertEqual(changed.widgetPreferences[package]?.booleanOptions[ProductivityPreferences.systemHealthAlerts], false)

        // Removed, then re-added on another page: the last saved value comes back, not the stale opt-in.
        let removed = Self.threePageSettings(pageWidgets: [[], [], []], preferences: changed.widgetPreferences)
        let readded = Self.threePageSettings(pageWidgets: [[], [package], []], preferences: changed.widgetPreferences)
            .seedingNewMigratedPackageInstances(previous: removed)
        let newInstance = WidgetInstanceID(pageID: Self.pageIDs[1], widget: package).storageKey
        XCTAssertEqual(readded.packageWidgetSettings[newInstance]?["alerts"], .bool(false))

        // An older app editing the preference afterwards is newer again and is used.
        var edited = try XCTUnwrap(changed.widgetPreferences[package])
        edited.booleanOptions[ProductivityPreferences.systemHealthAlerts] = true
        let readdedAfterEdit = Self.threePageSettings(pageWidgets: [[], [package], []], preferences: [package: edited])
            .seedingNewMigratedPackageInstances(previous: removed)
        XCTAssertEqual(readdedAfterEdit.packageWidgetSettings[newInstance]?["alerts"], .bool(true))
    }

    // MARK: Helpers

    private static func threePageSettings(
        pageWidgets: [[DashboardWidgetID]],
        preferences: [DashboardWidgetID: WidgetPreferences]
    ) -> AppSettings {
        let canvas = WidgetCanvasSize(columns: 8, rows: 4)
        let pages = zip(pageIDs, pageWidgets).enumerated().map { index, pair in
            let (id, widgets) = pair
            var sizes: [DashboardWidgetID: AppWidgetSize] = [:]
            var placements: [DashboardWidgetID: AppWidgetPlacement] = [:]
            for (column, widget) in widgets.enumerated() {
                sizes[widget] = index == 1 ? .twoByThree : .twoByTwo
                placements[widget] = AppWidgetPlacement(column: column * 2, row: index == 2 ? 1 : 0)
            }
            return DashboardPage(
                id: id, name: "Sayfa \(index + 1)", nameKind: index == 0 ? .home : .numbered(index + 1),
                visibleWidgets: widgets, widgetSizes: sizes, widgetPlacements: placements, canvasSize: canvas
            )
        }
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
            activeDashboardPageID: pageIDs[0]
        )
    }

    /// Rule: a `.text`/`.appList` mapping either reads an exportable text preference or its
    /// package setting is reported as non-exportable (so backups drop it).
    func testEveryTextMappingIsExportableOrReportedNonExportable() {
        let privateKeys = PackageMigrationTable.nonExportableSettingKeys()
        for entry in PackageMigrationTable.entries {
            for mapping in entry.settings + (entry.capabilityConfig?.settings ?? []) {
                switch mapping {
                case .text(let preference, let setting), .appList(let preference, let setting):
                    XCTAssertTrue(
                        PackageMigrationTable.exportableTextPreferenceKeys.contains(preference) || privateKeys.contains(setting),
                        "\(entry.legacyRawValue).\(setting) copies free text into a backup"
                    )
                default: break
                }
            }
        }
        let synthetic = [PackageMigrationEntry(
            legacyRawValue: "x", target: .dropped,
            settings: [
                .text(preference: "script", setting: "script"),
                .appList(preference: ProductivityPreferences.awakeApps, setting: "apps"),
                .text(preference: WidgetAppearancePreferences.surfaceColorKey, setting: "surface")
            ]
        )]
        XCTAssertEqual(PackageMigrationTable.nonExportableSettingKeys(in: synthetic), ["script"])
    }
}
