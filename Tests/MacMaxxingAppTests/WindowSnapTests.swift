import Carbon
import XCTest
@testable import MacMaxxingApp

@MainActor
private final class RecordingRegistrar: HotkeyRegistrar {
    var onEvent: (@MainActor (UInt32, Bool) -> Void)?
    var registered: Set<UInt32> = []
    var registerCount = 0
    var refuse: (Hotkey) -> Bool = { _ in false }

    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool {
        if refuse(hotkey) { return false }
        registered.insert(numericID)
        registerCount += 1
        return true
    }

    func unregister(numericID: UInt32) { registered.remove(numericID) }
}

final class WindowSnapTests: LocalizedTestCase {
    private let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
    private let window = CGRect(x: 100, y: 100, width: 800, height: 600)

    private func frame(_ action: WindowSnapAction, gap: CGFloat = 0, step: Int = 0, in rect: CGRect? = nil) -> CGRect {
        action.frame(in: rect ?? visible, current: window, gap: gap, cycleStep: step)
    }

    func testFramesWithoutGap() {
        XCTAssertEqual(frame(.leftHalf), CGRect(x: 0, y: 0, width: 756, height: 944))
        XCTAssertEqual(frame(.rightHalf), CGRect(x: 756, y: 0, width: 756, height: 944))
        XCTAssertEqual(frame(.topHalf), CGRect(x: 0, y: 472, width: 1512, height: 472))
        XCTAssertEqual(frame(.bottomHalf), CGRect(x: 0, y: 0, width: 1512, height: 472))
        XCTAssertEqual(frame(.topLeftQuarter), CGRect(x: 0, y: 472, width: 756, height: 472))
        XCTAssertEqual(frame(.topRightQuarter), CGRect(x: 756, y: 472, width: 756, height: 472))
        XCTAssertEqual(frame(.bottomLeftQuarter), CGRect(x: 0, y: 0, width: 756, height: 472))
        XCTAssertEqual(frame(.bottomRightQuarter), CGRect(x: 756, y: 0, width: 756, height: 472))
        XCTAssertEqual(frame(.leftThird), CGRect(x: 0, y: 0, width: 504, height: 944))
        XCTAssertEqual(frame(.centerThird), CGRect(x: 504, y: 0, width: 504, height: 944))
        XCTAssertEqual(frame(.rightThird), CGRect(x: 1008, y: 0, width: 504, height: 944))
        XCTAssertEqual(frame(.leftTwoThirds), CGRect(x: 0, y: 0, width: 1008, height: 944))
        XCTAssertEqual(frame(.rightTwoThirds), CGRect(x: 504, y: 0, width: 1008, height: 944))
        XCTAssertEqual(frame(.maximize), visible)
        XCTAssertEqual(frame(.center), CGRect(x: 356, y: 172, width: 800, height: 600))
    }

    func testFramesWithGap() {
        XCTAssertEqual(frame(.maximize, gap: 8), CGRect(x: 8, y: 8, width: 1496, height: 928))
        XCTAssertEqual(frame(.leftHalf, gap: 8), CGRect(x: 8, y: 8, width: 744, height: 928))
        XCTAssertEqual(frame(.rightHalf, gap: 8), CGRect(x: 760, y: 8, width: 744, height: 928))
        XCTAssertEqual(frame(.topLeftQuarter, gap: 8), CGRect(x: 8, y: 476, width: 744, height: 460))
        XCTAssertEqual(frame(.bottomRightQuarter, gap: 8), CGRect(x: 760, y: 8, width: 744, height: 460))
        // Neighbouring tiles are exactly `gap` apart.
        let left = frame(.leftHalf, gap: 12)
        let right = frame(.rightHalf, gap: 12)
        XCTAssertEqual(right.minX - left.maxX, 12)
        let top = frame(.topHalf, gap: 4)
        let bottom = frame(.bottomHalf, gap: 4)
        XCTAssertEqual(top.minY - bottom.maxY, 4)
        // Center ignores the gap.
        XCTAssertEqual(frame(.center, gap: 12), frame(.center))
    }

    func testCenterShrinksOversizedWindow() {
        let big = CGRect(x: 0, y: 0, width: 3000, height: 2000)
        let result = WindowSnapAction.center.frame(in: visible, current: big)
        XCTAssertEqual(result.size, visible.size)
    }

    func testRepeatedHalfCyclesWidths() {
        XCTAssertEqual(frame(.leftHalf, step: 0).width, 756)
        XCTAssertEqual(frame(.leftHalf, step: 1).width, 1008)
        XCTAssertEqual(frame(.leftHalf, step: 2).width, 504)
        XCTAssertEqual(frame(.leftHalf, step: 3).width, 756)
        let right = frame(.rightHalf, step: 1)
        XCTAssertEqual(right, CGRect(x: 504, y: 0, width: 1008, height: 944))
        XCTAssertEqual(frame(.rightHalf, step: 2), CGRect(x: 1008, y: 0, width: 504, height: 944))
        XCTAssertEqual(frame(.topHalf, step: 1).height, (944.0 * 2 / 3).rounded())
        XCTAssertEqual(frame(.bottomHalf, step: 2).height, (944.0 / 3).rounded())
        // Non-half actions ignore the step.
        XCTAssertEqual(frame(.leftThird, step: 1), frame(.leftThird, step: 0))
    }

    func testCoordinateConversionWithSecondaryDisplays() {
        let primaryHeight: CGFloat = 982
        // Secondary display above the primary: AppKit y beyond the primary height, negative in AX.
        let above = CGRect(x: 0, y: 982, width: 1920, height: 1080)
        let aboveAX = WindowSnapGeometry.flip(above, primaryHeight: primaryHeight)
        XCTAssertEqual(aboveAX, CGRect(x: 0, y: -1080, width: 1920, height: 1080))
        XCTAssertEqual(WindowSnapGeometry.flip(aboveAX, primaryHeight: primaryHeight), above)
        // Secondary display to the left, bottom-aligned.
        let left = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let leftAX = WindowSnapGeometry.flip(left, primaryHeight: primaryHeight)
        XCTAssertEqual(leftAX, CGRect(x: -1920, y: -98, width: 1920, height: 1080))
        // Primary display itself maps to the origin.
        let primary = CGRect(x: 0, y: 0, width: 1512, height: 982)
        XCTAssertEqual(WindowSnapGeometry.flip(primary, primaryHeight: primaryHeight).origin, .zero)
        XCTAssertEqual(WindowSnapGeometry.flip(CGPoint(x: 10, y: 982), primaryHeight: primaryHeight), CGPoint(x: 10, y: 0))
    }

    func testBestDisplayAndRelocation() {
        let frames = [CGRect(x: 0, y: 0, width: 1512, height: 944),
                      CGRect(x: 0, y: 982, width: 1920, height: 1040),
                      CGRect(x: -1920, y: 0, width: 1920, height: 1080)]
        XCTAssertEqual(WindowSnapGeometry.bestFrameIndex(for: CGRect(x: 100, y: 100, width: 400, height: 300), in: frames), 0)
        XCTAssertEqual(WindowSnapGeometry.bestFrameIndex(for: CGRect(x: 100, y: 1100, width: 400, height: 300), in: frames), 1)
        XCTAssertEqual(WindowSnapGeometry.bestFrameIndex(for: CGRect(x: -500, y: 100, width: 400, height: 300), in: frames), 2)
        // Order is left to right: left display, primary, then the display above (same x as primary, higher).
        XCTAssertEqual(WindowSnapGeometry.displayOrder(frames), [2, 1, 0])
        XCTAssertEqual(WindowSnapGeometry.adjacentDisplay(from: 0, offset: 1, frames: frames), 2)
        XCTAssertEqual(WindowSnapGeometry.adjacentDisplay(from: 2, offset: -1, frames: frames), 0)
        let moved = WindowSnapGeometry.relocate(CGRect(x: 0, y: 0, width: 500, height: 400), from: frames[0], to: frames[1])
        XCTAssertEqual(moved.origin, CGPoint(x: 0, y: 982))
        let shrunk = WindowSnapGeometry.relocate(CGRect(x: 0, y: 0, width: 1500, height: 900), from: frames[1], to: CGRect(x: 0, y: 0, width: 1000, height: 600))
        XCTAssertEqual(shrunk.size, CGSize(width: 1000, height: 600))
    }

    func testEdgeAndCornerZones() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        func zone(_ x: CGFloat, _ y: CGFloat) -> WindowSnapAction? {
            WindowSnapZones.action(pointer: CGPoint(x: x, y: y), screenFrame: screen)
        }
        XCTAssertEqual(zone(0, 500), .leftHalf)
        XCTAssertEqual(zone(1512, 500), .rightHalf)
        XCTAssertEqual(zone(700, 982), .maximize)
        XCTAssertNil(zone(700, 0))
        XCTAssertNil(zone(700, 500))
        XCTAssertNil(zone(30, 500))
        XCTAssertEqual(zone(0, 982), .topLeftQuarter)
        XCTAssertEqual(zone(1512, 982), .topRightQuarter)
        XCTAssertEqual(zone(0, 0), .bottomLeftQuarter)
        XCTAssertEqual(zone(1512, 0), .bottomRightQuarter)
        XCTAssertEqual(zone(40, 982), .topLeftQuarter)
        XCTAssertEqual(zone(0, 930), .topLeftQuarter)
        XCTAssertEqual(zone(100, 0), nil)
        XCTAssertNil(WindowSnapZones.action(pointer: CGPoint(x: -300, y: 500), screenFrame: screen))
        // Works on a secondary display with a non-zero origin.
        let second = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(WindowSnapZones.action(pointer: CGPoint(x: -1920, y: 600), screenFrame: second), .leftHalf)
    }

    func testDefaultHotkeysAreUniqueAndComplete() {
        let defaults = WindowSnapHotkeys.defaults
        XCTAssertEqual(Set(defaults.keys), Set(WindowSnapAction.allCases))
        let signatures = Set(defaults.values.map { "\($0.keyCode)-\($0.modifiers)" })
        XCTAssertEqual(signatures.count, defaults.count)
        XCTAssertTrue(defaults.values.allSatisfy(\.hasRequiredModifier))
        XCTAssertEqual(defaults[.leftHalf]?.displayString, "⌃⌥←")
        XCTAssertEqual(defaults[.nextDisplay]?.displayString, "⌃⌥⌘→")
        XCTAssertEqual(defaults[.restore]?.displayString, "⌃⌥⌫")
    }

    func testEveryActionHasTitleAndSymbol() {
        for action in WindowSnapAction.allCases {
            XCTAssertFalse(action.title.isEmpty)
            XCTAssertFalse(action.symbol.isEmpty)
        }
        XCTAssertEqual(WindowSnapAction.leftHalf.title, "Pencereyi sola yasla")
    }

    @MainActor
    func testFeatureRegistersAndUnregistersAllHotkeys() {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let registrar = RecordingRegistrar()
        var context = FeatureContext.testing(defaults: defaults)
        context.hotkeys = GlobalHotkeyCenter(registrar: registrar)
        let feature = WindowSnapFeature()
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.requirements, [.accessibility])

        feature.start(context: context)
        XCTAssertEqual(registrar.registered.count, WindowSnapAction.allCases.count)
        XCTAssertEqual(feature.paletteCommands().count, WindowSnapAction.allCases.count)
        XCTAssertEqual(feature.paletteCommands().first { $0.id == "window-snap.leftHalf" }?.subtitle, "⌃⌥←")
        XCTAssertNotNil(feature.settingsContent())

        feature.stop()
        XCTAssertTrue(registrar.registered.isEmpty)
        for action in WindowSnapAction.allCases {
            XCTAssertNil(context.hotkeys.hotkey(for: WindowSnapFeature.hotkeyID(action)))
        }
    }

    @MainActor
    func testCustomAndClearedHotkeysAndRefusedRegistration() {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let store = FeatureDefaults(featureID: "window-snap", defaults: defaults)
        store.setValue(StoredHotkey(hotkey: Hotkey(keyCode: UInt32(kVK_ANSI_Q), modifiers: UInt32(controlKey))), for: "hotkey.leftHalf")
        let registrar = RecordingRegistrar()
        let taken = WindowSnapHotkeys.defaults[.maximize]!
        registrar.refuse = { $0 == taken }
        var context = FeatureContext.testing(defaults: defaults)
        context.hotkeys = GlobalHotkeyCenter(registrar: registrar)
        let feature = WindowSnapFeature()
        feature.start(context: context)
        defer { feature.stop() }

        XCTAssertEqual(context.hotkeys.hotkey(for: WindowSnapFeature.hotkeyID(.leftHalf))?.keyCode, UInt32(kVK_ANSI_Q))
        XCTAssertNil(context.hotkeys.hotkey(for: WindowSnapFeature.hotkeyID(.maximize)))
        XCTAssertEqual(registrar.registered.count, WindowSnapAction.allCases.count - 1)

        let model = WindowSnapSettingsModel(store: store)
        model.setHotkey(nil, for: .center)
        XCTAssertNil(model.hotkeys[.center])
        model.resetHotkeys()
        XCTAssertEqual(model.hotkeys[.leftHalf], WindowSnapHotkeys.defaults[.leftHalf])
        XCTAssertEqual(model.hotkeys[.center], WindowSnapHotkeys.defaults[.center])
    }
}
