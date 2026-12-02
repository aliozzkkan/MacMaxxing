import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class SettingsSchemaMigrationTests: XCTestCase {
    private func makeDefaults() -> InMemoryTestDefaults {
        InMemoryTestDefaults(suiteName: "MacMaxxingSchema-\(UUID().uuidString)")!
    }

    func testFreshDefaultsRunStepsOnceAndStampLatestVersion() {
        let defaults = makeDefaults()
        defaults.set(0, forKey: "dashboardOffsetY")
        defaults.set(0.82, forKey: "detailPanelOpacity")
        defaults.set("1E2021", forKey: "dashboardWidgetColor")
        SettingsSchemaMigration.migrate(defaults)
        XCTAssertEqual(defaults.integer(forKey: "dashboardOffsetY"), AppSettings.defaultDashboardOffsetY)
        XCTAssertEqual(defaults.double(forKey: "detailPanelOpacity"), AppSettings.defaultDetailPanelOpacity)
        XCTAssertEqual(defaults.string(forKey: "dashboardWidgetColor"), DashboardAppearance.default.widgetColor.rawValue)
        XCTAssertEqual(SettingsSchemaMigration.storedVersion(in: defaults), SettingsSchemaMigration.latestVersion)
    }

    func testLegacyFlagsSkipTheirStepsAndAreNotRewritten() {
        let defaults = makeDefaults()
        defaults.set(0, forKey: "dashboardOffsetY")
        defaults.set(true, forKey: "hasMigratedDashboardOffsetYToTwo")
        defaults.set(0.82, forKey: "detailPanelOpacity")
        defaults.set(true, forKey: "hasMigratedDetailPanelOpacityToFull")
        defaults.set("1E2021", forKey: "dashboardWidgetColor")
        defaults.set(true, forKey: "hasMigratedUnifiedWidgetSurfaceColor")
        SettingsSchemaMigration.migrate(defaults)
        XCTAssertEqual(defaults.integer(forKey: "dashboardOffsetY"), 0)
        XCTAssertEqual(defaults.double(forKey: "detailPanelOpacity"), 0.82)
        XCTAssertEqual(defaults.string(forKey: "dashboardWidgetColor"), "1E2021")
        XCTAssertEqual(SettingsSchemaMigration.storedVersion(in: defaults), SettingsSchemaMigration.latestVersion)
    }

    func testMigrationRunsOnlyOnceAfterVersionIsStored() {
        let defaults = makeDefaults()
        SettingsSchemaMigration.migrate(defaults)
        defaults.set(0, forKey: "dashboardOffsetY")
        SettingsSchemaMigration.migrate(defaults)
        XCTAssertEqual(defaults.integer(forKey: "dashboardOffsetY"), 0, "Sürüm yazıldıktan sonra adım yeniden çalışmamalı")
    }

    func testPartialVersionRunsOnlyLaterSteps() {
        let defaults = makeDefaults()
        defaults.set(2, forKey: SettingsSchemaMigration.versionKey)
        defaults.set(0, forKey: "dashboardOffsetY")
        defaults.set("1E2021", forKey: "dashboardWidgetColor")
        SettingsSchemaMigration.migrate(defaults)
        XCTAssertEqual(defaults.integer(forKey: "dashboardOffsetY"), 0)
        XCTAssertEqual(defaults.string(forKey: "dashboardWidgetColor"), DashboardAppearance.default.widgetColor.rawValue)
    }

    func testHigherStoredVersionIsNeverLowered() {
        let defaults = makeDefaults()
        defaults.set(99, forKey: SettingsSchemaMigration.versionKey)
        SettingsSchemaMigration.migrate(defaults)
        XCTAssertEqual(SettingsSchemaMigration.storedVersion(in: defaults), 99)
    }

    func testUserChosenValuesSurviveMigration() {
        let defaults = makeDefaults()
        defaults.set(5, forKey: "dashboardOffsetY")
        defaults.set(0.5, forKey: "detailPanelOpacity")
        defaults.set("123456", forKey: "dashboardWidgetColor")
        SettingsSchemaMigration.migrate(defaults)
        XCTAssertEqual(defaults.integer(forKey: "dashboardOffsetY"), 5)
        XCTAssertEqual(defaults.double(forKey: "detailPanelOpacity"), 0.5)
        XCTAssertEqual(defaults.string(forKey: "dashboardWidgetColor"), "123456")
    }

    func testStoreLoadStampsSchemaVersion() {
        let defaults = makeDefaults()
        _ = SettingsStore(defaults: defaults).load()
        XCTAssertEqual(SettingsSchemaMigration.storedVersion(in: defaults), SettingsSchemaMigration.latestVersion)
    }
}
