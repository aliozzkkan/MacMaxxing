import MacMaxxingCore
import XCTest
@testable import MacMaxxingApp

@MainActor
final class PaletteSectioningTests: LocalizedTestCase {
    private func command(_ id: String, section: String? = nil) -> PaletteCommand {
        PaletteCommand(id: id, title: id, subtitle: "", symbol: "star", section: section, action: {})
    }

    func testExistingCallSitesStillCompileWithDefaults() {
        let plain = PaletteCommand(id: "a", title: "A", subtitle: "B", symbol: "star", action: {})
        XCTAssertNil(plain.section)
        XCTAssertNil(plain.icon)
        XCTAssertNil(plain.glyph)
        XCTAssertNil(plain.secondaryAction)
        XCTAssertNil(plain.secondaryCommand)
        XCTAssertFalse(plain.keepsPaletteOpen)
        XCTAssertTrue(plain.contextActions.isEmpty)
    }

    func testDefaultSectionTitles() {
        XCTAssertEqual(PaletteSectioning.title(for: command("calculator")), "Hesap")
        XCTAssertEqual(PaletteSectioning.title(for: command("window-1")), "Pencereler")
        XCTAssertEqual(PaletteSectioning.title(for: command("settings")), "Komutlar")
        XCTAssertEqual(PaletteSectioning.title(for: command("x", section: "Dosyalar")), "Dosyalar")
        XCTAssertEqual(PaletteSectioning.title(for: command("x", section: "")), "Komutlar")
    }

    func testSectionsFollowTheMergedOrder() {
        let merged = PaletteResultMerger.merge(
            calculator: command("calculator"),
            providerResults: [[command("f1", section: "Dosyalar"), command("f2", section: "Dosyalar")],
                              [command("e1", section: "Emoji")]],
            staticMatches: [command("window-1"), command("s1"), command("window-2"), command("s2")])
        let sections = PaletteSectioning.group(merged)
        XCTAssertEqual(sections.map(\.title), ["Hesap", "Dosyalar", "Emoji", "Pencereler", "Komutlar"])
        XCTAssertEqual(sections[3].commands.map(\.id), ["window-1", "window-2"])
        XCTAssertEqual(sections[4].commands.map(\.id), ["s1", "s2"])
    }

    func testNonContiguousRowsOfOneSectionAreGathered() {
        let sections = PaletteSectioning.group([command("a", section: "X"), command("b", section: "Y"), command("c", section: "X")])
        XCTAssertEqual(sections.map(\.title), ["X", "Y"])
        XCTAssertEqual(PaletteSectioning.flatten(sections).map(\.id), ["a", "c", "b"])
    }

    func testFlattenKeepsKeyboardOrderEqualToDrawnOrder() {
        let merged = [command("s1"), command("calculator"), command("w", section: "Pencereler"), command("s2")]
        let sections = PaletteSectioning.group(merged)
        XCTAssertEqual(PaletteSectioning.flatten(sections).map(\.id), ["s1", "s2", "calculator", "w"])
    }

    func testEmptyInputHasNoSections() {
        XCTAssertTrue(PaletteSectioning.group([]).isEmpty)
    }

    func testUpgradedRowFieldsSurviveTheMerger() {
        var ran = false
        let rich = PaletteCommand(id: "file", title: "f", subtitle: "", symbol: "doc", section: "Dosyalar",
                                  secondaryAction: { ran = true }, secondaryHint: "Finder'da göster",
                                  keepsPaletteOpen: true,
                                  contextActions: [PaletteContextAction(id: "shelf", title: "Rafa ekle", symbol: "tray") {}],
                                  action: {})
        let merged = PaletteResultMerger.merge(calculator: nil, providerResults: [[rich]], staticMatches: [])
        let row = merged[0]
        XCTAssertTrue(row.keepsPaletteOpen)
        XCTAssertEqual(row.contextActions.count, 1)
        XCTAssertEqual(row.secondaryHint, "Finder'da göster")
        row.secondaryCommand?.action()
        XCTAssertTrue(ran)
        XCTAssertEqual(row.secondaryCommand?.id, "file#secondary")
    }

    func testWindowRowsCarryThePencerelerSection() {
        let model = PaletteWindowCommands()
        model.apply(.windows([.init(id: "1", title: "Doc", applicationName: "Editor", activate: {})]))
        XCTAssertEqual(model.commands.first?.section, "Pencereler")
    }

    func testGlassStyleFollowsLiquidGlassSettings() {
        func style(_ glass: LiquidGlassAppearance, reduce: Bool = false, lowPower: Bool = false, systemDark: Bool = true) -> PaletteGlassStyle {
            let base = DashboardAppearance.default
            let appearance = DashboardAppearance(backgroundColor: base.backgroundColor, widgetColor: base.widgetColor,
                                                 buttonColor: base.buttonColor, borderColor: base.borderColor, liquidGlass: glass)
            return PaletteGlassStyle(appearance: appearance, reduceTransparency: reduce, lowPowerMode: lowPower, systemIsDark: systemDark)
        }
        XCTAssertEqual(style(LiquidGlassAppearance(isEnabled: true, material: .deep)).material, .deep)
        XCTAssertEqual(style(LiquidGlassAppearance(isEnabled: true, material: .clear)).material, .clear)
        XCTAssertNil(style(LiquidGlassAppearance(isEnabled: false, material: .deep)).material)
        XCTAssertNil(style(LiquidGlassAppearance(isEnabled: true, material: .solid)).material)
        XCTAssertNil(style(LiquidGlassAppearance(isEnabled: true, material: .deep), reduce: true).material)
        XCTAssertTrue(style(LiquidGlassAppearance(isEnabled: true, material: .deep, panelTheme: .light)).isLight)
        XCTAssertFalse(style(LiquidGlassAppearance(isEnabled: true, material: .deep, panelTheme: .dark)).isLight)
        XCTAssertTrue(style(LiquidGlassAppearance(isEnabled: true, material: .deep, panelTheme: .system), systemDark: false).isLight)
        XCTAssertFalse(style(LiquidGlassAppearance(isEnabled: false, material: .deep, panelTheme: .light)).isLight)
        XCTAssertFalse(style(LiquidGlassAppearance(isEnabled: true, material: .deep, panelTheme: .light), reduce: true).isLight)
    }
}
