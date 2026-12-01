import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class SettingsCustomizationRenderingTests: LocalizedTestCase {
    @MainActor
    func testScreenshotFolderGrantRendersAtMinimumAndDefaultSettingsSize() throws {
        for size in [SettingsWindowLayout.minimumSize, SettingsWindowLayout.defaultSize] {
            let view = AnyView(SettingsPanelView(
                settings: .default, updateState: .idle,
                permissions: [PermissionItem(kind: .screenshotFolder, level: .allowed,
                    detail: "Klasör okunabiliyor. Silme ve kayıt erişimi işlem sırasında kontrol edilir; ekran kaydı izni bu erişimi sağlamaz.")],
                logPath: "", onPreview: { _ in }, onSave: { _ in }, onClose: {},
                onCheckForUpdates: {}, onOpenUpdate: {}, onRequestPermissions: {},
                onRevealLogs: {}, initialSection: .permissions
            ))
            let image = try renderTestBitmap(view, size: size)
            let directory = URL(fileURLWithPath: "/tmp/macmaxxing-folder-grant-previews", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                to: directory.appendingPathComponent("permissions-\(Int(size.width))x\(Int(size.height)).png"))
        }
    }

    @MainActor
    func testDynamicIslandControlsRenderAtMinimumAndDefaultSettingsSize() throws {
        for size in [SettingsWindowLayout.minimumSize, SettingsWindowLayout.defaultSize] {
            let view = AnyView(
                SettingsPanelView(
                    settings: .default,
                    updateState: .idle,
                    permissions: [],
                    logPath: "",
                    onPreview: { _ in },
                    onSave: { _ in },
                    onClose: {},
                    onCheckForUpdates: {},
                    onOpenUpdate: {},
                    onRequestPermissions: {},
                    onRevealLogs: {},
                    initialSection: .dynamicIsland
                )
            )
            let image = try renderTestBitmap(view, size: size)
            XCTAssertEqual(image.pixelsWide, Int(size.width * 2))
            XCTAssertEqual(image.pixelsHigh, Int(size.height * 2))

            if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_SETTINGS_PREVIEW_DIR"] {
                let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                try data.write(to: directory.appendingPathComponent("settings-dynamic-island-\(Int(size.width))x\(Int(size.height)).png"), options: .atomic)
            }
        }
    }

    /// Görünüm sayfası: canlı ada önizlemesi ve birincil Liquid Glass / Çentik kartları, en küçük ve varsayılan boyutta.
    @MainActor
    func testAppearancePreviewRendersAtMinimumAndDefaultSettingsSize() throws {
        let variants: [(String, LiquidGlassAppearance)] = [
            ("deep-island", LiquidGlassAppearance(isEnabled: true, material: .deep, usesIslandLayout: true)),
            ("clear-classic", LiquidGlassAppearance(isEnabled: true, material: .clear, usesIslandLayout: false)),
            ("off", .default)
        ]
        for (name, glass) in variants {
            let settings = AppSettings(
                refreshIntervalSeconds: 10,
                showsTopBarHandle: true,
                theme: .dark,
                dashboardAppearance: DashboardAppearance(
                    backgroundColor: DashboardAppearance.default.backgroundColor,
                    widgetColor: DashboardAppearance.default.widgetColor,
                    buttonColor: DashboardAppearance.default.buttonColor,
                    borderColor: DashboardAppearance.default.borderColor,
                    liquidGlass: glass
                )
            )
            for size in [SettingsWindowLayout.minimumSize, SettingsWindowLayout.defaultSize] {
                let view = AnyView(SettingsPanelView(
                    settings: settings, updateState: .idle, permissions: [], logPath: "",
                    onPreview: { _ in }, onSave: { _ in }, onClose: {}, onCheckForUpdates: {},
                    onOpenUpdate: {}, onRequestPermissions: {}, onRevealLogs: {}, initialSection: .appearance
                ))
                let image = try renderTestBitmap(view, size: size)
                XCTAssertEqual(image.pixelsWide, Int(size.width * 2))
                if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_SETTINGS_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(image.representation(using: .png, properties: [:])).write(
                        to: directory.appendingPathComponent("settings-appearance-\(name)-\(Int(size.width))x\(Int(size.height)).png"), options: .atomic)
                }
            }
        }
    }
}
