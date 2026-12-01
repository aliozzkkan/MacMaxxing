import XCTest
@testable import MacMaxxingCore

final class WidgetPreferencesTests: LocalizedTestCase {
    func testPreferenceLimitsAreSanitized() {
        let preferences = WidgetPreferences(refreshIntervalSeconds: 0, maximumRows: 500)

        XCTAssertEqual(preferences.refreshIntervalSeconds, 2)
        XCTAssertEqual(preferences.maximumRows, 100)
    }

    func testWidgetFontSizeDefaultsToOneHundredPercent() {
        XCTAssertEqual(
            WidgetPreferences().fontSizePercentage,
            WidgetTextSizing.defaultPercentage
        )
    }

    func testWidgetFontSizeIsClampedToSupportedRange() {
        let tooSmall = WidgetPreferences(integerOptions: [WidgetTextSizing.optionKey: 20])
        let tooLarge = WidgetPreferences(integerOptions: [WidgetTextSizing.optionKey: 400])

        XCTAssertEqual(tooSmall.fontSizePercentage, WidgetTextSizing.allowedPercentageRange.lowerBound)
        XCTAssertEqual(tooLarge.fontSizePercentage, WidgetTextSizing.allowedPercentageRange.upperBound)
        XCTAssertEqual(
            WidgetPreferences.sanitized(tooLarge)
                .integerOptions[WidgetTextSizing.optionKey],
            WidgetTextSizing.allowedPercentageRange.upperBound
        )
    }

    func testWidgetAppearanceDefaultsToDashboardColorsAndFullOpacity() {
        let preferences = WidgetPreferences()

        XCTAssertTrue(WidgetAppearancePreferences.usesDashboardColors(in: preferences))
        XCTAssertEqual(WidgetAppearancePreferences.opacityPercentage(in: preferences), 100)
        XCTAssertEqual(WidgetAppearancePreferences.detailOpacityPercentage(in: preferences), 100)
    }

    func testWidgetAppearanceColorsAndOpacityAreSanitized() {
        let preferences = WidgetPreferences(
            integerOptions: [WidgetAppearancePreferences.opacityPercentageKey: 2],
            textOptions: [
                WidgetAppearancePreferences.surfaceColorKey: "#aabbcc",
                WidgetAppearancePreferences.actionColorKey: "not-a-color"
            ]
        )
        let sanitized = WidgetPreferences.sanitized(preferences)

        XCTAssertEqual(WidgetAppearancePreferences.surfaceColor(in: sanitized)?.rawValue, "AABBCC")
        XCTAssertNil(WidgetAppearancePreferences.actionColor(in: sanitized))
        XCTAssertEqual(WidgetAppearancePreferences.opacityPercentage(in: sanitized), 2)

        let fullyTransparent = WidgetPreferences(
            integerOptions: [
                WidgetAppearancePreferences.opacityPercentageKey: -10,
                WidgetAppearancePreferences.detailOpacityPercentageKey: -10
            ]
        )
        let sanitizedTransparent = WidgetPreferences.sanitized(fullyTransparent)
        XCTAssertEqual(
            WidgetAppearancePreferences.opacityPercentage(in: sanitizedTransparent),
            0
        )
        XCTAssertEqual(
            WidgetAppearancePreferences.detailOpacityPercentage(in: sanitizedTransparent),
            0
        )
    }

    func testWidgetResizeDefaultsUseDirectResizeAndSizeStudio() {
        let preferences = WidgetPreferences()

        XCTAssertTrue(WidgetResizePreferences.directResizeEnabled(in: preferences))
        XCTAssertEqual(WidgetResizePreferences.sizeSelectorStyle(in: preferences), .studio)
    }

    func testWidgetResizePreferencesSupportQuickPaletteAndSanitizeUnknownStyle() {
        let quickPalette = WidgetPreferences(
            booleanOptions: [WidgetResizePreferences.directResizeEnabledKey: false],
            textOptions: [WidgetResizePreferences.sizeSelectorStyleKey: WidgetSizeSelectorStyle.quickPalette.rawValue]
        )
        XCTAssertFalse(WidgetResizePreferences.directResizeEnabled(in: quickPalette))
        XCTAssertEqual(WidgetResizePreferences.sizeSelectorStyle(in: quickPalette), .quickPalette)

        let invalid = WidgetPreferences(
            textOptions: [WidgetResizePreferences.sizeSelectorStyleKey: "unknown"]
        )
        let sanitized = WidgetPreferences.sanitized(invalid)
        XCTAssertEqual(WidgetResizePreferences.sizeSelectorStyle(in: sanitized), .studio)
        XCTAssertEqual(
            sanitized.textOptions[WidgetResizePreferences.sizeSelectorStyleKey],
            WidgetSizeSelectorStyle.studio.rawValue
        )
    }
}
