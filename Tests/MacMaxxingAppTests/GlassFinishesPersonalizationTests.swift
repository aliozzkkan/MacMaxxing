import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Düz Siyah bitişi, cam tonu, hazır renk paleti ve simge seçimleri.
@MainActor
final class GlassFinishesPersonalizationTests: LocalizedTestCase {
    private func defaults() throws -> UserDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "MacMaxxingAppTests.GlassFinishes.\(UUID().uuidString)"))
    }

    // MARK: Düz Siyah

    func testSolidMaterialIsAlwaysFlatAndNeverLight() {
        let solid = LiquidGlassAppearance(isEnabled: true, material: .solid, panelTheme: .light)
        for reduce in [false, true] {
            for lowPower in [false, true] {
                XCTAssertNil(solid.effectiveMaterial(reduceTransparency: reduce, lowPowerMode: lowPower))
                XCTAssertFalse(solid.lightPanelActive(reduceTransparency: reduce, lowPowerMode: lowPower, systemIsDark: false))
            }
        }
        XCTAssertEqual(LiquidGlassMaterial.allCases.count, 3)
        XCTAssertFalse(LiquidGlassMaterial.solid.isGlass)
        // Cam türleri değişmedi.
        XCTAssertEqual(LiquidGlassAppearance(material: .deep).effectiveMaterial(reduceTransparency: false, lowPowerMode: false), .deep)
        XCTAssertEqual(LiquidGlassAppearance(material: .clear).effectiveMaterial(reduceTransparency: false, lowPowerMode: false), .clear)
    }

    // MARK: Kalıcılık

    func testMaterialAndTintRoundTripThroughTheStore() throws {
        let defaults = try defaults()
        XCTAssertEqual(SettingsStore(defaults: defaults).load().dashboardAppearance.liquidGlass.glassTint, .neutral)
        let base = DashboardAppearance.default
        for tint in [LiquidGlassTint.neutral, .accent, .custom(AppColorValue(red: 200, green: 30, blue: 90))] {
            let glass = LiquidGlassAppearance(material: .solid, glassTint: tint)
            SettingsStore(defaults: defaults).save(AppSettings.sanitized(
                refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
                dashboardAppearance: DashboardAppearance(
                    backgroundColor: base.backgroundColor, widgetColor: base.widgetColor,
                    buttonColor: base.buttonColor, borderColor: base.borderColor, liquidGlass: glass
                )
            ))
            XCTAssertEqual(SettingsStore(defaults: defaults).load().dashboardAppearance.liquidGlass, glass)
        }
    }

    func testTintStorageSanitizesGarbage() {
        XCTAssertEqual(LiquidGlassTint(storageValue: nil), .neutral)
        XCTAssertEqual(LiquidGlassTint(storageValue: "  "), .neutral)
        XCTAssertEqual(LiquidGlassTint(storageValue: "not-a-color"), .neutral)
        XCTAssertEqual(LiquidGlassTint(storageValue: "#ff8800"), .custom(AppColorValue(red: 255, green: 136, blue: 0)))
        let accent = AppColorValue(red: 1, green: 2, blue: 3)
        XCTAssertNil(LiquidGlassTint.neutral.resolvedColor(accent: accent))
        XCTAssertEqual(LiquidGlassTint.accent.resolvedColor(accent: accent), accent)
    }

    func testOnboardingKeepsTheNewFields() {
        let base = AppSettings.default.dashboardAppearance
        let custom = AppSettings.default.replacingDashboardAppearance(DashboardAppearance(
            backgroundColor: base.backgroundColor, widgetColor: base.widgetColor, buttonColor: base.buttonColor,
            borderColor: base.borderColor,
            liquidGlass: LiquidGlassAppearance(material: .solid, glassTint: .accent)
        ))
        let applied = OnboardingSelections(settings: custom).applying(to: custom)
        XCTAssertEqual(applied.dashboardAppearance.liquidGlass.glassTint, .accent)
        XCTAssertEqual(applied.dashboardAppearance, custom.dashboardAppearance)
        var changed = OnboardingSelections(settings: custom)
        changed.material = .clear
        XCTAssertEqual(changed.applying(to: custom).dashboardAppearance.liquidGlass.glassTint, .accent)
    }

    // MARK: Ton kısma

    func testTintClampKeepsReadableContrastInBothThemes() {
        let colors = AccentColorPalette.swatches.map(\.color) + [
            AppColorValue(red: 255, green: 255, blue: 0), AppColorValue(red: 255, green: 255, blue: 255),
            AppColorValue(red: 0, green: 0, blue: 0), AppColorValue(red: 0, green: 0, blue: 160)
        ]
        for color in colors {
            for light in [false, true] {
                for requested in [0.1, 0.3, 0.34, 1.0] {
                    let clamped = LiquidGlassTintContrast.clampedOpacity(requested: requested, color: color, isLight: light)
                    XCTAssertLessThanOrEqual(clamped, min(requested, LiquidGlassTintContrast.strongestWash) + 1e-9)
                    XCTAssertGreaterThanOrEqual(
                        LiquidGlassTintContrast.contrast(of: color, opacity: clamped, isLight: light),
                        LiquidGlassTintContrast.minimumContrast - 0.01,
                        "\(color.rawValue) \(light ? "açık" : "koyu") \(requested)"
                    )
                }
            }
        }
        // İstek ne olursa olsun karışım üst sınırı aşmaz.
        XCTAssertEqual(
            LiquidGlassTintContrast.clampedOpacity(requested: 5, color: AppColorValue(red: 0, green: 0, blue: 160), isLight: false),
            LiquidGlassTintContrast.strongestWash, accuracy: 1e-9
        )
        // Çok açık bir ton açık temada koyu metni boğamayacak kadar kısılır; ölçüt gerçekten uygulanır.
        let almostInk = AppColorValue(red: 30, green: 30, blue: 40)
        XCTAssertGreaterThanOrEqual(
            LiquidGlassTintContrast.contrast(
                of: almostInk,
                opacity: LiquidGlassTintContrast.clampedOpacity(requested: 0.34, color: almostInk, isLight: true),
                isLight: true
            ),
            LiquidGlassTintContrast.minimumContrast - 0.01
        )
    }

    // MARK: Palet

    func testPaletteHasTwelveDistinctColorsAndIncludesTheDefaultAccent() {
        let swatches = AccentColorPalette.swatches
        XCTAssertEqual(swatches.count, 12)
        XCTAssertEqual(Set(swatches.map(\.color)).count, 12)
        XCTAssertEqual(Set(swatches.map(\.id)).count, 12)
        XCTAssertEqual(Set(swatches.map(\.name)).count, 12)
        XCTAssertTrue(swatches.contains { $0.color == DashboardAppearance.default.buttonColor })
        XCTAssertEqual(Color(red: 70.0 / 255, green: 155.0 / 255, blue: 1).appColorValue, DashboardAppearance.default.buttonColor)
    }

    // MARK: Simgeler

    func testStatusSymbolsExistAndDefaultStaysBolt() {
        XCTAssertEqual(StatusItemSymbol.allCases.count, 6)
        XCTAssertEqual(StatusItemSymbol.default.symbolName, "bolt.fill")
        for symbol in StatusItemSymbol.allCases {
            XCTAssertNotNil(NSImage(systemSymbolName: symbol.symbolName, accessibilityDescription: nil), symbol.symbolName)
        }
    }

    func testIconPreferencesRoundTripAndFallBackToDefaults() throws {
        let defaults = try defaults()
        XCTAssertEqual(AppIconPreferences.load(from: defaults), AppIconPreferences())
        AppIconPreferences(statusSymbol: .drop, appIcon: .purple).save(to: defaults)
        XCTAssertEqual(AppIconPreferences.load(from: defaults), AppIconPreferences(statusSymbol: .drop, appIcon: .purple))
        defaults.set("bogus", forKey: AppIconPreferences.Key.statusSymbol)
        XCTAssertEqual(AppIconPreferences.load(from: defaults).statusSymbol, .bolt)
    }

    func testIconVariantsAreSixDistinctImagesOfTheSourceSize() throws {
        let source = try XCTUnwrap(sourceIcon())
        let variants = AppIconFactory.allVariants(from: source)
        XCTAssertEqual(variants.count, 6)
        var fingerprints = Set<Data>()
        for variant in AppIconVariant.allCases {
            let image = try XCTUnwrap(variants[variant], variant.rawValue)
            XCTAssertEqual(image.size, source.size)
            let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let source = try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(cg.width, source.width)
            XCTAssertEqual(cg.height, source.height)
            fingerprints.insert(try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])))
        }
        XCTAssertEqual(fingerprints.count, 6)
    }

    func testPersonalizationAppliesAndResetsPreferences() throws {
        let defaults = try defaults()
        _ = NSApplication.shared
        let personalization = AppIconPersonalization(defaults: defaults)
        personalization.update { $0.statusSymbol = .gauge }
        XCTAssertEqual(AppIconPreferences.load(from: defaults).statusSymbol, .gauge)
        personalization.reset()
        XCTAssertEqual(AppIconPreferences.load(from: defaults), AppIconPreferences())
    }

    private func sourceIcon() -> NSImage? {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/MacMaxxingIcon.png")
        return NSImage(contentsOf: url)
    }

    // MARK: Render

    private func render(_ material: LiquidGlassMaterial, tint: AppColorValue?, light: Bool = false) throws -> NSBitmapImageRep {
        try renderTestBitmap(AnyView(
            LiquidGlassPanelBackground(
                material: material, shape: AnyShape(RoundedRectangle(cornerRadius: 24)), opacity: 1,
                connectorHeight: 0, panelHeight: 200, visibleHeight: 200, edge: .none, glassTint: tint
            )
            .environment(\.widgetPanelIsLight, light)
        ), size: NSSize(width: 300, height: 200), scale: 1)
    }

    func testSolidSurfaceRendersOpaqueBlackAndTintedGlassRendersWithoutOverflow() throws {
        let solid = try render(.solid, tint: AppColorValue(red: 255, green: 0, blue: 0))
        for (x, y) in [(150, 100), (60, 40), (240, 160)] {
            let pixel = try XCTUnwrap(solid.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
            XCTAssertEqual(pixel.alphaComponent, 1, accuracy: 0.01)
            XCTAssertLessThan(pixel.redComponent + pixel.greenComponent + pixel.blueComponent, 0.03, "Düz Siyah ton almamalı")
        }

        for light in [false, true] {
            let tinted = try render(.deep, tint: AppColorValue(red: 70, green: 155, blue: 255), light: light)
            XCTAssertEqual(tinted.pixelsWide, 300)
            XCTAssertEqual(tinted.pixelsHigh, 200)
            let neutral = try render(.deep, tint: nil, light: light)
            let a = try XCTUnwrap(tinted.colorAt(x: 150, y: 100)?.usingColorSpace(.sRGB))
            let b = try XCTUnwrap(neutral.colorAt(x: 150, y: 100)?.usingColorSpace(.sRGB))
            // Ton, nötr cama göre maviye kayar.
            XCTAssertGreaterThan(a.blueComponent - a.redComponent, b.blueComponent - b.redComponent)
        }
    }
}
