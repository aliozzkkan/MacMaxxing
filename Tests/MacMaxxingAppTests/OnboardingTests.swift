import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class OnboardingTests: LocalizedTestCase {
    private static let headerAllowance: CGFloat = 64

    @MainActor
    func testEveryStepRendersWithoutClippingAtMinimumAndDefaultSizes() throws {
        _ = NSApplication.shared
        let sizes: [NSSize] = [.init(width: 620, height: 560), OnboardingWindowLayout.sizing.defaultSize]
        for step in OnboardingStep.allCases {
            for size in sizes {
                let view = OnboardingView(initialStep: step, initialSelections: OnboardingSelections(usesLiquidGlass: true, liveActivitiesEnabled: true, systemHUDEnabled: true))
                // Natural content height must fit inside the window below the shared header.
                let fitting = NSHostingView(rootView: view.frame(width: size.width))
                let needed = fitting.fittingSize.height
                XCTAssertLessThanOrEqual(needed, size.height - Self.headerAllowance, "\(step) needs \(needed) at \(size)")

                let shell = AppWindowShell(title: "MacMaxxing'e Hoş Geldin", symbol: "sparkles", onClose: {}) { view }
                let image = try renderTestBitmap(AnyView(shell), size: size)
                XCTAssertLessThan(image.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0.1, "Corners must be transparent")
                XCTAssertGreaterThan(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?.alphaComponent ?? 0, 0.8)
                // Footer sits at the bottom edge: its area must be painted, not cut off.
                XCTAssertGreaterThan(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh - 40)?.alphaComponent ?? 0, 0.8)
                if let output = ProcessInfo.processInfo.environment["MACMAXXING_WINDOW_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: output, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(image.representation(using: .png, properties: [:]))
                        .write(to: directory.appendingPathComponent("onboarding-\(step.rawValue)-\(Int(size.width)).png"))
                }
            }
        }
    }

    /// SwiftUI must not drive the window: left on, the flexible shell grew it
    /// past the height of the screen on first layout.
    @MainActor
    func testRealWindowKeepsItsSizeAndStaysOnScreenAfterLayout() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let controller = OnboardingWindowController(selections: OnboardingSelections())
        let window = try XCTUnwrap(controller.window)
        defer { window.close() }

        controller.place(on: screen)
        controller.showWindow(nil)
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertEqual(window.frame.size, OnboardingWindowLayout.sizing.initialSize(for: screen.visibleFrame))
        XCTAssertTrue(screen.visibleFrame.contains(window.frame), "\(window.frame) outside \(screen.visibleFrame)")
        XCTAssertTrue(window.styleMask.contains(.resizable))
        // Checked after layout: SwiftUI clears the window's own min/max sizes.
        let minimum = OnboardingWindowLayout.sizing.minimumSize(for: screen.visibleFrame)
        XCTAssertEqual(controller.windowWillResize(window, to: NSSize(width: 200, height: 150)), minimum)
        XCTAssertEqual(controller.windowWillResize(window, to: NSSize(width: 3000, height: 3000)), try XCTUnwrap(OnboardingWindowLayout.sizing.maximumSize))
        XCTAssertEqual(controller.windowWillResize(window, to: NSSize(width: 700, height: 500)), NSSize(width: 700, height: 500))
    }

    /// Below the natural height the step scrolls: the footer must stay in place.
    @MainActor
    func testEveryStepKeepsItsFooterAtTheMinimumSize() throws {
        _ = NSApplication.shared
        let size = OnboardingWindowLayout.sizing.minimumSize
        for step in OnboardingStep.allCases {
            let view = OnboardingView(initialStep: step, initialSelections: OnboardingSelections(usesLiquidGlass: true, liveActivitiesEnabled: true, systemHUDEnabled: true))
            let shell = AppWindowShell(title: "MacMaxxing'e Hoş Geldin", symbol: "sparkles", onClose: {}) { view }
            let image = try renderTestBitmap(AnyView(shell), size: size)
            XCTAssertEqual(CGFloat(image.pixelsWide) / size.width, CGFloat(image.pixelsHigh) / size.height, accuracy: 0.01, "\(step)")
            XCTAssertGreaterThan(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh - 40)?.alphaComponent ?? 0, 0.8, "\(step)")
            if let output = ProcessInfo.processInfo.environment["MACMAXXING_WINDOW_PREVIEW_DIR"] {
                let directory = URL(fileURLWithPath: output, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try XCTUnwrap(image.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent("onboarding-\(step.rawValue)-min.png"))
            }
        }
    }

    func testAppearanceSelectionProducesLiquidGlassSettings() {
        var selections = OnboardingSelections(settings: .default)
        // Liquid Glass is the default look of v2.0.
        XCTAssertTrue(selections.usesLiquidGlass)
        selections.material = .clear
        let applied = selections.applying(to: .default)
        XCTAssertTrue(applied.dashboardAppearance.liquidGlass.isEnabled)
        XCTAssertEqual(applied.dashboardAppearance.liquidGlass.material, .clear)
        // Untouched appearance and settings are preserved.
        XCTAssertEqual(applied.dashboardAppearance.widgetColor, AppSettings.default.dashboardAppearance.widgetColor)
        XCTAssertEqual(applied.refreshIntervalSeconds, AppSettings.default.refreshIntervalSeconds)
        XCTAssertEqual(applied.dashboardPages, AppSettings.default.dashboardPages)

        selections.usesLiquidGlass = false
        XCTAssertFalse(selections.applying(to: applied).dashboardAppearance.liquidGlass.isEnabled)
    }

    func testNotchFeatureSelectionProducesNotchExtras() {
        var selections = OnboardingSelections(settings: .default)
        XCTAssertTrue(selections.liveActivitiesEnabled)
        XCTAssertTrue(selections.systemHUDEnabled)
        selections.systemHUDEnabled = false
        let first = selections.applying(to: .default)
        XCTAssertTrue(first.dashboardAppearance.notchExtras.liveActivitiesEnabled)
        XCTAssertFalse(first.dashboardAppearance.notchExtras.systemHUDEnabled)
        XCTAssertEqual(first.dashboardAppearance.notchExtras.enabledLiveActivities, Set(LiveActivityKind.allCases))

        selections.systemHUDEnabled = true
        selections.liveActivitiesEnabled = false
        let second = selections.applying(to: first)
        XCTAssertFalse(second.dashboardAppearance.notchExtras.liveActivitiesEnabled)
        XCTAssertTrue(second.dashboardAppearance.notchExtras.systemHUDEnabled)
        XCTAssertEqual(OnboardingSelections(settings: second), selections)
    }

    /// The tour only owns four switches; every other glass and notch choice survives it.
    func testApplyingKeepsTheFieldsTheTourDoesNotOwn() {
        let current = AppSettings.default.dashboardAppearance
        let customized = AppSettings.default.replacingDashboardAppearance(DashboardAppearance(
            backgroundColor: current.backgroundColor,
            widgetColor: current.widgetColor,
            buttonColor: current.buttonColor,
            borderColor: current.borderColor,
            usesDarkOverlay: current.usesDarkOverlay,
            notchConnectorStyle: current.notchConnectorStyle,
            notchConnectorWidthPercentage: current.notchConnectorWidthPercentage,
            liquidGlass: LiquidGlassAppearance(usesIslandLayout: false, panelTheme: .light),
            notchExtras: NotchExtrasPreferences(
                enabledLiveActivities: [.media],
                floatingPlayerEnabled: true,
                lockScreenPlayerEnabled: true,
                audioReactiveWaveform: true
            )
        ))

        let applied = OnboardingSelections(settings: customized).applying(to: customized)

        XCTAssertEqual(applied.dashboardAppearance, customized.dashboardAppearance)
    }

    func testDefaultsTurnOnGlassLiveActivitiesAndTheHUDButNotTheIntrusivePlayers() {
        XCTAssertTrue(LiquidGlassAppearance.default.isEnabled)
        XCTAssertTrue(NotchExtrasPreferences.default.liveActivitiesEnabled)
        XCTAssertTrue(NotchExtrasPreferences.default.systemHUDEnabled)
        XCTAssertFalse(NotchExtrasPreferences.default.floatingPlayerEnabled)
        XCTAssertFalse(NotchExtrasPreferences.default.lockScreenPlayerEnabled)
    }

    /// A user who switched Liquid Glass or a notch extra off keeps that choice across launches.
    @MainActor
    func testAStoredOffChoiceWinsOverTheNewDefaults() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "OnboardingTests.storedOff.\(UUID().uuidString)"))
        XCTAssertTrue(SettingsStore(defaults: defaults).load().dashboardAppearance.liquidGlass.isEnabled)

        defaults.set(false, forKey: "liquidGlassEnabled")
        defaults.set(false, forKey: "liveActivitiesEnabled")
        defaults.set(false, forKey: "systemHUDEnabled")
        let loaded = SettingsStore(defaults: defaults).load().dashboardAppearance

        XCTAssertFalse(loaded.liquidGlass.isEnabled)
        XCTAssertFalse(loaded.notchExtras.liveActivitiesEnabled)
        XCTAssertFalse(loaded.notchExtras.systemHUDEnabled)
    }

    func testKindsAddedAfterTheFirstBetaStayOnForAnOldStoredSelection() {
        // The first 2.0 beta stored the enabled kinds; the user had switched charging off.
        let old = LiveActivityKind.enabledKinds(storedDisabled: nil, legacyStoredEnabled: ["media", "agents"])
        // `ambient` (Yan bilgiler) de sonradan eklendi; tür açık sayılır ama kendi anahtarı varsayılan kapalıdır.
        XCTAssertEqual(old, [.media, .agents, .downloads, .recording, .builds, .calls, .notifications, .ambient,
                             .clipboard, .privacy, .systemAlerts, .resourceHogs])

        let current = LiveActivityKind.enabledKinds(storedDisabled: ["downloads"], legacyStoredEnabled: ["media"])
        XCTAssertEqual(current, Set(LiveActivityKind.allCases).subtracting([.downloads]))

        XCTAssertNil(LiveActivityKind.enabledKinds(storedDisabled: nil, legacyStoredEnabled: nil))
    }
}
