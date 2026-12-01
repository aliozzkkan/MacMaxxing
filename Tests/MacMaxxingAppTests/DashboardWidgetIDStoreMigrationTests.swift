import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// The debug build shares the release app's defaults domain, so a layout saved
/// here must stay readable by the shipped 1.1.x app and vice versa.
final class DashboardWidgetIDStoreMigrationTests: XCTestCase {
    private static let pageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000BB")!
    private static let package = DashboardWidgetID.package(WidgetPackageID(rawValue: "community.x.y"))

    func testPreferencesMigrateFromLegacyAppWidgetKeys() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let preference = WidgetPreferences(refreshIntervalSeconds: 60, maximumRows: 4)
                defaults.set(try JSONEncoder().encode(preference), forKey: "widget.preference.calendar.content")

                let loaded = SettingsStore(defaults: defaults).load()

                XCTAssertEqual(loaded.widgetPreferences[.legacy("calendar")]?.refreshIntervalSeconds, 60)
                XCTAssertEqual(loaded.widgetPreferences[.legacy("calendar")]?.maximumRows, 4)
            }
        }
    }

    func testLegacyOnlyDefaultsLoadPagesAsBuiltInIDs() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let legacyPages = """
                [{
                  "id": "\(Self.pageID.uuidString)",
                  "name": "Ana Sayfa",
                  "nameKind": {"home": {}},
                  "visibleWidgets": ["calendar", "mirror"],
                  "widgetSizes": ["calendar", "3x2", "mirror", "2x2"],
                  "widgetPlacements": ["calendar", {"column": 0, "row": 0}, "mirror", {"column": 3, "row": 0}],
                  "canvasSize": "8x3"
                }]
                """
                Self.markLegacyMigrationsDone(defaults)
                defaults.set(Data(legacyPages.utf8), forKey: "dashboardPages")
                defaults.set(Self.pageID.uuidString, forKey: "activeDashboardPageID")
                defaults.set(["calendar", "mirror"], forKey: "visibleWidgets")
                defaults.set(["calendar": "3x2", "mirror": "2x2"], forKey: "widgetSizes")
                defaults.set(["calendar": "0,0", "mirror": "3,0"], forKey: "widgetPlacements")
                defaults.set("8x3", forKey: "canvasSize")

                let loaded = SettingsStore(defaults: defaults).load()

                XCTAssertEqual(loaded.dashboardPages.count, 1)
                let page = try XCTUnwrap(loaded.dashboardPages.first)
                XCTAssertEqual(page.id, Self.pageID)
                XCTAssertEqual(Set(page.visibleWidgets), [.legacy("calendar"), .legacy("mirror")])
                XCTAssertEqual(page.widgetSizes[.legacy("calendar")], .threeByTwo)
                XCTAssertEqual(page.widgetPlacements[.legacy("mirror")], AppWidgetPlacement(column: 3, row: 0))
                XCTAssertEqual(Set(loaded.visibleWidgets), [.legacy("calendar"), .legacy("mirror")])
            }
        }
    }

    func testSavedLegacyKeysStayReadableByShippedAppWithoutPackages() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                store.save(Self.settingsWithPackage())

                let pagesData = try XCTUnwrap(defaults.data(forKey: "dashboardPages"))
                let shippedPages = try JSONDecoder().decode([ShippedDashboardPage].self, from: pagesData)
                let page = try XCTUnwrap(shippedPages.first)
                XCTAssertEqual(page.id, Self.pageID)
                XCTAssertEqual(page.visibleWidgets, ["calendar"])
                XCTAssertEqual(page.widgetSizes, ["calendar": .threeByTwo])
                XCTAssertEqual(page.widgetPlacements, ["calendar": AppWidgetPlacement(column: 0, row: 0)])
                XCTAssertFalse(String(decoding: pagesData, as: UTF8.self).contains("community.x.y"))

                let visibleWidgets = try XCTUnwrap(defaults.stringArray(forKey: "visibleWidgets"))
                XCTAssertEqual(visibleWidgets, ["calendar"])
                XCTAssertTrue(visibleWidgets.allSatisfy { LegacyWidgetRawValue.all.contains($0) })
                XCTAssertEqual(defaults.dictionary(forKey: "widgetSizes") as? [String: String], ["calendar": "3x2"])
                XCTAssertEqual(defaults.dictionary(forKey: "widgetPlacements") as? [String: String], ["calendar": "0,0"])
                XCTAssertNil(defaults.dictionaryRepresentation().keys.first { $0.contains("community.x.y") && !Self.newKeys.contains($0) })
            }
        }
    }

    func testV2RoundTripsPackageEntryPreferencesAndSettings() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                let instanceKey = WidgetInstanceID(pageID: Self.pageID, widget: Self.package).storageKey
                store.save(Self.settingsWithPackage(instanceKey: instanceKey))

                XCTAssertNotNil(defaults.data(forKey: "dashboardPagesV2"))
                let loaded = store.load()

                let page = try XCTUnwrap(loaded.dashboardPages.first)
                XCTAssertEqual(page.visibleWidgets, [.legacy("calendar"), Self.package])
                XCTAssertEqual(page.widgetSizes[Self.package], .twoByThree)
                XCTAssertEqual(page.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 0))
                XCTAssertEqual(loaded.visibleWidgets, [.legacy("calendar"), Self.package])
                XCTAssertEqual(loaded.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 0))
                XCTAssertEqual(loaded.widgetPreferences[Self.package]?.refreshIntervalSeconds, 30)
                XCTAssertEqual(loaded.widgetPreferences[.legacy("calendar")]?.maximumRows, 3)
                XCTAssertEqual(loaded.packageWidgetSettings[instanceKey]?["city"], .string("İzmir"))
            }
        }
    }

    /// Ledger T6: an old backup's built-ins replace the saved ones, but the packages placed on a
    /// page the backup also has are kept (reconciliation, as after a 1.1.x edit).
    func testImportingLegacyBackupReplacesBuiltInsAndKeepsPackages() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                store.save(Self.settingsWithPackage())
                let legacyPages = """
                [{
                  "id": "\(Self.pageID.uuidString)",
                  "name": "Ana Sayfa",
                  "visibleWidgets": ["mirror"],
                  "widgetSizes": ["mirror", "2x2"],
                  "widgetPlacements": ["mirror", {"column": 0, "row": 0}],
                  "canvasSize": "8x3"
                }]
                """

                SettingsTransferService.applyImportedValues(
                    ["dashboardPages": Data(legacyPages.utf8), "visibleWidgets": ["mirror"]],
                    to: defaults
                )
                let loaded = store.load()

                XCTAssertEqual(loaded.dashboardPages.first?.visibleWidgets, [.legacy("mirror"), Self.package])
                XCTAssertEqual(loaded.dashboardPages.first?.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 0))
                XCTAssertEqual(loaded.visibleWidgets, [.legacy("mirror"), Self.package])
            }
        }
    }

    func testOlderAppLegacyEditsWinAndPackagesSurvive() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                store.save(Self.settingsWithPackage())
                let addedPageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000CC")!
                // 1.1.x moves calendar, adds mirror and adds a second page.
                Self.writeLegacyLayoutAsShippedApp(
                    defaults,
                    pages: """
                    [{
                      "id": "\(Self.pageID.uuidString)", "name": "Ana Sayfa", "nameKind": {"home": {}},
                      "visibleWidgets": ["calendar", "mirror"],
                      "widgetSizes": ["calendar", "3x2", "mirror", "2x2"],
                      "widgetPlacements": ["calendar", {"column": 0, "row": 1}, "mirror", {"column": 5, "row": 0}],
                      "canvasSize": "8x3"
                    }, {
                      "id": "\(addedPageID.uuidString)", "name": "Sayfa 2", "nameKind": {"numbered": {"_0": 2}},
                      "visibleWidgets": ["clipboardHistory"],
                      "widgetSizes": ["clipboardHistory", "2x2"],
                      "widgetPlacements": ["clipboardHistory", {"column": 0, "row": 0}],
                      "canvasSize": "8x3"
                    }]
                    """,
                    visible: ["calendar", "mirror"],
                    sizes: ["calendar": "3x2", "mirror": "2x2"],
                    placements: ["calendar": "0,1", "mirror": "5,0"]
                )

                let loaded = store.load()

                let page = try XCTUnwrap(loaded.dashboardPages.first { $0.id == Self.pageID })
                XCTAssertEqual(page.visibleWidgets, [.legacy("calendar"), .legacy("mirror"), Self.package])
                XCTAssertEqual(page.widgetPlacements[.legacy("calendar")], AppWidgetPlacement(column: 0, row: 1))
                XCTAssertEqual(page.widgetPlacements[.legacy("mirror")], AppWidgetPlacement(column: 5, row: 0))
                XCTAssertEqual(page.widgetPlacements[Self.package], AppWidgetPlacement(column: 3, row: 0))
                XCTAssertEqual(page.widgetSizes[Self.package], .twoByThree)
                XCTAssertEqual(loaded.visibleWidgets, page.visibleWidgets)
                let addedPage = try XCTUnwrap(loaded.dashboardPages.first { $0.id == addedPageID })
                XCTAssertEqual(addedPage.visibleWidgets, [.legacy("clipboardHistory")])

                store.save(loaded)
                let reloaded = store.load()
                XCTAssertEqual(reloaded.dashboardPages, loaded.dashboardPages)
                XCTAssertEqual(reloaded.visibleWidgets, loaded.visibleWidgets)
                XCTAssertEqual(reloaded.widgetPlacements, loaded.widgetPlacements)
                XCTAssertEqual(reloaded.widgetSizes, loaded.widgetSizes)
            }
        }
    }

    func testPackageIsRelocatedWhenOlderAppPlacesBuiltInOnItsCells() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                store.save(Self.settingsWithPackage())
                Self.writeLegacyLayoutAsShippedApp(
                    defaults,
                    pages: """
                    [{
                      "id": "\(Self.pageID.uuidString)", "name": "Ana Sayfa", "nameKind": {"home": {}},
                      "visibleWidgets": ["calendar", "mirror"],
                      "widgetSizes": ["calendar", "3x2", "mirror", "2x2"],
                      "widgetPlacements": ["calendar", {"column": 0, "row": 1}, "mirror", {"column": 3, "row": 0}],
                      "canvasSize": "8x3"
                    }]
                    """,
                    visible: ["calendar", "mirror"],
                    sizes: ["calendar": "3x2", "mirror": "2x2"],
                    placements: ["calendar": "0,1", "mirror": "3,0"]
                )

                let loaded = store.load()

                XCTAssertTrue(loaded.visibleWidgets.contains(Self.package))
                XCTAssertEqual(loaded.widgetPlacements[.legacy("mirror")], AppWidgetPlacement(column: 3, row: 0))
                let packagePlacement = try XCTUnwrap(loaded.widgetPlacements[Self.package])
                XCTAssertNotEqual(packagePlacement, AppWidgetPlacement(column: 3, row: 0))
                var occupied: Set<WidgetGridCell> = []
                for (widget, placement) in loaded.widgetPlacements {
                    let span = WidgetGridLayout.span(for: loaded.widgetSizes[widget] ?? .twoByTwo)
                    for cell in WidgetGridLayout.cells(placement: placement, span: span) {
                        XCTAssertTrue(occupied.insert(cell).inserted, "\(widget) overlaps at \(cell)")
                    }
                }
            }
        }
    }

    func testCorruptFullLayoutIsPreservedOnceAndLegacyIsUsed() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                store.save(Self.settingsWithPackage())
                defaults.set(Data("bozuk-1".utf8), forKey: "dashboardPagesV2")

                let loaded = store.load()

                XCTAssertEqual(loaded.dashboardPages.first?.visibleWidgets, [.legacy("calendar")])
                XCTAssertEqual(defaults.data(forKey: "dashboardPagesV2Corrupt"), Data("bozuk-1".utf8))
                XCTAssertNil(defaults.data(forKey: "dashboardPagesV2"), "kept once, so the next load does not log it again")
                XCTAssertEqual(store.load().dashboardPages.first?.visibleWidgets, [.legacy("calendar")])

                defaults.set(Data("bozuk-2".utf8), forKey: "dashboardPagesV2")
                _ = store.load()
                XCTAssertEqual(defaults.data(forKey: "dashboardPagesV2Corrupt"), Data("bozuk-1".utf8))
            }
        }
    }

    func testImportWithoutDerivableFullLayoutRemovesSavedFullLayout() async throws {
        try await MainActor.run {
            try Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                store.save(Self.settingsWithPackage())

                SettingsTransferService.applyImportedValues(["dashboardBackgroundColor": "112233"], to: defaults)
                XCTAssertNotNil(defaults.data(forKey: "dashboardPagesV2"), "Layout-free import keeps the full layout")

                SettingsTransferService.applyImportedValues(
                    ["dashboardPages": Data("okunamaz".utf8), "visibleWidgets": ["mirror"]],
                    to: defaults
                )
                XCTAssertNil(defaults.data(forKey: "dashboardPagesV2"))
                XCTAssertEqual(store.load().visibleWidgets, [.legacy("mirror")])
            }
        }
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

    private static let newKeys: Set<String> = ["dashboardPagesV2", "packageWidgetPreferences", "packageWidgetSettings"]

    private static func settingsWithPackage(instanceKey: String = "unused") -> AppSettings {
        let visible: [DashboardWidgetID] = [.legacy("calendar"), package]
        let sizes: [DashboardWidgetID: AppWidgetSize] = [.legacy("calendar"): .threeByTwo, package: .twoByThree]
        let placements: [DashboardWidgetID: AppWidgetPlacement] = [
            .legacy("calendar"): AppWidgetPlacement(column: 0, row: 0),
            package: AppWidgetPlacement(column: 3, row: 0)
        ]
        return AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: visible,
            widgetSizes: sizes,
            widgetPlacements: placements,
            widgetPreferences: [
                package: WidgetPreferences(refreshIntervalSeconds: 30),
                .legacy("calendar"): WidgetPreferences(maximumRows: 3)
            ],
            packageWidgetSettings: [instanceKey: ["city": .string("İzmir")]],
            canvasSize: .default,
            dashboardPages: [
                DashboardPage(
                    id: pageID,
                    name: "Ana Sayfa",
                    nameKind: .home,
                    visibleWidgets: visible,
                    widgetSizes: sizes,
                    widgetPlacements: placements,
                    canvasSize: .default
                )
            ],
            activeDashboardPageID: pageID
        )
    }

    private static func markLegacyMigrationsDone(_ defaults: UserDefaults) {
        for key in [
            "hasMigratedHistoryWidgets",
            "hasMigratedAwakeControlWidget",
            "hasMigratedTeleprompterWidget",
            "hasMigratedCompactDashboardLayout",
            "hasMigratedFittedWidgetCards"
        ] {
            defaults.set(true, forKey: key)
        }
    }

    @MainActor
    private static func withIsolatedDefaults(_ body: (UserDefaults) throws -> Void) throws {
        let suiteName = "MacMaxxingAppTests.DashboardWidgetIDStore.\(UUID().uuidString)"
        guard let defaults = InMemoryTestDefaults(suiteName: suiteName) else {
            XCTFail("İzole UserDefaults oluşturulamadı")
            return
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        try body(defaults)
    }
}
