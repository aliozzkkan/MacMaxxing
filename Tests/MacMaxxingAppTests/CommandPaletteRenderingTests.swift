import AppKit
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import MacMaxxingApp

@MainActor
final class CommandPaletteRenderingTests: LocalizedTestCase {
    private let size = NSSize(width: 600, height: 460)

    private func appearance(_ glass: LiquidGlassAppearance) -> DashboardAppearance {
        let base = DashboardAppearance.default
        return DashboardAppearance(backgroundColor: base.backgroundColor, widgetColor: base.widgetColor,
                                   buttonColor: base.buttonColor, borderColor: base.borderColor, liquidGlass: glass)
    }

    private func sampleCommands(longTitles: Bool = false) -> [PaletteCommand] {
        let long = String(repeating: "Çok uzun bir başlık ve ayrıntı ", count: 6)
        let pdfIcon = NSWorkspace.shared.icon(for: .pdf)
        pdfIcon.size = NSSize(width: 32, height: 32)
        return [
            PaletteCommand(id: "settings", title: longTitles ? long : "Ayarlar", subtitle: longTitles ? long : "MacMaxxing",
                           symbol: "gearshape", action: {}),
            PaletteCommand(id: "file-1", title: longTitles ? long + ".pdf" : "Yıllık rapor.pdf",
                           subtitle: longTitles ? "~/" + String(repeating: "Klasör/", count: 30) : "~/Documents",
                           symbol: "doc", section: "Dosyalar", icon: pdfIcon,
                           secondaryAction: {}, secondaryHint: "Finder'da göster", action: {}),
            PaletteCommand(id: "file-2", title: "Fatura Şubat.pdf", subtitle: "~/Desktop", symbol: "doc",
                           section: "Dosyalar", icon: pdfIcon, secondaryAction: {}, secondaryHint: "Finder'da göster", action: {}),
            PaletteCommand(id: "emoji-1", title: "Kırmızı kalp", subtitle: "red heart • Kopyala ve yapıştır", symbol: "face.smiling",
                           section: "Emoji", glyph: "❤️", action: {}),
            PaletteCommand(id: "window-1", title: longTitles ? long : "Belge", subtitle: "Pencere • Editör", symbol: "macwindow",
                           section: "Pencereler", action: {}),
            PaletteCommand(id: "snippets", title: "Kısa Metinler", subtitle: "Kayıtlı metinleri düzenle", symbol: "text.badge.plus", action: {}),
            PaletteCommand(id: "color", title: "Ekrandan renk kopyala", subtitle: "HEX renk kodu", symbol: "eyedropper", action: {}),
            PaletteCommand(id: "read", title: "Ekrandan metin ve QR oku", subtitle: "Bir alan seç", symbol: "text.viewfinder", action: {}),
            PaletteCommand(id: "awake", title: "30 dakika uyanık tut", subtitle: "Uyanık tut", symbol: "sun.max", action: {})
        ]
    }

    private func render(_ commands: [PaletteCommand], glass: LiquidGlassAppearance, query: String = "",
                        appearanceName: NSAppearance.Name = .darkAqua) throws -> NSBitmapImageRep {
        let view = CommandPaletteView(commands: commands, appearance: appearance(glass), animatesOpening: false,
                                      initialQuery: query, providers: [], perform: { _ in })
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, size.width, accuracy: 0.5)
        XCTAssertEqual(host.fittingSize.height, size.height, accuracy: 0.5)
        return try renderTestBitmap(AnyView(view), size: size, appearance: NSAppearance(named: appearanceName), settleSeconds: 0.05)
    }

    /// Horizontal neighbours inside the 6 pt strip beside the list padding must match: nothing may bleed past the margins.
    private func assertMarginsAreQuiet(_ image: NSBitmapImageRep, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let top = Int(80 * 2), bottom = Int(410 * 2), width = image.pixelsWide
        for (inner, outer) in [(width - 14, width - 4), (14, 4)] {
            for y in stride(from: top, to: bottom, by: 3) {
                guard let a = image.colorAt(x: inner, y: y)?.usingColorSpace(.deviceRGB),
                      let b = image.colorAt(x: outer, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                let difference = abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
                    + abs(a.blueComponent - b.blueComponent) + abs(a.alphaComponent - b.alphaComponent)
                XCTAssertLessThan(difference, 0.35, "\(name): content reaches the window margin at y=\(y / 2)", file: file, line: line)
            }
        }
    }

    private func check(_ image: NSBitmapImageRep, name: String, glassCenterAlpha: CGFloat = 0.5,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(image.pixelsWide, 1200, file: file, line: line)
        XCTAssertEqual(image.pixelsHigh, 920, file: file, line: line)
        XCTAssertLessThan(image.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0.1, "\(name): 28 pt corner must be transparent", file: file, line: line)
        XCTAssertLessThan(image.colorAt(x: 1199, y: 919)?.alphaComponent ?? 1, 0.1, file: file, line: line)
        XCTAssertGreaterThan(image.colorAt(x: 600, y: 460)?.alphaComponent ?? 0, glassCenterAlpha, "\(name): surface missing", file: file, line: line)
        assertMarginsAreQuiet(image, name, file: file, line: line)
        if let output = ProcessInfo.processInfo.environment["MACMAXXING_PALETTE_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(name).png"))
        }
    }

    func testEmptyQueryDeepGlassDark() throws {
        try check(render([], glass: LiquidGlassAppearance()), name: "empty-dark")
    }

    func testMixedSectionsDeepGlassDark() throws {
        try check(render(sampleCommands(), glass: LiquidGlassAppearance()), name: "mixed-dark")
    }

    func testMixedSectionsDeepGlassLight() throws {
        let glass = LiquidGlassAppearance(panelTheme: .light)
        try check(render(sampleCommands(), glass: glass, appearanceName: .aqua), name: "mixed-light")
    }

    func testClearGlassBothThemes() throws {
        for (theme, name) in [(LiquidGlassPanelTheme.dark, "clear-dark"), (.light, "clear-light")] {
            let glass = LiquidGlassAppearance(material: .clear, panelTheme: theme)
            try check(render(sampleCommands(), glass: glass, appearanceName: theme == .light ? .aqua : .darkAqua),
                      name: name, glassCenterAlpha: 0.1)
        }
    }

    func testLiquidGlassOffUsesTheSolidSurface() throws {
        try check(render(sampleCommands(), glass: LiquidGlassAppearance(isEnabled: false)), name: "glass-off")
        try check(render(sampleCommands(), glass: LiquidGlassAppearance(material: .solid)), name: "glass-solid")
    }

    func testLongTitlesStayInsideTheMargins() throws {
        try check(render(sampleCommands(longTitles: true), glass: LiquidGlassAppearance()), name: "long-dark")
        try check(render(sampleCommands(longTitles: true), glass: LiquidGlassAppearance(panelTheme: .light), appearanceName: .aqua),
                  name: "long-light")
        try check(render(sampleCommands(longTitles: true), glass: LiquidGlassAppearance(isEnabled: false)), name: "long-off")
    }

    func testCalculatorUnitAndNoResultStates() throws {
        try check(render(sampleCommands(), glass: LiquidGlassAppearance(), query: "12 km mil"), name: "unit-row")
        try check(render(sampleCommands(), glass: LiquidGlassAppearance(), query: "2+3*4"), name: "calculator-row")
        try check(render(sampleCommands(), glass: LiquidGlassAppearance(), query: "zzzzqqq"), name: "no-result")
        try check(render(sampleCommands(), glass: LiquidGlassAppearance(), query: "rapor"), name: "static-filter")
    }

    func testRowHeightDoesNotGrowWithContent() throws {
        for command in sampleCommands(longTitles: true) {
            for selected in [false, true] {
                let host = NSHostingView(rootView: PaletteRow(command: command, isSelected: selected, activate: {})
                    .frame(width: 580).fixedSize(horizontal: false, vertical: true))
                host.frame = NSRect(x: 0, y: 0, width: 580, height: 200)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(host.fittingSize.height, CommandPaletteView.rowHeight, accuracy: 0.5, command.id)
            }
        }
    }

    func testWindowSizeIsTheDocumentedLauncherSize() {
        XCTAssertEqual(CommandPaletteController.windowSize, size)
        XCTAssertEqual(CommandPaletteView.cornerRadius, 28)
    }
}
