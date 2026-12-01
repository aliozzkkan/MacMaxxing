import MacMaxxingCore
import XCTest

/// Task 8: the Clipboard History and Screenshot Shelf rows of the migration table.
final class ClipboardScreenshotMigrationTests: XCTestCase {
    func testClipboardEntryMapsPreferencesToSettingsAndCapabilityConfig() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "clipboardHistory"))
        XCTAssertEqual(entry.target, .package(WidgetPackageID(rawValue: "app.macmaxxing.clipboard-history"), bundled: true))

        var preference = legacyDefaults("clipboardHistory")
        preference.refreshIntervalSeconds = 5
        preference.maximumRows = 40
        preference.booleanOptions["showSearch"] = false
        preference.booleanOptions["captureImages"] = false
        preference.integerOptions[ProductivityPreferences.clipboardRetention] = 24
        preference.integerOptions[ProductivityPreferences.clipboardAutoClearMinutes] = 5
        preference.textOptions[ProductivityPreferences.ignoredClipboardApps] = "com.b.vault,com.a.vault"

        let settings = entry.packageSettings(from: preference)
        XCTAssertEqual(settings["showSearch"], .bool(false))
        XCTAssertEqual(settings["maximumRows"], .number(40))
        XCTAssertEqual(settings["refreshIntervalSeconds"], .number(5))
        XCTAssertEqual(settings["captureImages"], .bool(false))
        XCTAssertEqual(settings["clipboardRetentionHours"], .number(24))
        XCTAssertEqual(settings["clipboardAutoClearMinutes"], .number(5))
        XCTAssertEqual(settings["ignoredClipboardApps"], .array([.string("com.a.vault"), .string("com.b.vault")]))
        XCTAssertNil(settings["captureText"], "unchanged values stay out so the package default applies")

        let config = try XCTUnwrap(entry.capabilityConfig)
        XCTAssertEqual(config.capability, "clipboard.history")
        let value = try XCTUnwrap(entry.capabilityConfigValue(from: preference))
        XCTAssertEqual(value["captureImages"], .bool(false))
        XCTAssertEqual(value["retentionHours"], .number(24))
        XCTAssertEqual(value["autoClearMinutes"], .number(5))
        XCTAssertEqual(value["ignoredApps"], .array([.string("com.a.vault"), .string("com.b.vault")]))
        XCTAssertEqual(value["capacity"], .number(40), "the history keeps as many entries as the old widget did")
    }

    func testScreenshotEntryCarriesMaximumRowsAndBothAreRetiredBuiltIns() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "screenshots"))
        XCTAssertEqual(entry.target, .package(WidgetPackageID(rawValue: "app.macmaxxing.screenshot-shelf"), bundled: true))
        var preference = legacyDefaults("screenshots")
        preference.maximumRows = 12
        XCTAssertEqual(entry.packageSettings(from: preference)["maximumRows"], .number(12))
        XCTAssertNil(entry.capabilityConfig)

        XCTAssertEqual(LegacyPackageMapping.packageID(replacing: "clipboardHistory")?.rawValue, "app.macmaxxing.clipboard-history")
        XCTAssertEqual(LegacyPackageMapping.packageID(replacing: "screenshots")?.rawValue, "app.macmaxxing.screenshot-shelf")
        XCTAssertTrue(LegacyWidgetRawValue.all.contains("clipboardHistory"))
        XCTAssertTrue(LegacyWidgetRawValue.all.contains("screenshots"))
    }
}
