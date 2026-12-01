@testable import MacMaxxingApp
import AppKit
import SwiftUI
import XCTest

final class DashboardWidgetButtonEventTests: LocalizedTestCase {
    @MainActor
    func testShortClickReachesChildButtonWhenLongPressResizeIsEnabled() async throws {
        try await checkPointerInteraction(resizeEnabled: true, duration: .milliseconds(30), clicksExpected: 1, resizesExpected: 0)
    }

    @MainActor
    func testShortClickReachesChildButtonWhenLongPressResizeIsDisabled() async throws {
        try await checkPointerInteraction(resizeEnabled: false, duration: .milliseconds(30), clicksExpected: 1, resizesExpected: 0)
    }

    @MainActor
    func testLongPressOnPassiveCardSpaceStillStartsResize() async throws {
        try await checkPointerInteraction(resizeEnabled: true, duration: .milliseconds(550), clicksExpected: 0, resizesExpected: 1,
                                          position: NSPoint(x: 20, y: 20))
    }

    @MainActor
    private func checkPointerInteraction(resizeEnabled: Bool, duration: Duration, clicksExpected: Int, resizesExpected: Int,
                                         position: NSPoint = NSPoint(x: 100, y: 50)) async throws {
        _ = NSApplication.shared
        var clicks = 0
        var resizes = 0
        let host = NSHostingController(rootView:
            Button("Open widget details") { clicks += 1 }
                .buttonStyle(.plain)
                .frame(width: 200, height: 100)
                .contentShape(Rectangle())
                .modifier(IslandWidgetLongPressResizeModifier(isEnabled: resizeEnabled,
                    onRequested: { resizes += 1 }, onPressingChanged: { _ in }))
        )
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: position,
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            window.sendEvent(event)
            try await Task.sleep(for: type == .leftMouseDown ? duration : .milliseconds(30))
        }
        XCTAssertEqual(clicks, clicksExpected)
        XCTAssertEqual(resizes, resizesExpected)
    }
}
