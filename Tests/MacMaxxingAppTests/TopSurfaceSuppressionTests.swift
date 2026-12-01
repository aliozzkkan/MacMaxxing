import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class TopSurfaceSuppressionTests: LocalizedTestCase {
    @MainActor
    private func makeCapsule() -> PersistentMediaPlayerController {
        PersistentMediaPlayerController(
            placement: PanelPlacementResolver.placement(for: ScreenProfileProvider.profile(for: NSScreen.main)),
            onTogglePlayback: {}, onSeekBy: { _ in }, onSeekTo: { _ in },
            onPrevious: {}, onNext: {}, onToggleShuffle: {}, onToggleRepeat: {},
            onOpenDashboard: { _ in }
        )
    }

    @MainActor
    func testCapsuleSuppressionHidesBlocksClicksAndSurvivesShow() throws {
        guard let screen = NSScreen.main else { throw XCTSkip("A screen is required") }
        let capsule = makeCapsule()
        defer { capsule.hide() }
        capsule.show(on: screen)
        XCTAssertTrue(capsule.panelWindow.isVisible)
        capsule.setSuppressed(true, animated: false)
        XCTAssertEqual(capsule.panelWindow.alphaValue, 0, accuracy: 0.001)
        XCTAssertTrue(capsule.panelWindow.ignoresMouseEvents)
        capsule.show(on: screen)
        XCTAssertEqual(capsule.panelWindow.alphaValue, 0, accuracy: 0.001)
        XCTAssertTrue(capsule.panelWindow.ignoresMouseEvents)
        capsule.setSuppressed(false, animated: false)
        XCTAssertEqual(capsule.panelWindow.alphaValue, 1, accuracy: 0.001)
        XCTAssertFalse(capsule.panelWindow.ignoresMouseEvents)
        XCTAssertTrue(capsule.panelWindow.isVisible)
    }

    @MainActor
    func testShowWhileSuppressedDoesNotOrderFrontUntilUnsuppressed() throws {
        guard let screen = NSScreen.main else { throw XCTSkip("A screen is required") }
        let capsule = makeCapsule()
        defer { capsule.hide() }
        capsule.setSuppressed(true, animated: false)
        capsule.show(on: screen)
        XCTAssertFalse(capsule.panelWindow.isVisible)
        capsule.setSuppressed(false, animated: false)
        XCTAssertTrue(capsule.panelWindow.isVisible)
        XCTAssertEqual(capsule.panelWindow.alphaValue, 1, accuracy: 0.001)
    }

    @MainActor
    func testHideStillWorksWhileSuppressed() throws {
        guard let screen = NSScreen.main else { throw XCTSkip("A screen is required") }
        let capsule = makeCapsule()
        capsule.show(on: screen)
        capsule.setSuppressed(true, animated: false)
        capsule.hide()
        XCTAssertFalse(capsule.panelWindow.isVisible)
        capsule.setSuppressed(false, animated: false)
        XCTAssertFalse(capsule.panelWindow.isVisible)
    }

    @MainActor
    func testHandleSuppressionHidesAndBlocksClicks() throws {
        guard let screen = NSScreen.main else { throw XCTSkip("A screen is required") }
        let handle = TopBarHandleController(
            placement: PanelPlacementResolver.placement(for: ScreenProfileProvider.profile(for: screen)),
            onToggle: { _ in }, onMenuAction: { _, _ in }
        )
        defer { handle.hide() }
        handle.show(on: screen)
        handle.setSuppressed(true, animated: false)
        XCTAssertEqual(handle.panelWindow.alphaValue, 0, accuracy: 0.001)
        XCTAssertTrue(handle.panelWindow.ignoresMouseEvents)
        handle.show(on: screen)
        XCTAssertEqual(handle.panelWindow.alphaValue, 0, accuracy: 0.001)
        handle.setSuppressed(false, animated: false)
        XCTAssertEqual(handle.panelWindow.alphaValue, 1, accuracy: 0.001)
        XCTAssertFalse(handle.panelWindow.ignoresMouseEvents)
    }

    @MainActor
    func testDashboardCallbacksAndReopenDuringCloseDoesNotFireDidHide() async throws {
        guard let screen = NSScreen.main else { throw XCTSkip("A screen is required") }
        let controller = NotchPanelWindowController()
        defer { controller.windowForChildPanels.orderOut(nil) }
        var willShow = 0
        var didHide = 0
        controller.onWillShow = { willShow += 1 }
        controller.onDidHide = { didHide += 1 }
        controller.show(on: screen)
        XCTAssertEqual(willShow, 1)
        try await Task.sleep(for: .milliseconds(550))
        // Reopen in the same run loop turn so the close animation is guaranteed to be in flight,
        // independent of how slow the test machine is.
        controller.hide()
        controller.show(on: screen)
        XCTAssertEqual(willShow, 2)
        try await Task.sleep(for: .milliseconds(700))
        XCTAssertEqual(didHide, 0, "A reopened dashboard must not report the stale close")
        controller.hide()
        let deadline = Date().addingTimeInterval(5)
        while didHide == 0, Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(didHide, 1)
    }
}
