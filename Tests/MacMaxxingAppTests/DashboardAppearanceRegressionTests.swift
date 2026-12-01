import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class DashboardAppearanceRegressionTests: LocalizedTestCase {
    func testSettingsWindowDefaultsToEightHundredPointsAndStaysOnSmallerScreens() {
        XCTAssertEqual(SettingsWindowLayout.defaultSize.width, 800)
        XCTAssertEqual(
            SettingsWindowLayout.initialSize(
                for: NSRect(x: 0, y: 0, width: 2_000, height: 1_200)
            ).width,
            800
        )
        XCTAssertEqual(
            SettingsWindowLayout.initialSize(
                for: NSRect(x: 0, y: 0, width: 1_200, height: 800)
            ).width,
            800
        )
    }

    func testExternalWidgetLayoutChangeRequiresSettingsDraftReload() {
        let previous = AppSettings(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: false,
            theme: .dark,
            visibleWidgets: [.legacy("powerCenter"), .legacy("systemHealth")]
        )
        let incoming = AppSettings(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: false,
            theme: .dark,
            visibleWidgets: [.legacy("sonyHeadphones"), .legacy("nowPlaying")]
        )

        XCTAssertTrue(
            SettingsEditingStateReloadPolicy.requiresReset(
                current: previous,
                incoming: incoming
            )
        )
        XCTAssertFalse(
            SettingsEditingStateReloadPolicy.requiresReset(
                current: incoming,
                incoming: incoming
            )
        )
    }

    @MainActor
    func testBlackDashboardMatchesCameraBlackAtEveryGlassIntensity() throws {
        for opacity in [0.0, AppSettings.defaultDashboardOpacity, 1.0] {
            let image = try renderTestBitmap(AnyView(appSurfaceBackground(
                role: .dashboard, cornerRadius: 24, opacity: opacity,
                dashboardTint: .black, usesDashboardDarkOverlay: true
            )), size: NSSize(width: 180, height: 120))
            let color = try centerColor(of: image)
            XCTAssertEqual(color.alphaComponent, 1, accuracy: 0.001)
            XCTAssertEqual(color.redComponent, 0, accuracy: 0.001)
            XCTAssertEqual(color.greenComponent, 0, accuracy: 0.001)
            XCTAssertEqual(color.blueComponent, 0, accuracy: 0.001)
        }
    }

    @MainActor
    func testDashboardTintRemainsVisibleAtFullGlassIntensity() throws {
        for usesDarkOverlay in [true, false] {
            let red = try renderDashboard(tint: .red, usesDarkOverlay: usesDarkOverlay)
            let blue = try renderDashboard(tint: .blue, usesDarkOverlay: usesDarkOverlay)
            let redCenter = try centerColor(of: red)
            let blueCenter = try centerColor(of: blue)

            XCTAssertGreaterThan(redCenter.redComponent, blueCenter.redComponent + 0.10)
            XCTAssertGreaterThan(blueCenter.blueComponent, redCenter.blueComponent + 0.10)
        }
    }

    @MainActor
    func testEveryWidgetDetailUsesTheSameSettingsBackground() throws {
        let red = try renderDetailBackground(accent: .red)
        let blue = try renderDetailBackground(accent: .blue)
        let redCenter = try centerColor(of: red)
        let blueCenter = try centerColor(of: blue)

        XCTAssertEqual(redCenter.redComponent, blueCenter.redComponent, accuracy: 0.001)
        XCTAssertEqual(redCenter.greenComponent, blueCenter.greenComponent, accuracy: 0.001)
        XCTAssertEqual(redCenter.blueComponent, blueCenter.blueComponent, accuracy: 0.001)

        if let directory = ProcessInfo.processInfo.environment["MACMAXXING_DETAIL_BACKGROUND_PREVIEW_DIR"] {
            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let data = try XCTUnwrap(red.representation(using: .png, properties: [:]))
            try data.write(to: url.appendingPathComponent("shared-detail-background.png"), options: .atomic)
        }
    }

    @MainActor
    func testWidgetDetailBackgroundCanBecomeFullyTransparentWithoutChangingContentOpacity() throws {
        let image = try renderDetailBackground(accent: .green, surfaceOpacity: 0)
        let center = try centerColor(of: image)

        XCTAssertLessThan(center.alphaComponent, 0.02)
    }

    @MainActor
    func testFullWidgetDetailOpacityProducesAnOpaqueSurface() throws {
        let image = try renderDetailBackground(accent: .green, surfaceOpacity: 1)
        let center = try centerColor(of: image)

        XCTAssertGreaterThan(center.alphaComponent, 0.995)
    }

    @MainActor
    private func renderDashboard(
        tint: Color,
        usesDarkOverlay: Bool
    ) throws -> NSBitmapImageRep {
        let size = NSSize(width: 180, height: 120)
        let view = AnyView(
            appSurfaceBackground(
                role: .dashboard,
                cornerRadius: 24,
                opacity: 1,
                dashboardTint: tint,
                usesDashboardDarkOverlay: usesDarkOverlay
            )
            .frame(width: size.width, height: size.height)
        )
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    @MainActor
    private func renderDetailBackground(accent: Color, surfaceOpacity: Double = 1) throws -> NSBitmapImageRep {
        let size = NSSize(width: 180, height: 120)
        let view = AnyView(
            AppDetailGlassBackground(accent: accent)
                .environment(\.detailSurfaceOpacity, 0.82)
                .environment(\.widgetDetailSurfaceOpacity, surfaceOpacity)
                .frame(width: size.width, height: size.height)
        )
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

    private func centerColor(of image: NSBitmapImageRep) throws -> NSColor {
        try XCTUnwrap(
            image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?
                .usingColorSpace(.deviceRGB)
        )
    }
}
