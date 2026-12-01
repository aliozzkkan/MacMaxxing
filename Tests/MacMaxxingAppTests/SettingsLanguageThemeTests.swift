import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class SettingsLanguageThemeTests: LocalizedTestCase {
    func testCachedMenuTitlesFollowLanguageChanges() {
        defer { L10n.setLanguageOverride(nil) }
        L10n.setLanguageOverride("tr")
        XCTAssertEqual(TopBarHandleMenuItem.defaultItems.first(where: { $0.action == .settings })?.title, "Ayarlar")
        L10n.setLanguageOverride("en")
        XCTAssertEqual(TopBarHandleMenuItem.defaultItems.first(where: { $0.action == .settings })?.title, "Settings")
    }

    @MainActor
    func testLanguagePreferencePersistsAndDoesNotRewriteDashboardSettings() throws {
        let suite = "MacMaxxing.language-test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); L10n.setLanguageOverride(nil) }
        let settings = SettingsStore(defaults: defaults)
        settings.save(.default)
        let before = defaults.data(forKey: "dashboardPages")
        let language = AppLanguageStore(defaults: defaults)
        var changes = 0
        language.onChange = { changes += 1 }
        language.select("en")
        language.select("en")
        XCTAssertEqual(changes, 1)
        XCTAssertEqual(L10n.text(.settingsTitle), "Settings")
        XCTAssertEqual(AppLanguageStore(defaults: defaults).selection, "en")
        XCTAssertEqual(defaults.data(forKey: "dashboardPages"), before)
        language.select("system")
        XCTAssertNil(L10n.languageOverride)
        XCTAssertEqual(L10n.text(.settingsTitle), "Ayarlar")
    }

    @MainActor
    func testSettingsThemesRenderAtMinimumSizeInBothLanguages() throws {
        _ = AppLanguageStore.shared
        defer { L10n.setLanguageOverride(nil) }
        let size = SettingsWindowLayout.minimumSize
        var brightness: [AppTheme: CGFloat] = [:]
        for code in ["en", "tr"] {
            L10n.setLanguageOverride(code)
            for theme in [AppTheme.light, .dark] {
                for section in [SettingsSection.general, .panel, .updates] {
                    let view = SettingsPanelView(
                        settings: .sanitized(refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: theme), updateState: .idle, permissions: [], logPath: "",
                        onPreview: { _ in }, onSave: { _ in }, onClose: {}, onCheckForUpdates: {},
                        onOpenUpdate: {}, onRequestPermissions: {}, onRevealLogs: {}, initialSection: section
                    )
                    let bitmap = try renderTestBitmap(AnyView(view.environment(\.colorScheme, theme == .dark ? .dark : .light)), size: size)
                    XCTAssertEqual(bitmap.pixelsWide, Int(size.width * 2))
                    let color = try XCTUnwrap(bitmap.colorAt(x: 400, y: 24)?.usingColorSpace(.deviceRGB))
                    brightness[theme] = (color.redComponent + color.greenComponent + color.blueComponent) / 3
                    if let path = ProcessInfo.processInfo.environment["MACMAXXING_SETTINGS_PREVIEW_DIR"] {
                        let directory = URL(fileURLWithPath: path)
                        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                            .write(to: directory.appendingPathComponent("\(code)-\(theme.rawValue)-\(section).png"))
                    }
                }
            }
        }
        XCTAssertGreaterThan(try XCTUnwrap(brightness[.light]), try XCTUnwrap(brightness[.dark]) + 0.35)
    }
}
