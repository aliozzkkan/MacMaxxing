import AppKit
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Yeni kişiselleştirme kartları ve Kısayollar sayfası en küçük ve varsayılan ayar penceresi boyutunda çizilir.
final class CustomizationSettingsRenderingTests: LocalizedTestCase {
    @MainActor
    private func renderSection(_ section: SettingsSection, size: NSSize) throws -> NSBitmapImageRep {
        let view = AnyView(SettingsPanelView(
            settings: .default, updateState: .idle, permissions: [], logPath: "",
            onPreview: { _ in }, onSave: { _ in }, onClose: {}, onCheckForUpdates: {},
            onOpenUpdate: {}, onRequestPermissions: {}, onRevealLogs: {}, initialSection: section
        ))
        return try renderTestBitmap(view, size: size)
    }

    private func inkPixels(_ bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 3) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 3) where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { count += 1 }
        }
        return count
    }

    @MainActor
    func testAppearanceAndShortcutsPagesRenderAtMinimumAndDefaultSize() throws {
        for section in [SettingsSection.appearance, .shortcuts] {
            for size in [SettingsWindowLayout.minimumSize, SettingsWindowLayout.defaultSize] {
                let bitmap = try renderSection(section, size: size)
                XCTAssertEqual(bitmap.pixelsWide, Int(size.width * 2))
                XCTAssertGreaterThan(inkPixels(bitmap), 500, "\(section) \(size) boş çizildi")
                if let directory = ProcessInfo.processInfo.environment["MACMAXXING_SETTINGS_PREVIEW_DIR"] {
                    let url = URL(fileURLWithPath: directory, isDirectory: true)
                    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: url.appendingPathComponent("customization-\(section)-\(Int(size.width))x\(Int(size.height)).png"))
                }
            }
        }
    }

    @MainActor
    func testCustomizationCardsAndShortcutsViewRenderStandalone() throws {
        let cards = AnyView(
            IslandCustomizationSettingsCards(textColor: .white).padding(20).background(Color.black)
        )
        XCTAssertGreaterThan(inkPixels(try renderTestBitmap(cards, size: NSSize(width: 640, height: 900))), 500)
        let shortcuts = AnyView(
            ShortcutsSettingsView(colorScheme: .dark).padding(20).background(Color.black)
        )
        XCTAssertGreaterThan(inkPixels(try renderTestBitmap(shortcuts, size: NSSize(width: 640, height: 1_400))), 500)
    }
}
