import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Ayarlar > Görünüm > "Çentik özellikleri" kartını gerçek pencere genişliğinde, uzun bir tuvalde
/// render eder; kart kaydırma alanının aşağısında kaldığı için yükseklik sayfanın tamamını kapsar.
final class LiveActivitySettingsRenderingTests: LocalizedTestCase {
    @MainActor
    func testNotchExtrasCardRendersAtSettingsWidths() throws {
        let variants: [(String, NotchExtrasPreferences)] = [
            ("on", .default),
            ("master-off", NotchExtrasPreferences(liveActivitiesEnabled: false)),
            ("partial", NotchExtrasPreferences(enabledLiveActivities: [.media, .charging, .builds]))
        ]
        for (name, extras) in variants {
            let appearance = DashboardAppearance(
                backgroundColor: DashboardAppearance.default.backgroundColor,
                widgetColor: DashboardAppearance.default.widgetColor,
                buttonColor: DashboardAppearance.default.buttonColor,
                borderColor: DashboardAppearance.default.borderColor,
                liquidGlass: LiquidGlassAppearance(isEnabled: true, material: .deep, usesIslandLayout: true),
                notchExtras: extras
            )
            let settings = AppSettings(refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
                                       dashboardAppearance: appearance)
            for width in [SettingsWindowLayout.minimumSize.width, SettingsWindowLayout.defaultSize.width] {
                let size = NSSize(width: width, height: 4200)
                let view = AnyView(SettingsPanelView(
                    settings: settings, updateState: .idle, permissions: [], logPath: "",
                    onPreview: { _ in }, onSave: { _ in }, onClose: {}, onCheckForUpdates: {},
                    onOpenUpdate: {}, onRequestPermissions: {}, onRevealLogs: {}, initialSection: .appearance
                ))
                let image = try renderTestBitmap(view, size: size)
                XCTAssertEqual(image.pixelsWide, Int(width * 2))
                if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_SETTINGS_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                        to: directory.appendingPathComponent("notch-extras-\(name)-\(Int(width)).png"), options: .atomic)
                }
            }
        }
    }
}
