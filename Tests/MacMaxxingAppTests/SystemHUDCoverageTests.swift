import AppKit
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class SystemHUDCoverageTests: LocalizedTestCase {
    // MARK: Caps Lock

    func testCapsLockDetectorEmitsTransitionsOnly() {
        var detector = CapsLockTransitionDetector(initiallyOn: false)
        XCTAssertNil(detector.ingest(flags: [], at: 1))                 // initial state: no event
        XCTAssertNil(detector.ingest(flags: [.shift], at: 2))           // unrelated modifier
        XCTAssertEqual(detector.ingest(flags: [.capsLock], at: 3), true)
        XCTAssertNil(detector.ingest(flags: [.capsLock, .shift], at: 4)) // still on
        XCTAssertEqual(detector.ingest(flags: [], at: 5), false)
    }

    func testCapsLockDetectorStartingOnIsSilent() {
        var detector = CapsLockTransitionDetector(initiallyOn: true)
        XCTAssertNil(detector.ingest(flags: [.capsLock], at: 1))
        XCTAssertEqual(detector.ingest(flags: [], at: 2), false)
    }

    func testCapsLockDetectorDebouncesFlutter() {
        var detector = CapsLockTransitionDetector(initiallyOn: false, minimumInterval: 0.1)
        XCTAssertEqual(detector.ingest(flags: [.capsLock], at: 10), true)
        XCTAssertNil(detector.ingest(flags: [], at: 10.02))             // bounce inside the window
        XCTAssertNil(detector.ingest(flags: [], at: 10.5))              // already off: no repeat
        XCTAssertEqual(detector.ingest(flags: [.capsLock], at: 11), true)
    }

    // MARK: Focus

    func testFocusDetectorDoesNothingWhenUnreadableAtStart() {
        var detector = FocusChangeDetector(initial: nil)
        XCTAssertFalse(detector.isPollable)
        XCTAssertNil(detector.ingest(FocusStatus(isActive: true, name: "Çalışma")))
    }

    func testFocusDetectorReportsChanges() {
        var detector = FocusChangeDetector(initial: FocusStatus(isActive: true, name: "A"))
        XCTAssertTrue(detector.isPollable)
        XCTAssertNil(detector.ingest(FocusStatus(isActive: true, name: "A")))
        XCTAssertNil(detector.ingest(nil))
        XCTAssertEqual(detector.ingest(FocusStatus(isActive: true, name: "B")), FocusStatus(isActive: true, name: "B"))
        XCTAssertEqual(detector.ingest(FocusStatus(isActive: false, name: "B")), FocusStatus(isActive: false))
        XCTAssertNil(detector.ingest(FocusStatus(isActive: false)))
        XCTAssertEqual(detector.ingest(FocusStatus(isActive: true)), FocusStatus(isActive: true))
    }

    // MARK: Content mapping

    func testTextStatesMapToContent() {
        let on = SystemHUDState.capsLock(isOn: true)
        XCTAssertEqual(on.symbolName, "capslock.fill")
        XCTAssertEqual(on.title, "Caps Lock açık")
        XCTAssertFalse(on.hasLevel)
        XCTAssertEqual(SystemHUDState.capsLock(isOn: false).symbolName, "capslock")
        XCTAssertEqual(SystemHUDState.capsLock(isOn: false).title, "Caps Lock kapalı")
        XCTAssertEqual(SystemHUDState.focus(isActive: true, name: " Çalışma ").title, "Odak: Çalışma")
        XCTAssertEqual(SystemHUDState.focus(isActive: true, name: nil).title, "Odak açık")
        XCTAssertEqual(SystemHUDState.focus(isActive: false, name: "Çalışma").title, "Odak kapalı")
        XCTAssertEqual(SystemHUDState.focus(isActive: true, name: "x").symbolName, "moon.fill")
        XCTAssertEqual(SystemHUDState.focus(isActive: false, name: nil).symbolName, "moon")
        XCTAssertTrue(SystemHUDState(kind: .volume, level: 0.5).hasLevel)
        XCTAssertNil(SystemHUDState(kind: .volume, level: 0.5).title)
    }

    // MARK: Layout

    func testSlimAndTextLayoutSizes() {
        let notch = CGSize(width: 180, height: 32)
        let level = SystemHUDState(kind: .volume, level: 0.5)
        let text = SystemHUDState.capsLock(isOn: true)
        XCTAssertEqual(SystemHUDLayout.panelSize(for: level, style: .full, notch: notch),
                       SystemHUDLayout.notchSize(notchWidth: 180, notchHeight: 32))
        XCTAssertEqual(SystemHUDLayout.panelSize(for: level, style: .full, notch: nil), SystemHUDLayout.noNotchSize)
        XCTAssertEqual(SystemHUDLayout.panelSize(for: level, style: .slim, notch: notch),
                       CGSize(width: 204, height: SystemHUDLayout.slimStripHeight))
        XCTAssertEqual(SystemHUDLayout.panelSize(for: level, style: .slim, notch: nil),
                       CGSize(width: SystemHUDLayout.slimMinWidth, height: SystemHUDLayout.slimStripHeight))
        XCTAssertEqual(SystemHUDLayout.panelSize(for: text, style: .slim, notch: notch),
                       CGSize(width: SystemHUDLayout.chipWidth, height: SystemHUDLayout.chipHeight))
        XCTAssertEqual(SystemHUDLayout.panelSize(for: text, style: .slim, notch: nil).height, SystemHUDLayout.chipHeight)
        XCTAssertEqual(SystemHUDLayout.panelSize(for: text, style: .full, notch: nil), SystemHUDLayout.noNotchTextSize)
        XCTAssertEqual(SystemHUDLayout.panelSize(for: text, style: .full, notch: notch).height,
                       SystemHUDLayout.notchSize(notchWidth: 180, notchHeight: 32).height)
        let wideNotch = CGSize(width: 400, height: 32)
        XCTAssertGreaterThanOrEqual(SystemHUDLayout.panelSize(for: text, style: .slim, notch: wideNotch).width, 424)
        XCTAssertTrue(SystemHUDLayout.hugsNotchBottom(style: .slim, hasNotch: true))
        XCTAssertFalse(SystemHUDLayout.hugsNotchBottom(style: .full, hasNotch: true))
        XCTAssertFalse(SystemHUDLayout.hugsNotchBottom(style: .slim, hasNotch: false))
    }

    // MARK: Preferences

    func testPreferencesDefaultsAndRoundTrip() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "SystemHUDCoverageTests.\(UUID().uuidString)"))
        let preferences = SystemHUDPreferences(defaults: defaults)
        XCTAssertTrue(preferences.capsLock)
        XCTAssertTrue(preferences.focus)
        XCTAssertTrue(preferences.keyboardBacklight)
        XCTAssertEqual(preferences.style, .full)
        preferences.capsLock = false
        preferences.focus = false
        preferences.keyboardBacklight = false
        preferences.style = .slim
        let reread = SystemHUDPreferences(defaults: defaults)
        XCTAssertFalse(reread.capsLock)
        XCTAssertFalse(reread.focus)
        XCTAssertFalse(reread.keyboardBacklight)
        XCTAssertEqual(reread.style, .slim)
        XCTAssertEqual(defaults.string(forKey: "systemHUD.style"), "slim")
        defaults.set("bogus", forKey: "systemHUD.style")
        XCTAssertEqual(reread.style, .full)
        reread.resetToDefaults()
        XCTAssertTrue(reread.capsLock)
        XCTAssertEqual(reread.style, .full)
    }

    // MARK: Rendering

    @MainActor
    func testFullAndSlimHUDRenderWithoutOverflow() throws {
        let states: [SystemHUDState] = [
            SystemHUDState(kind: .volume, level: 0.5),
            SystemHUDState(kind: .volume, level: 0.6, isMuted: true),
            SystemHUDState(kind: .brightness, level: 0.7),
            SystemHUDState(kind: .keyboardBacklight, level: 0.4),
            .capsLock(isOn: true),
            .capsLock(isOn: false),
            .focus(isActive: true, name: "Çok uzun bir odak adı: derin çalışma ve yaratıcı yazı zamanı"),
            .focus(isActive: false, name: nil)
        ]
        for style in SystemHUDStyle.allCases {
            for notch in [CGSize(width: 180, height: 32), nil] as [CGSize?] {
                for state in states {
                    let size = SystemHUDLayout.panelSize(for: state, style: style, notch: notch)
                    let view = SystemHUDView(state: state, notchSize: notch, isPresented: true, style: style)
                    let bitmap = try renderTestBitmap(AnyView(view), size: NSSize(width: size.width, height: size.height), scale: 2)
                    XCTAssertEqual(bitmap.pixelsWide, Int(size.width * 2))
                    XCTAssertEqual(bitmap.pixelsHigh, Int(size.height * 2))
                    // The body is opaque near the top center.
                    let probe = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: 3))
                    XCTAssertGreaterThan(probe.alphaComponent, 0.5, "\(state) \(style) notch=\(notch != nil)")
                    // Content must not touch the left/right edges at mid height (no bright pixels there).
                    for x in [1, bitmap.pixelsWide - 2] {
                        let edge = try XCTUnwrap(bitmap.colorAt(x: x, y: bitmap.pixelsHigh / 2))
                        let bright = edge.alphaComponent > 0.5 && edge.brightnessComponent > 0.5
                        XCTAssertFalse(bright, "content touches the edge: \(state) \(style) notch=\(notch != nil)")
                    }
                    if let dir = ProcessInfo.processInfo.environment["MACMAXXING_HUD_PREVIEW_DIR"] {
                        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                            .write(to: URL(fileURLWithPath: dir).appendingPathComponent("hud2-\(style)-\(state.kind)-\(state.percent)-\(state.isOn)-\(notch != nil).png"))
                    }
                }
            }
        }
    }
}
