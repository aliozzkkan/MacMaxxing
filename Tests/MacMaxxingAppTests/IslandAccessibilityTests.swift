import AppKit
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Ada erişilebilirlik katmanı: kontrast jetonları, metin boyutu, boş/yükleniyor bileşenleri ve cam yüzey.
final class IslandAccessibilityTests: LocalizedTestCase {
    func testIncreasedContrastRaisesHairlinesAndTextButNeverLowersThem() {
        for x in stride(from: 0.0, through: 1.0, by: 0.02) {
            XCTAssertGreaterThanOrEqual(WidgetInk.increasedContrastAlpha(x), x - 0.0001, "alpha \(x)")
            XCTAssertLessThanOrEqual(WidgetInk.increasedContrastAlpha(x), 1)
        }
        XCTAssertEqual(WidgetInk.increasedContrastAlpha(0), 0)
        XCTAssertGreaterThan(WidgetInk.increasedContrastAlpha(0.12), 0.3, "hairline belirgin olmalı")
        XCTAssertGreaterThan(WidgetInk.increasedContrastAlpha(0.42), 0.65, "üçüncül metin güçlenmeli")
        XCTAssertGreaterThan(WidgetInk.increasedContrastAlpha(0.6), 0.75)
    }

    func testTextStylesScaleWithUserTextSize() {
        XCTAssertEqual(IslandTextSize.normal.scale, 1)
        XCTAssertLessThan(IslandTextSize.small.scale, 1)
        XCTAssertGreaterThan(IslandTextSize.large.scale, 1)
        let suite = "island-text-size-" + UUID().uuidString
        let defaults = InMemoryTestDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(IslandTextSize.stored(in: defaults), .normal)
        defaults.set("large", forKey: IslandTextSize.defaultsKey)
        XCTAssertEqual(IslandTextSize.stored(in: defaults), .large)
        defaults.set("bozuk", forKey: IslandTextSize.defaultsKey)
        XCTAssertEqual(IslandTextSize.stored(in: defaults), .normal)
    }

    @MainActor
    func testTextSizeSettingIsTransferable() {
        let suite = "island-text-size-transfer-" + UUID().uuidString
        let defaults = InMemoryTestDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let result = SettingsTransferService.validatedImport([IslandTextSize.defaultsKey: "large"], existing: defaults)
        XCTAssertEqual(result.accepted[IslandTextSize.defaultsKey] as? String, "large")
        defaults.set("small", forKey: IslandTextSize.defaultsKey)
        XCTAssertEqual(SettingsTransferService.safeExportValues(from: defaults)[IslandTextSize.defaultsKey] as? String, "small")
    }

    @MainActor
    func testMotionTokensHonourSpeedMultiplierHook() {
        defer { IslandCustomizationRuntime.install(.default) }
        IslandCustomizationRuntime.install(.default)
        XCTAssertEqual(IslandMotion.speed, 1)
        XCTAssertNotNil(IslandMotion.layout)
        var fast = IslandCustomization.default
        fast.animationSpeed = 1.5
        IslandCustomizationRuntime.install(fast)
        XCTAssertEqual(IslandMotion.speed, 1.5)
        XCTAssertNotNil(IslandMotion.layout)
    }

    @MainActor
    private func render<V: View>(_ view: V, size: NSSize, contrast: ColorSchemeContrast = .standard) throws -> NSBitmapImageRep {
        try renderTestBitmap(
            AnyView(
                view.environment(\.widgetContrastOverride, contrast)
                    .environment(\.glassReduceTransparencyOverride, true)
            ),
            size: size
        )
    }

    private func inkCount(_ bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 { count += 1 }
        }
        return count
    }

    @MainActor
    func testEmptyStateAndLoadingPlaceholderRenderInsideTheirFrameForEveryVariant() throws {
        let size = NSSize(width: 300, height: 96)
        for contrast in [ColorSchemeContrast.standard, .increased] {
            do {
                let empty = try render(
                    IslandEmptyState(symbol: "speaker.slash", title: "Ses bağlantısı olan uygulama bulunamadı", detail: "Bir uygulamada ses oynatın.")
                        .frame(width: size.width, height: size.height),
                    size: size, contrast: contrast
                )
                XCTAssertGreaterThan(inkCount(empty), 200, "boş durum çizilmedi")
                let horizontal = try render(
                    IslandEmptyState(symbol: "tray", title: "Dosyaları buraya bırak", detail: "Bırakılan dosyalar burada saklanır.", horizontal: true, highlighted: true)
                        .frame(width: size.width, height: size.height),
                    size: size, contrast: contrast
                )
                XCTAssertGreaterThan(inkCount(horizontal), 200)
                let loading = try render(
                    IslandLoadingPlaceholder(title: "Sözler yükleniyor").frame(width: size.width, height: size.height, alignment: .top),
                    size: size, contrast: contrast
                )
                XCTAssertGreaterThan(inkCount(loading), 200, "yükleniyor yer tutucusu çizilmedi")
            }
        }
    }

    @MainActor
    func testIncreasedContrastDrawsMoreVisibleHairline() throws {
        let size = NSSize(width: 120, height: 40)
        func hairline(_ contrast: ColorSchemeContrast) throws -> Double {
            let bitmap = try render(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(IslandTheme.Surface.hairline, lineWidth: 1)
                    .padding(4).frame(width: size.width, height: size.height),
                size: size, contrast: contrast
            )
            var total = 0.0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide { total += Double(bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) }
            }
            return total
        }
        XCTAssertGreaterThan(try hairline(.increased), try hairline(.standard) * 1.8)
    }

    func testGlassBackdropSolidColorsAreOpaqueAndRoleAware() {
        XCTAssertNotEqual(GlassBackdrop.solidColor(isLight: true), GlassBackdrop.solidColor(isLight: false))
        XCTAssertTrue(GlassBackdropRole.panel(isLight: true).isLight)
        XCTAssertFalse(GlassBackdropRole.hud.isLight)
    }
}
