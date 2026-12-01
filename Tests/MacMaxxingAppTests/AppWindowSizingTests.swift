import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

final class AppWindowSizingTests: LocalizedTestCase {
    private let sizing = AppWindowSizing(
        defaultSize: NSSize(width: 800, height: 640),
        minimumSize: NSSize(width: 700, height: 560),
        maximumSize: NSSize(width: 1_000, height: 800)
    )

    @MainActor
    func testInitialFrameFitsEveryScreenSize() {
        let screens: [NSRect] = [
            NSRect(x: 0, y: 0, width: 800, height: 500),
            NSRect(x: 0, y: 25, width: 1024, height: 577),
            NSRect(x: 0, y: 25, width: 1280, height: 735),
            NSRect(x: 0, y: 63, width: 1710, height: 1010),
            NSRect(x: 1920, y: -300, width: 3840, height: 2100),
        ]
        let windows = [
            sizing, OnboardingWindowLayout.sizing, SettingsWindowLayout.sizing, WidgetLibraryWindowController.sizing,
            WidgetDeveloperWindowController.sizing, TeleprompterWindowController.editorSizing, MirrorWindowController.sizing,
        ]
        for window in windows {
            for screen in screens {
                let frame = window.initialFrame(in: screen)
                XCTAssertTrue(screen.contains(frame), "\(frame) outside \(screen)")
                XCTAssertEqual(frame.midX, screen.midX, accuracy: 1)
                XCTAssertEqual(frame.midY, screen.midY, accuracy: 1)
                let minimum = window.minimumSize(for: screen)
                XCTAssertLessThanOrEqual(minimum.width, frame.width)
                XCTAssertLessThanOrEqual(minimum.height, frame.height)
            }
        }
    }

    func testRoomyScreensKeepTheDesignedSizeAndShortOnesTakeTheWindowDown() {
        XCTAssertEqual(sizing.initialSize(for: NSRect(x: 0, y: 0, width: 3840, height: 2100)), sizing.defaultSize)
        let short = sizing.initialSize(for: NSRect(x: 0, y: 25, width: 1024, height: 577))
        XCTAssertEqual(short.height, 577 - AppWindowSizing.screenMargin * 2)
        XCTAssertEqual(short.width, 800)
    }

    func testClampingFollowsTheWindowsCurrentScreen() {
        let roomy = NSRect(x: 0, y: 0, width: 1710, height: 1010)
        let small = NSRect(x: 0, y: 0, width: 1024, height: 577)
        XCTAssertEqual(sizing.clamped(NSSize(width: 100, height: 100), on: roomy), NSSize(width: 700, height: 560))
        XCTAssertEqual(sizing.clamped(NSSize(width: 100, height: 100), on: small), NSSize(width: 700, height: 529))
        XCTAssertEqual(sizing.clamped(NSSize(width: 100, height: 100), on: nil), NSSize(width: 700, height: 560))
        XCTAssertEqual(sizing.clamped(NSSize(width: 5_000, height: 5_000), on: roomy), NSSize(width: 1_000, height: 800))
        XCTAssertEqual(sizing.clamped(NSSize(width: 750, height: 600), on: roomy), NSSize(width: 750, height: 600))
    }

    /// Checked after the run loop turns: that is when SwiftUI resized these
    /// windows and overwrote their own minimum sizes.
    @MainActor
    func testRealWindowsOpenAtTheirSizeAndKeepTheirLimitsAfterLayout() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("window-sizing-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = InMemoryTestDefaults()

        let settings = SettingsWindowController()
        let library = WidgetLibraryWindowController()
        let prompter = TeleprompterWindowController(defaults: defaults)
        let developer = WidgetDeveloperWindowController(logs: WidgetLogStore())
        developer.configure(
            store: WidgetPackageStore(rootURL: root.appendingPathComponent("Widgets", isDirectory: true), supportsCapability: { _ in true }, hostVersion: "1.2.0", log: { _ in }),
            host: PackageWidgetHost(registry: WidgetCapabilityRegistry(), permissions: WidgetPermissionStore(defaults: defaults), storage: PackageWidgetStorage(directory: root.appendingPathComponent("Storage", isDirectory: true)), languages: { ["tr"] }, scriptLog: { _, _ in })
        )

        let cases: [(String, AppWindowSizing, () -> Void)] = [
            ("settings", SettingsWindowLayout.sizing, {
                settings.show(settings: .default, updateState: .idle, permissions: [], logPath: "", onPreview: { _ in }, onSave: { _ in }, onCheckForUpdates: {}, onOpenUpdate: {}, onRequestPermissions: {}, onRevealLogs: {})
            }),
            ("library", WidgetLibraryWindowController.sizing, {
                library.show(settings: .default, onVisibilityChanged: { _, _ in }, onWidgetAdded: { _, _ in false })
            }),
            ("teleprompter", TeleprompterWindowController.editorSizing, { prompter.showEditor(on: screen) }),
            ("developer", WidgetDeveloperWindowController.sizing, { developer.show() }),
        ]
        for (name, sizing, show) in cases {
            let known = Set(NSApp.windows.map { ObjectIdentifier($0) })
            show()
            let window = try XCTUnwrap(NSApp.windows.first { !known.contains(ObjectIdentifier($0)) && $0.isVisible }, name)
            defer { window.close() }
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))

            XCTAssertEqual(window.frame.size, sizing.initialSize(for: screen.visibleFrame), name)
            XCTAssertTrue(screen.visibleFrame.contains(window.frame), "\(name): \(window.frame)")
            let delegate = try XCTUnwrap(window.delegate, name)
            XCTAssertEqual(delegate.windowWillResize?(window, to: NSSize(width: 100, height: 100)), sizing.minimumSize(for: screen.visibleFrame), name)
        }
    }

    /// AppKit pushes windows below the menu bar when they come on screen. The panel must stay
    /// behind it, otherwise a one-pixel seam appears next to the black strip on scaled displays.
    @MainActor
    func testNotchPanelStaysBehindTheMenuBarAfterComingOnScreen() throws {
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let wanted = NSRect(x: 100, y: screen.visibleFrame.maxY + 46 - 415, width: 1_000, height: 415)
        let panel = FloatingNotchPanel(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        panel.setFrame(wanted, display: true)
        panel.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(panel.frame, wanted)
    }

    @MainActor
    func testCameraStudioUsesTheSameLimitsWithoutOpeningTheCamera() throws {
        let controller = MirrorWindowController()
        let window = try XCTUnwrap(controller.window)
        let resized = controller.windowWillResize(window, to: NSSize(width: 100, height: 100))
        XCTAssertEqual(resized, MirrorWindowController.sizing.minimumSize(for: window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero))
    }

    @MainActor
    func testSwappingSwiftUIContentLeavesTheWindowFrameAlone() {
        let window = NSWindow(contentRect: NSRect(x: 40, y: 60, width: 500, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let frame = window.frame
        window.setSwiftUIContent(EmptyContentForSizingTest())
        XCTAssertEqual(window.frame, frame)
        window.setSwiftUIContent(EmptyContentForSizingTest())
        XCTAssertEqual(window.frame, frame)
    }
}


private struct EmptyContentForSizingTest: View {
    var body: some View { Color.clear.frame(width: 50, height: 50) }
}
