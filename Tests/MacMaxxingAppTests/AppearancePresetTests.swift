import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class AppearancePresetTests: XCTestCase {
    private func makeDefaults() -> InMemoryTestDefaults {
        InMemoryTestDefaults(suiteName: "MacMaxxingPreset-\(UUID().uuidString)")!
    }

    func testBuiltInPresetsOnlyUseAllowedValidKeys() {
        let presets = BuiltInAppearancePresets.all()
        XCTAssertEqual(presets.count, 4)
        for preset in presets {
            XCTAssertTrue(Set(preset.values.keys).isSubset(of: AppearancePresetKeys.allowed))
            let outcome = AppearancePresetValidator.sanitize(preset.values.mapValues(\.anyValue))
            XCTAssertEqual(outcome.skippedCount, 0, preset.name)
            XCTAssertEqual(outcome.values, preset.values, preset.name)
        }
    }

    func testPresetKeysAreSubsetOfBackupAllowList() {
        for key in AppearancePresetKeys.ordered {
            XCTAssertNotNil(SettingsTransferService.validatedPresetValue(
                BuiltInAppearancePresets.factoryValues()[key]!.anyValue, forKey: key), key)
        }
    }

    func testSanitizeRejectsUnknownKeysWrongTypesAndBadEnums() {
        let outcome = AppearancePresetValidator.sanitize([
            "visibleWidgets": ["a"],          // izinli anahtar değil
            "accountToken": "x",              // bilinmeyen
            "liquidGlassEnabled": "yes",      // yanlış tür
            "liquidGlassMaterial": "banana",  // geçersiz seçenek
            "dashboardBackgroundColor": "zzz", // geçersiz renk
            "liquidGlassTint": "neutral"      // geçerli
        ])
        XCTAssertEqual(outcome.values, ["liquidGlassTint": .string("neutral")])
        XCTAssertEqual(outcome.skippedCount, 5)
    }

    func testSanitizeClampsRangesAndNormalizesColors() {
        let outcome = AppearancePresetValidator.sanitize([
            "dashboardOpacity": 7.5,
            "mediaPlayerOpacity": -3,
            "dashboardNotchConnectorWidth": 9_999,
            "dashboardBackgroundColor": "#ab12cd",
            "liquidGlassMinimalCards": 1 as Int  // Bool beklenir, sayı reddedilir
        ])
        XCTAssertEqual(outcome.values["dashboardOpacity"], .double(1))
        XCTAssertEqual(outcome.values["mediaPlayerOpacity"], .double(0))
        XCTAssertEqual(outcome.values["dashboardNotchConnectorWidth"], .int(200))
        XCTAssertEqual(outcome.values["dashboardBackgroundColor"], .string("AB12CD"))
        XCTAssertNil(outcome.values["liquidGlassMinimalCards"])
        XCTAssertEqual(outcome.skippedCount, 1)
    }

    func testNaNAndInfinityAreRejected() {
        let outcome = AppearancePresetValidator.sanitize(["dashboardOpacity": Double.nan, "detailPanelOpacity": Double.infinity])
        XCTAssertTrue(outcome.values.isEmpty)
    }

    func testNameSanitizing() {
        XCTAssertNil(AppearancePresetValidator.sanitizedName("  \n "))
        XCTAssertEqual(AppearancePresetValidator.sanitizedName("  Gece\u{0007} "), "Gece")
        XCTAssertEqual(AppearancePresetValidator.sanitizedName(String(repeating: "a", count: 100))?.count, 40)
    }

    func testFileRoundTripGetsFreshIDAndDropsUnknownKeys() throws {
        let preset = AppearancePreset(id: "keep-me", name: "Benim", isBuiltIn: true,
                                      values: ["liquidGlassTint": .string("accent"), "dashboardOpacity": .double(0.5)])
        let decoded = try AppearancePresetFile.decode(AppearancePresetFile.encode(preset))
        XCTAssertEqual(decoded.preset.name, "Benim")
        XCTAssertEqual(decoded.preset.values, preset.values)
        XCTAssertNotEqual(decoded.preset.id, "keep-me")
        XCTAssertFalse(decoded.preset.isBuiltIn)

        let hostile = Data(#"{"format":"MacMaxxingAppearancePreset","version":1,"name":"X","values":{"liquidGlassTint":"neutral","visibleWidgets":["x"],"dashboardOpacity":42}}"#.utf8)
        let result = try AppearancePresetFile.decode(hostile)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.preset.values["dashboardOpacity"], .double(1))
        XCTAssertNil(result.preset.values["visibleWidgets"])
    }

    func testFileRejectsWrongFormatEmptyAndOversized() {
        XCTAssertThrowsError(try AppearancePresetFile.decode(Data("not json".utf8)))
        XCTAssertThrowsError(try AppearancePresetFile.decode(Data(#"{"format":"Other","version":1,"name":"X","values":{}}"#.utf8)))
        XCTAssertThrowsError(try AppearancePresetFile.decode(Data(#"{"format":"MacMaxxingAppearancePreset","version":1,"name":"X","values":{"nope":1}}"#.utf8))) {
            XCTAssertEqual($0 as? AppearancePresetFile.FileError, .noValidValues)
        }
        XCTAssertThrowsError(try AppearancePresetFile.decode(Data(count: AppearancePresetValidator.maximumFileBytes + 1))) {
            XCTAssertEqual($0 as? AppearancePresetFile.FileError, .tooLarge)
        }
    }

    func testStoreSaveRenameDeleteAndLimit() {
        let defaults = makeDefaults()
        let store = AppearancePresetStore(defaults: defaults)
        defaults.set("112233", forKey: "dashboardBackgroundColor")
        let saved = store.saveCurrentAppearance(named: "  Benim seti ")
        XCTAssertEqual(saved?.name, "Benim seti")
        XCTAssertEqual(saved?.values["dashboardBackgroundColor"], .string("112233"))
        XCTAssertEqual(store.userPresets().count, 1)
        XCTAssertTrue(store.rename(saved!.id, to: "Yeni ad"))
        XCTAssertEqual(store.userPresets().first?.name, "Yeni ad")
        XCTAssertFalse(store.rename(saved!.id, to: "   "))
        XCTAssertFalse(store.rename("yok", to: "A"))
        store.delete(saved!.id)
        XCTAssertTrue(store.userPresets().isEmpty)
        XCTAssertNil(defaults.object(forKey: AppearancePresetStore.storageKey))

        for index in 0..<AppearancePresetStore.maximumUserPresets { XCTAssertNotNil(store.saveCurrentAppearance(named: "S\(index)")) }
        XCTAssertNil(store.saveCurrentAppearance(named: "fazla"))
    }

    func testCorruptStoredPresetsAreIgnored() {
        let defaults = makeDefaults()
        defaults.set(Data("garbage".utf8), forKey: AppearancePresetStore.storageKey)
        XCTAssertTrue(AppearancePresetStore(defaults: defaults).userPresets().isEmpty)
    }

    func testApplyWritesValidatedValuesAndDetectsApplied() {
        let defaults = makeDefaults()
        let store = AppearancePresetStore(defaults: defaults)
        let preset = BuiltInAppearancePresets.all().first { $0.id == BuiltInAppearancePresets.highContrastID }!
        XCTAssertFalse(store.isApplied(preset))
        store.apply(preset, notify: false)
        XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "000000")
        XCTAssertEqual(defaults.string(forKey: "liquidGlassMaterial"), "solid")
        XCTAssertEqual(defaults.string(forKey: "interfaceTextSize"), "large")
        XCTAssertTrue(store.isApplied(preset))
        let factory = BuiltInAppearancePresets.all().first { $0.id == BuiltInAppearancePresets.defaultID }!
        XCTAssertFalse(store.isApplied(factory))
        store.apply(factory, notify: false)
        XCTAssertTrue(store.isApplied(factory))
        XCTAssertFalse(store.isApplied(preset))
    }

    func testApplyDoesNotTouchNonAppearanceKeys() {
        let defaults = makeDefaults()
        defaults.set(["clipboardHistory"], forKey: "visibleWidgets")
        let preset = AppearancePreset(id: "x", name: "X", isBuiltIn: false,
                                      values: ["visibleWidgets": .string("zzz"), "liquidGlassTint": .string("accent")])
        AppearancePresetStore(defaults: defaults).apply(preset, notify: false)
        XCTAssertEqual(defaults.stringArray(forKey: "visibleWidgets"), ["clipboardHistory"])
        XCTAssertEqual(defaults.string(forKey: "liquidGlassTint"), "accent")
    }

    func testNewKeysAreInBackupAllowListWithStrictTypes() {
        let defaults = makeDefaults()
        let accepted = SettingsTransferService.validatedImport([
            "appearanceUserPresets": Data("[]".utf8), "contextProfilesEnabled": true,
            "contextProfileRules": Data("[]".utf8), "islandHideInFullscreen": true,
            "islandHideApps": ["com.apple.Safari"], "settingsSchemaVersion": 1,
            "contextProfileActiveState": Data("{}".utf8)
        ], existing: defaults)
        XCTAssertEqual(Set(accepted.accepted.keys), [
            "appearanceUserPresets", "contextProfilesEnabled", "contextProfileRules",
            "islandHideInFullscreen", "islandHideApps"
        ])
        let bad = SettingsTransferService.validatedImport(["islandHideInFullscreen": "yes"], existing: defaults)
        XCTAssertTrue(bad.accepted.isEmpty)
    }
}
