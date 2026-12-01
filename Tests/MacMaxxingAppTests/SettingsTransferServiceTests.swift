import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class SettingsTransferServiceTests: XCTestCase {
    func testBackupKeepsLayoutButNeverExportsWidgetTokens() async throws {
        try await MainActor.run {
            let sourceID = "MacMaxxingTransferSource-\(UUID().uuidString)"
            let targetID = "MacMaxxingTransferTarget-\(UUID().uuidString)"
            let source = InMemoryTestDefaults(suiteName: sourceID)!
            let target = InMemoryTestDefaults(suiteName: targetID)!
            defer {
                source.removePersistentDomain(forName: sourceID)
                target.removePersistentDomain(forName: targetID)
            }
            source.set("112233", forKey: "dashboardBackgroundColor")
            source.set("secret-value", forKey: "accountToken")
            var preference = LegacyTestDefaults.clipboardHistory
            preference.textOptions["apiToken"] = "secret-value"
            preference.textOptions[WidgetAppearancePreferences.surfaceColorKey] = "334455"
            let contentKey = "widget.preference.clipboardHistory.content"
            source.set(try JSONEncoder().encode(preference), forKey: contentKey)

            let exported = SettingsTransferService.safeExportValues(from: source)
            XCTAssertEqual(exported["dashboardBackgroundColor"] as? String, "112233")
            XCTAssertNil(exported["accountToken"])
            let exportedContent = try XCTUnwrap(exported[contentKey] as? Data)
            let exportedPreference = try JSONDecoder().decode(WidgetPreferences.self, from: exportedContent)
            XCTAssertNil(exportedPreference.textOptions["apiToken"])
            XCTAssertEqual(exportedPreference.textOptions[WidgetAppearancePreferences.surfaceColorKey], "334455")

            SettingsTransferService.applyImportedValues(exported, to: target)
            XCTAssertEqual(target.string(forKey: "dashboardBackgroundColor"), "112233")
        }
    }

    @MainActor
    func testPackageSettingsExportDropsNonExportableTextValues() throws {
        let raw = try JSONEncoder().encode([
            "inst": ["script": JSONValue.string("secret text"), "rows": .number(3)]
        ])
        let scrubbed = try XCTUnwrap(SettingsTransferService.scrubPackageSettings(raw, privateKeys: ["script"]))
        let decoded = try JSONDecoder().decode([String: [String: JSONValue]].self, from: scrubbed)
        XCTAssertNil(decoded["inst"]?["script"])
        XCTAssertEqual(decoded["inst"]?["rows"], .number(3))
    }

    func testAppearanceKeysRoundTripAndMachineSpecificKeysStayOut() async {
        await MainActor.run {
            let sourceID = "MacMaxxingTransferAppearance-\(UUID().uuidString)"
            let source = InMemoryTestDefaults(suiteName: sourceID)!
            defer { source.removePersistentDomain(forName: sourceID) }
            source.set(true, forKey: "liquidGlassEnabled")
            source.set("clear", forKey: "liquidGlassMaterial")
            source.set(false, forKey: "systemHUDEnabled")
            source.set(["a", "b"], forKey: "disabledLiveActivities")
            source.set(Data([1, 2, 3]), forKey: "islandHomeLayout")
            source.set(true, forKey: "launchAtLogin")
            source.set(["app.example.widget"], forKey: "removedBundledPackages")
            let exported = SettingsTransferService.safeExportValues(from: source)
            XCTAssertNil(exported["launchAtLogin"])
            XCTAssertNil(exported["removedBundledPackages"])

            let targetID = "MacMaxxingTransferAppearanceTarget-\(UUID().uuidString)"
            let target = InMemoryTestDefaults(suiteName: targetID)!
            defer { target.removePersistentDomain(forName: targetID) }
            let result = SettingsTransferService.applyImportedValues(exported, to: target)
            XCTAssertEqual(result.skippedCount, 0)
            XCTAssertEqual(target.object(forKey: "liquidGlassEnabled") as? Bool, true)
            XCTAssertEqual(target.string(forKey: "liquidGlassMaterial"), "clear")
            XCTAssertEqual(target.object(forKey: "systemHUDEnabled") as? Bool, false)
            XCTAssertEqual(target.stringArray(forKey: "disabledLiveActivities"), ["a", "b"])
            XCTAssertEqual(target.data(forKey: "islandHomeLayout"), Data([1, 2, 3]))
            XCTAssertNil(target.object(forKey: "launchAtLogin"))

            // A file from the previous version has none of these keys and still imports.
            let old = SettingsTransferService.applyImportedValues(["showsTopBarHandle": true], to: target)
            XCTAssertEqual(old.skippedCount, 0)
            // Wrongly typed new keys are skipped.
            let bad = SettingsTransferService.applyImportedValues(["liquidGlassEnabled": "yes"], to: target)
            XCTAssertEqual(bad.skippedCount, 1)
        }
    }

    func testImportSkipsWronglyTypedAndOutOfRangeValues() async {
        await MainActor.run {
            let id = "MacMaxxingTransferInvalid-\(UUID().uuidString)"
            let target = InMemoryTestDefaults(suiteName: id)!
            defer { target.removePersistentDomain(forName: id) }
            let result = SettingsTransferService.applyImportedValues([
                "showsTopBarHandle": "yes",
                "refreshIntervalSeconds": 5,
                "hoverOpenDelayMilliseconds": -10,
                "mediaPlayerOpacity": Double.nan,
                "dashboardOpacity": 0.5,
                "visibleWidgets": [1, 2],
                "theme": 7,
                "notchHiderEnabled": true,
                "unknownKey": "ignored"
            ], to: target)
            XCTAssertEqual(result.skippedCount, 5)
            XCTAssertEqual(target.object(forKey: "refreshIntervalSeconds") as? Int, 5)
            XCTAssertEqual(target.object(forKey: "dashboardOpacity") as? Double, 0.5)
            XCTAssertEqual(target.object(forKey: "notchHiderEnabled") as? Bool, true)
            XCTAssertNil(target.object(forKey: "showsTopBarHandle"))
            XCTAssertNil(target.object(forKey: "theme"))
            XCTAssertNil(target.object(forKey: "unknownKey"))
        }
    }

    func testAppListChangesAreDetectedInImportedContent() async throws {
        try await MainActor.run {
            let id = "MacMaxxingTransferLists-\(UUID().uuidString)"
            let target = InMemoryTestDefaults(suiteName: id)!
            defer { target.removePersistentDomain(forName: id) }
            let key = "widget.preference.clipboardHistory.content"
            var preference = LegacyTestDefaults.clipboardHistory
            let incoming = try JSONEncoder().encode(preference)
            var result = SettingsTransferService.validatedImport([key: incoming], existing: target)
            XCTAssertFalse(SettingsTransferService.changesAppLists(result.accepted, in: target))
            preference.textOptions[ProductivityPreferences.ignoredClipboardApps] = "com.example.app"
            result = SettingsTransferService.validatedImport([key: try JSONEncoder().encode(preference)], existing: target)
            XCTAssertTrue(SettingsTransferService.changesAppLists(result.accepted, in: target))
        }
    }
}
