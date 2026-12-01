import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// A real 1.1.8 defaults export (`Fixtures/Legacy118Defaults.plist`: all 30 widgets over 3 pages,
/// custom sizes, placements, preferences and appearance) goes through the settings store and the
/// migration table, and the result is still readable by the 1.1.x app.
@MainActor
final class EndToEndLegacyMigrationTests: XCTestCase {
    private static let dropped: Set<String> = ["notchHider", "googleHealth", "quickTranslate"]

    private static var fixtureURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Legacy118Defaults.plist")
    }

    private func loadedDefaults() throws -> InMemoryTestDefaults {
        let data = try Data(contentsOf: Self.fixtureURL)
        let values = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "MacMaxxing.e2e-legacy.\(UUID().uuidString)"))
        for (key, value) in values { defaults.set(value, forKey: key) }
        return defaults
    }

    private func legacyPages(_ defaults: UserDefaults) throws -> [ShippedDashboardPage] {
        try JSONDecoder().decode([ShippedDashboardPage].self, from: try XCTUnwrap(defaults.data(forKey: "dashboardPages")))
    }

    func testEveryLegacyRawValueHasATableEntry() {
        let tableValues = Set(PackageMigrationTable.entries.map(\.legacyRawValue))
        XCTAssertEqual(Set(LegacyWidgetRawValue.all), tableValues)
        XCTAssertEqual(LegacyWidgetRawValue.all.count, 30)
    }

    func testV118SettingsMigrateEveryWidgetEndToEnd() throws {
        let defaults = try loadedDefaults()
        let before = try legacyPages(defaults)
        XCTAssertEqual(before.count, 3)
        XCTAssertEqual(before.flatMap(\.visibleWidgets).count, 30)

        let store = SettingsStore(defaults: defaults)
        let loaded = store.load()
        XCTAssertEqual(loaded.dashboardPages.count, 3)
        XCTAssertEqual(loaded.dashboardPages.flatMap(\.visibleWidgets).count, 30, "all 30 are read as legacy ids first")

        var lines: [String] = []
        let migrated = loaded.migratingBuiltIns(PackageMigrationTable.entries) { lines.append($0) }

        XCTAssertEqual(migrated.dashboardPages.count, 3)
        for (index, page) in migrated.dashboardPages.enumerated() {
            let original = loaded.dashboardPages[index]
            XCTAssertEqual(page.id, original.id)
            XCTAssertEqual(page.canvasSize, original.canvasSize)
            for widget in original.visibleWidgets {
                let raw = try XCTUnwrap(widget.legacyRawValue)
                let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: raw))
                if Self.dropped.contains(raw) {
                    XCTAssertTrue(entry.isDropped, raw)
                    XCTAssertFalse(page.visibleWidgets.contains(widget), raw)
                    XCTAssertTrue(lines.contains { $0.contains("dropped retired widget \(raw) from page \(page.id.uuidString)") }, raw)
                    continue
                }
                let package = DashboardWidgetID.package(try XCTUnwrap(entry.packageID))
                XCTAssertTrue(page.visibleWidgets.contains(package), "\(raw) is its package")
                XCTAssertEqual(page.widgetSizes[package], original.widgetSizes[widget], "\(raw) keeps its size")
                XCTAssertEqual(page.widgetPlacements[package], original.widgetPlacements[widget], "\(raw) keeps its cell")
                XCTAssertFalse(page.visibleWidgets.contains(widget), raw)
            }
        }
        XCTAssertEqual(lines.filter { $0.hasPrefix("MacMaxxing: dropped retired widget") }.count, 3)

        // File Shelf tiles become Secure Shelf.
        let fileShelf = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "fileShelf")?.packageID)
        XCTAssertEqual(fileShelf.rawValue, "app.macmaxxing.secure-shelf")

        // Package settings equal the mapped preferences; appearance preferences move with the tile.
        for (index, page) in loaded.dashboardPages.enumerated() {
            for widget in page.visibleWidgets {
                let raw = try XCTUnwrap(widget.legacyRawValue)
                guard let entry = PackageMigrationTable.entry(forLegacy: raw), let id = entry.packageID else { continue }
                let package = DashboardWidgetID.package(id)
                let preference = try XCTUnwrap(loaded.widgetPreferences[widget], raw)
                let key = WidgetInstanceID(pageID: migrated.dashboardPages[index].id, widget: package).storageKey
                let expected = entry.packageSettings(from: preference)
                for (name, value) in expected {
                    XCTAssertEqual(migrated.packageWidgetSettings[key]?[name], value, "\(raw).\(name)")
                }
                XCTAssertEqual(migrated.widgetPreferences[package], preference, "\(raw) appearance preserved")
            }
        }
        XCTAssertEqual(migrated.dashboardAppearance, loaded.dashboardAppearance)
        XCTAssertEqual(migrated.dashboardAppearance.backgroundColor.rawValue, "101820")
        XCTAssertEqual(migrated.dashboardAppearance.buttonColor.rawValue, "45A0FF")

        // Running it again changes nothing.
        XCTAssertEqual(migrated.migratingBuiltIns(PackageMigrationTable.entries) { _ in }, migrated)
    }

    func testLegacyKeysStillRoundTripForOlderApp() throws {
        let defaults = try loadedDefaults()
        let before = try legacyPages(defaults)
        let store = SettingsStore(defaults: defaults)
        let migrated = store.load().migratingBuiltIns(PackageMigrationTable.entries) { _ in }
        store.save(migrated)

        let after = try legacyPages(defaults)
        XCTAssertEqual(after.map(\.id), before.map(\.id))
        for (old, new) in zip(before, after) {
            let expected = old.visibleWidgets.filter { !Self.dropped.contains($0.rawValue) }
            XCTAssertEqual(new.visibleWidgets, expected, "the 1.1.x layout, minus the dropped widgets")
            for widget in expected {
                XCTAssertEqual(new.widgetSizes[widget], old.widgetSizes[widget], widget.rawValue)
                XCTAssertEqual(new.widgetPlacements[widget], old.widgetPlacements[widget], widget.rawValue)
            }
        }
        let visible = try XCTUnwrap(defaults.stringArray(forKey: "visibleWidgets"))
        XCTAssertTrue(visible.allSatisfy { LegacyWidgetRawValue.all.contains($0) && !Self.dropped.contains($0) })
        XCTAssertNotNil(defaults.data(forKey: "dashboardPagesV2"))

        // Back in 1.2: the packages are where they were.
        let reloaded = store.load()
        XCTAssertEqual(reloaded.dashboardPages.flatMap(\.visibleWidgets).filter { $0.packageID != nil }.count, 27)
    }
}
