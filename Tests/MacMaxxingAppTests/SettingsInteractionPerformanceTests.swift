import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class SettingsInteractionPerformanceTests: LocalizedTestCase {
    @MainActor
    func testMaximumPageCountValidationAndSavingPerformance() throws {
        let domain = "MacMaxxing.Performance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = SettingsStore(defaults: defaults)
        let pages = Self.pages()
        var samples: [Double] = []
        for index in 0..<30 {
            let page = pages[index % pages.count]
            let start = Date()
            let settings = AppSettings.sanitized(
                refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
                visibleWidgets: page.visibleWidgets, widgetSizes: page.widgetSizes,
                widgetPlacements: page.widgetPlacements, canvasSize: page.canvasSize,
                dashboardPages: pages, activeDashboardPageID: page.id
            )
            store.save(settings)
            samples.append(Date().timeIntervalSince(start))
            XCTAssertEqual(settings.dashboardPages.count, AppSettings.maximumDashboardPageCount)
            XCTAssertEqual(settings.activeDashboardPageID, page.id)
        }
        report("8-page validation + save", samples: samples, budget: 0.1)
        XCTAssertEqual(store.load().dashboardPages.count, pages.count)
    }

    @MainActor
    func testLibraryRenderingPerformanceAtActualWindowSize() throws {
        var samples: [Double] = []
        for _ in 0..<8 {
            try autoreleasepool {
                let start = Date()
                let view = IslandWidgetEditorPopup(
                    settings: .default, onClose: {}, targetSlot: nil, packages: []
                )
                try draw(view, size: NSSize(width: 880, height: 620))
                samples.append(Date().timeIntervalSince(start))
            }
        }
        // Includes cold SwiftUI/font/chart setup and bitmap generation in debug.
        report("library cold host + layout + bitmap", samples: samples, budget: 1.0)
    }

    @MainActor
    func testPageSettingsRenderingPerformanceAtActualWindowSize() throws {
        var samples: [Double] = []
        let pages = Self.pages()
        for page in pages {
            try autoreleasepool {
                let settings = AppSettings.sanitized(
                    refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
                    visibleWidgets: page.visibleWidgets, widgetSizes: page.widgetSizes,
                    widgetPlacements: page.widgetPlacements, canvasSize: page.canvasSize,
                    dashboardPages: pages, activeDashboardPageID: page.id
                )
                let start = Date()
                let view = SettingsPanelView(
                    settings: settings, updateState: .idle, permissions: [], logPath: "",
                    onPreview: { _ in }, onSave: { _ in }, onClose: {},
                    onCheckForUpdates: {}, onOpenUpdate: {}, onRequestPermissions: {},
                    onRevealLogs: {}, initialSection: .panel
                )
                try draw(view, size: SettingsWindowLayout.defaultSize)
                samples.append(Date().timeIntervalSince(start))
            }
        }
        report("page settings cold host + layout + bitmap", samples: samples, budget: 1.0)
    }

    @MainActor
    private func draw<V: View>(_ view: V, size: NSSize) throws {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        XCTAssertGreaterThan(image.pixelsWide, 0)
    }

    private func report(_ name: String, samples: [Double], budget: Double) {
        let sorted = samples.sorted()
        let p95 = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        print("PERFORMANCE \(name): n=\(samples.count), p50=\(sorted[sorted.count / 2] * 1000)ms, p95=\(p95 * 1000)ms, max=\(sorted.last! * 1000)ms")
        XCTAssertLessThan(p95, budget, name)
    }

    private static func pages() -> [DashboardPage] {
        (0..<AppSettings.maximumDashboardPageCount).map { index in
            DashboardPage(name: "Performance \(index)",
                visibleWidgets: index.isMultiple(of: 2) ? AppSettings.defaultVisibleWidgets : [],
                widgetSizes: index.isMultiple(of: 2) ? AppSettings.defaultWidgetSizes : [:],
                widgetPlacements: index.isMultiple(of: 2) ? AppSettings.defaultWidgetPlacements : [:],
                canvasSize: .default)
        }
    }
}
