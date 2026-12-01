import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Shared check for the command, power, Keep Awake and system-control rows of
/// `PackageMigrationTable`: a built-in tile becomes its package on the same page, in the same
/// cell and size, with its preferences re-keyed.
enum Family1MigrationSupport {
    struct Row {
        let legacy: String
        let package: String
        let bundled: Bool
        let size: AppWidgetSize
    }

    static let pageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000F1")!

    /// Migrates one page holding every row (placed on its own grid row) and asserts the result.
    static func assertMigratesInPlace(_ rows: [Row], file: StaticString = #filePath, line: UInt = #line) throws {
        let builtIns = rows.map { DashboardWidgetID.legacy($0.legacy) }
        var sizes: [DashboardWidgetID: AppWidgetSize] = [:]
        var placements: [DashboardWidgetID: AppWidgetPlacement] = [:]
        var preferences: [DashboardWidgetID: WidgetPreferences] = [:]
        for (index, row) in rows.enumerated() {
            let id = DashboardWidgetID.legacy(row.legacy)
            sizes[id] = row.size
            placements[id] = AppWidgetPlacement(column: (index % 4) * 2, row: (index / 4) * 4)
            preferences[id] = WidgetPreferences(integerOptions: [WidgetTextSizing.optionKey: 110])
        }
        let canvas = WidgetCanvasSize(columns: 8, rows: 16)
        let page = DashboardPage(
            id: pageID, name: "Ana Sayfa", nameKind: .home,
            visibleWidgets: builtIns, widgetSizes: sizes, widgetPlacements: placements, canvasSize: canvas
        )
        let settings = AppSettings(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: builtIns, widgetSizes: sizes, widgetPlacements: placements,
            widgetPreferences: preferences, canvasSize: canvas,
            dashboardPages: [page], activeDashboardPageID: pageID
        )

        let entries = PackageMigrationTable.entries
        let migrated = settings.migratingBuiltIns(entries) { _ in }
        let migratedPage = try XCTUnwrap(migrated.dashboardPages.first, file: file, line: line)

        for (index, row) in rows.enumerated() {
            let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: row.legacy), row.legacy, file: file, line: line)
            let packageID = WidgetPackageID(rawValue: row.package)
            XCTAssertEqual(entry.target, .package(packageID, bundled: row.bundled), row.legacy, file: file, line: line)
            let package = DashboardWidgetID.package(packageID)
            XCTAssertEqual(migratedPage.visibleWidgets[index], package, "same order: \(row.legacy)", file: file, line: line)
            XCTAssertEqual(migratedPage.widgetSizes[package], row.size, row.legacy, file: file, line: line)
            XCTAssertEqual(migratedPage.widgetPlacements[package], placements[builtIns[index]], row.legacy, file: file, line: line)
            XCTAssertNil(migratedPage.widgetSizes[builtIns[index]], row.legacy, file: file, line: line)
            XCTAssertEqual(migrated.widgetPreferences[package], preferences[builtIns[index]], "appearance moves with the tile: \(row.legacy)", file: file, line: line)
            XCTAssertNil(migrated.widgetPreferences[builtIns[index]], row.legacy, file: file, line: line)
            XCTAssertEqual(LegacyPackageMapping.packageID(replacing: row.legacy)?.rawValue, row.package, file: file, line: line)
        }
        // A second run changes nothing.
        XCTAssertEqual(migrated.migratingBuiltIns(entries) { _ in }, migrated, file: file, line: line)
    }
}
