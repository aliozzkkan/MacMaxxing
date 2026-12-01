@testable import MacMaxxingApp
import AppKit
import SwiftUI
import XCTest

final class PointerSafeContentRefreshTests: LocalizedTestCase {
    @MainActor
    func testButtonReceivesMouseUpWhileMetricsRefreshIsDeferred() async throws {
        _ = NSApplication.shared
        let refresh = PointerSafeContentRefresh()
        var pointerIsPressed = false
        var clicks = 0
        var replacements = 0
        let view = AnyView(Button("Detail") { clicks += 1 }.buttonStyle(.plain).frame(width: 200, height: 100))
        let host = NSHostingController(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        host.view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))

        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 100, y: 50),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        }
        pointerIsPressed = true
        window.sendEvent(try event(.leftMouseDown))
        refresh.request(shouldDefer: { pointerIsPressed }) {
            replacements += 1
            host.rootView = view
        }
        XCTAssertEqual(replacements, 0)
        try await Task.sleep(for: .milliseconds(60))
        window.sendEvent(try event(.leftMouseUp))
        pointerIsPressed = false
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(clicks, 1)
        XCTAssertEqual(replacements, 1)
    }
    @MainActor
    func testHeldPointerKeepsHostingContentAndAppliesLatestRefreshAfterRelease() async throws {
        let refresh = PointerSafeContentRefresh()
        var pointerIsPressed = true
        var renderedValues: [Int] = []
        let applied = expectation(description: "Latest content appears after pointer release")

        refresh.request(shouldDefer: { pointerIsPressed }) { renderedValues.append(1) }
        refresh.request(shouldDefer: { pointerIsPressed }) {
            renderedValues.append(2)
            applied.fulfill()
        }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertTrue(renderedValues.isEmpty, "A metrics refresh must not replace a pressed button")

        pointerIsPressed = false
        await fulfillment(of: [applied], timeout: 1)
        XCTAssertEqual(renderedValues, [2], "Intermediate refreshes coalesce without losing the latest state")
    }

    @MainActor
    func testImmediateRefreshCancelsOlderDeferredWork() async throws {
        let refresh = PointerSafeContentRefresh()
        var pointerIsPressed = true
        var renderedValues: [Int] = []
        refresh.request(shouldDefer: { pointerIsPressed }) { renderedValues.append(1) }

        pointerIsPressed = false
        refresh.request(shouldDefer: { pointerIsPressed }) { renderedValues.append(2) }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(renderedValues, [2], "An older waiting task must not replace a newer immediate refresh")
    }
}
