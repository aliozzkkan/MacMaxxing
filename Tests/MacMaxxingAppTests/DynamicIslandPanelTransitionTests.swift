import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class DynamicIslandPanelTransitionTests: LocalizedTestCase {
    func testCollapseKeepsTheScreenAnchorAtEveryDashboardSize() {
        for canvas in WidgetCanvasSize.allowed {
            let size = NotchPanelLayout.dashboardPanelSize(for: canvas)
            let connector = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: size.width)
            for connectorHeight in [0, connector.height] {
                let expanded = NSRect(x: -800, y: 320, width: size.width, height: size.height + connectorHeight)
                let collapsed = DynamicIslandPanelTransition.collapsedFrame(
                    from: expanded, connectorHeight: connectorHeight
                )
                XCTAssertEqual(collapsed.maxY, expanded.maxY, accuracy: 0.001)
                XCTAssertEqual(collapsed.midX, expanded.midX, accuracy: 0.001)
                XCTAssertLessThan(collapsed.width, expanded.width)
                XCTAssertLessThan(collapsed.height, expanded.height)
                XCTAssertGreaterThanOrEqual(collapsed.height, 24)
            }
        }
    }

    func testClosingEasingIsTheTimeReverseOfOpening() {
        for index in 0...3 {
            var opening: [Float] = [0, 0]
            var closing: [Float] = [0, 0]
            DynamicIslandPanelTransition.openingTiming.getControlPoint(at: 3 - index, values: &opening)
            DynamicIslandPanelTransition.closingTiming.getControlPoint(at: index, values: &closing)
            XCTAssertEqual(closing[0], 1 - opening[0], accuracy: 0.0001)
            XCTAssertEqual(closing[1], 1 - opening[1], accuracy: 0.0001)
        }
    }

    @MainActor
    func testClosingShrinksTheWindowToItsOpeningOrigin() async throws {
        guard let screen = NSScreen.main else { throw XCTSkip("A screen is required") }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            throw XCTSkip("The system has disabled movement animations")
        }
        let controller = NotchPanelWindowController()
        // The frame animation belongs to the classic look; Liquid Glass keeps the window at its
        // final size and morphs the shape instead.
        let current = AppSettings.default.dashboardAppearance
        controller.updateSettings(AppSettings.default.replacingDashboardAppearance(DashboardAppearance(
            backgroundColor: current.backgroundColor,
            widgetColor: current.widgetColor,
            buttonColor: current.buttonColor,
            borderColor: current.borderColor,
            usesDarkOverlay: current.usesDarkOverlay,
            notchConnectorStyle: current.notchConnectorStyle,
            notchConnectorWidthPercentage: current.notchConnectorWidthPercentage,
            liquidGlass: LiquidGlassAppearance(isEnabled: false),
            notchExtras: current.notchExtras
        )))
        let window = controller.windowForChildPanels
        defer { window.orderOut(nil) }
        controller.show(on: screen)
        try await Task.sleep(for: .milliseconds(550))
        let expandedFrame = window.frame
        let hasNotch = screen.safeAreaInsets.top > 0
        let menuBarHeight = max(Double(screen.safeAreaInsets.top), Double(screen.frame.maxY - screen.visibleFrame.maxY))
        let connectorHeight = hasNotch
            ? NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: expandedFrame.width, widthPercentage: 100, menuBarHeight: menuBarHeight).height : 0
        if hasNotch {
            // Panel menü çubuğunun arkasından ekranın tepesine ulaşır; altına itilmez.
            XCTAssertGreaterThanOrEqual(expandedFrame.maxY, screen.frame.maxY - 2, "\(expandedFrame) @ \(screen.frame)")
        }
        let expected = DynamicIslandPanelTransition.collapsedFrame(
            from: expandedFrame, connectorHeight: connectorHeight
        )
        controller.hide()
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertFalse(window.isVisible)
        XCTAssertEqual(window.frame.width, expected.width, accuracy: 1)
        XCTAssertEqual(window.frame.height, expected.height, accuracy: 1)
        XCTAssertEqual(window.frame.midX, expected.midX, accuracy: 1)
        XCTAssertEqual(window.frame.maxY, expected.maxY, accuracy: 1)
    }

    @MainActor
    func testReopeningDuringCloseIsNotHiddenByTheOldCompletion() async throws {
        guard let screen = NSScreen.main else { throw XCTSkip("A screen is required") }
        let controller = NotchPanelWindowController()
        let window = controller.windowForChildPanels
        defer { window.orderOut(nil) }
        controller.show(on: screen)
        try await Task.sleep(for: .milliseconds(550))
        let expandedFrame = window.frame
        controller.hide()
        try await Task.sleep(for: .milliseconds(100))
        controller.show(on: screen)
        try await Task.sleep(for: .milliseconds(550))
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.alphaValue, 1, accuracy: 0.001)
        XCTAssertEqual(window.frame.width, expandedFrame.width, accuracy: 1)
        XCTAssertEqual(window.frame.height, expandedFrame.height, accuracy: 1)
    }
}
