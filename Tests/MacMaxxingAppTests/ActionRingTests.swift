import AppKit
import Carbon
import SwiftUI
import XCTest
@testable import MacMaxxingApp

@MainActor
private final class RingRecordingRegistrar: HotkeyRegistrar {
    var onEvent: (@MainActor (UInt32, Bool) -> Void)?
    var registered: [UInt32: Hotkey] = [:]

    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool {
        registered[numericID] = hotkey
        return true
    }

    func unregister(numericID: UInt32) { registered[numericID] = nil }
}

private final class TestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_000)
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

@MainActor
final class ActionRingTests: LocalizedTestCase {
    private func makeDefaults() throws -> InMemoryTestDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "ActionRingTests.\(UUID().uuidString)"))
    }

    // MARK: Geometry

    func testSlotOffsetsForEveryCount() {
        for count in 1...8 {
            let offsets = ActionRingGeometry.slotOffsets(count: count)
            XCTAssertEqual(offsets.count, count)
            let radius = ActionRingGeometry.radius(count: count)
            XCTAssertEqual(offsets[0].x, 0, accuracy: 0.001)
            XCTAssertEqual(offsets[0].y, -radius, accuracy: 0.001)
            for offset in offsets { XCTAssertEqual(hypot(offset.x, offset.y), radius, accuracy: 0.001) }
            if count > 1 {
                // Clockwise: the second slot is on the right-hand side for counts up to 4 slots per half turn.
                XCTAssertGreaterThan(offsets[1].x, 0)
                // Discs never overlap.
                for i in 0..<count {
                    let j = (i + 1) % count
                    let distance = hypot(offsets[i].x - offsets[j].x, offsets[i].y - offsets[j].y)
                    XCTAssertGreaterThanOrEqual(distance, ActionRingGeometry.discDiameter + 8, "count \(count)")
                }
            }
        }
        XCTAssertEqual(ActionRingGeometry.slotOffsets(count: 0), [])
        XCTAssertEqual(ActionRingGeometry.slotOffsets(count: 12).count, 8)
        let four = ActionRingGeometry.slotOffsets(count: 4)
        XCTAssertEqual(four[1].x, ActionRingGeometry.radius(count: 4), accuracy: 0.001)
        XCTAssertEqual(four[2].y, ActionRingGeometry.radius(count: 4), accuracy: 0.001)
        XCTAssertEqual(four[3].x, -ActionRingGeometry.radius(count: 4), accuracy: 0.001)
    }

    func testRadiusGrowsWithCount() {
        var previous: CGFloat = 0
        for count in 1...8 {
            let radius = ActionRingGeometry.radius(count: count)
            XCTAssertGreaterThanOrEqual(radius, previous)
            previous = radius
        }
    }

    func testSectorHitTesting() {
        let r: CGFloat = 100
        func point(_ degrees: Double) -> CGPoint {
            let a = degrees * .pi / 180
            return CGPoint(x: r * CGFloat(sin(a)), y: -r * CGFloat(cos(a)))
        }
        // Eight slots: 45 degrees apart, slot 0 at 12 o'clock.
        XCTAssertEqual(ActionRingGeometry.sector(for: point(0), count: 8), 0)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(22), count: 8), 0)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(23), count: 8), 1)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(90), count: 8), 2)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(180), count: 8), 4)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(270), count: 8), 6)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(337), count: 8), 7)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(338), count: 8), 0)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(359), count: 8), 0)
        // Three slots: 120 degrees apart.
        XCTAssertEqual(ActionRingGeometry.sector(for: point(59), count: 3), 0)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(61), count: 3), 1)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(240), count: 3), 2)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(299), count: 3), 2)
        XCTAssertEqual(ActionRingGeometry.sector(for: point(301), count: 3), 0)
        // One slot only reacts in the half plane around it.
        XCTAssertEqual(ActionRingGeometry.sector(for: point(80), count: 1), 0)
        XCTAssertNil(ActionRingGeometry.sector(for: point(120), count: 1))
        XCTAssertNil(ActionRingGeometry.sector(for: point(0), count: 0))
    }

    func testDeadZone() {
        XCTAssertNil(ActionRingGeometry.sector(for: .zero, count: 8))
        XCTAssertNil(ActionRingGeometry.sector(for: CGPoint(x: 0, y: -23.9), count: 8))
        XCTAssertEqual(ActionRingGeometry.sector(for: CGPoint(x: 0, y: -24.1), count: 8), 0)
        XCTAssertNil(ActionRingGeometry.sector(for: CGPoint(x: 16, y: 16), count: 8))
    }

    func testClampedCenterAtEveryCorner() {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let count = 8
        let extent = ActionRingGeometry.extent(count: count)
        XCTAssertEqual(ActionRingGeometry.clampedCenter(desired: CGPoint(x: 500, y: 400), in: frame, count: count),
                       CGPoint(x: 500, y: 400))
        XCTAssertEqual(ActionRingGeometry.clampedCenter(desired: CGPoint(x: 3, y: 5), in: frame, count: count),
                       CGPoint(x: extent, y: extent))
        XCTAssertEqual(ActionRingGeometry.clampedCenter(desired: CGPoint(x: 998, y: 5), in: frame, count: count),
                       CGPoint(x: 1000 - extent, y: extent))
        XCTAssertEqual(ActionRingGeometry.clampedCenter(desired: CGPoint(x: 2, y: 799), in: frame, count: count),
                       CGPoint(x: extent, y: 800 - extent))
        XCTAssertEqual(ActionRingGeometry.clampedCenter(desired: CGPoint(x: 1200, y: 900), in: frame, count: count),
                       CGPoint(x: 1000 - extent, y: 800 - extent))
        // A secondary display with a non-zero origin.
        let second = CGRect(x: -1440, y: 100, width: 1440, height: 900)
        let clamped = ActionRingGeometry.clampedCenter(desired: CGPoint(x: -1439, y: 101), in: second, count: 1)
        let e1 = ActionRingGeometry.extent(count: 1)
        XCTAssertEqual(clamped, CGPoint(x: -1440 + e1, y: 100 + e1))
        // A frame smaller than the ring centres it.
        let tiny = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(ActionRingGeometry.clampedCenter(desired: .zero, in: tiny, count: 8), CGPoint(x: 50, y: 50))
    }

    // MARK: Interaction

    private func makeInteraction(clock: TestClock, count: Int = 8, pins: Bool = true) -> ActionRingInteraction {
        ActionRingInteraction(itemCount: count, pinsOnTap: pins, clock: { clock.now })
    }

    private let up = CGPoint(x: 0, y: -90)
    private let right = CGPoint(x: 90, y: 0)

    func testHoldHighlightReleaseRuns() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        XCTAssertEqual(interaction.press(), .open)
        XCTAssertEqual(interaction.phase, .holding)
        clock.advance(0.5)
        XCTAssertTrue(interaction.pointerMoved(to: right))
        XCTAssertEqual(interaction.highlighted, 2)
        XCTAssertFalse(interaction.pointerMoved(to: CGPoint(x: 95, y: 3)))
        XCTAssertEqual(interaction.release(), .run(2))
        XCTAssertEqual(interaction.phase, .closed)
    }

    func testReleaseInDeadZoneCancels() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        _ = interaction.press()
        clock.advance(1)
        interaction.pointerMoved(to: up)
        interaction.pointerMoved(to: CGPoint(x: 5, y: 5))
        XCTAssertNil(interaction.highlighted)
        XCTAssertEqual(interaction.release(), .close)
        XCTAssertEqual(interaction.phase, .closed)
    }

    func testQuickTapPinsThenClickRuns() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        _ = interaction.press()
        clock.advance(0.1)
        XCTAssertEqual(interaction.release(), .pin)
        XCTAssertEqual(interaction.phase, .pinned)
        interaction.pointerMoved(to: up)
        XCTAssertEqual(interaction.click(), .run(0))
        XCTAssertEqual(interaction.phase, .closed)
    }

    func testPinnedClickInDeadZoneAndOutsideClose() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        XCTAssertEqual(interaction.openPinned(), .open)
        XCTAssertEqual(interaction.click(), .close)
        XCTAssertEqual(interaction.openPinned(), .open)
        XCTAssertEqual(interaction.clickOutside(), .close)
        XCTAssertEqual(interaction.phase, .closed)
    }

    func testQuickTapWithMovementRunsInsteadOfPinning() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        _ = interaction.press()
        clock.advance(0.1)
        interaction.pointerMoved(to: up)
        XCTAssertEqual(interaction.release(), .run(0))
    }

    func testQuickTapClosesWhenPinningIsOff() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock, pins: false)
        _ = interaction.press()
        clock.advance(0.05)
        XCTAssertEqual(interaction.release(), .close)
        XCTAssertEqual(interaction.phase, .closed)
    }

    func testLongHoldWithoutMovementCancels() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        _ = interaction.press()
        clock.advance(0.6)
        XCTAssertEqual(interaction.release(), .close)
    }

    func testEscapeCancels() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        XCTAssertEqual(interaction.escape(), .none)
        _ = interaction.press()
        interaction.pointerMoved(to: right)
        XCTAssertEqual(interaction.escape(), .close)
        XCTAssertEqual(interaction.release(), .none)
        XCTAssertNil(interaction.highlighted)
    }

    func testSecondPressWhileOpenCloses() {
        let clock = TestClock()
        var interaction = makeInteraction(clock: clock)
        _ = interaction.press()
        clock.advance(0.1)
        _ = interaction.release()
        XCTAssertEqual(interaction.phase, .pinned)
        XCTAssertEqual(interaction.press(), .close)
        XCTAssertEqual(interaction.release(), .none)
        XCTAssertEqual(interaction.phase, .closed)
    }

    // MARK: Slots and persistence

    func testDefaultsAndPersistence() throws {
        let defaults = try makeDefaults()
        let store = ActionRingStore(store: FeatureDefaults(featureID: "action-ring", defaults: defaults))
        XCTAssertEqual(store.slotIDs, ActionRingStore.defaultSlotIDs)
        XCTAssertEqual(store.slotIDs.count, 8)
        XCTAssertEqual(store.hotkey, ActionRingStore.defaultHotkey)
        XCTAssertEqual(ActionRingStore.defaultHotkey.displayString, "⌃⌥A")
        XCTAssertTrue(store.pinOnTap)

        store.setSlotIDs(["read", "", "color"])
        XCTAssertEqual(store.slotIDs, ["read", "", "color", "", "", "", "", ""])
        store.setPinOnTap(false)
        store.setHotkey(nil)
        let again = ActionRingStore(store: FeatureDefaults(featureID: "action-ring", defaults: defaults))
        XCTAssertEqual(again.slotIDs.first, "read")
        XCTAssertFalse(again.pinOnTap)
        XCTAssertNil(again.hotkey)

        again.resetSlots()
        XCTAssertEqual(again.slotIDs, ActionRingStore.defaultSlotIDs)
    }

    func testResolverHandlesMissingEmptyAndBuiltinSlots() {
        var ran: [String] = []
        let commands = [PaletteCommand(id: "color", title: "Renk", subtitle: "", symbol: "eyedropper", action: { ran.append("color") })]
        let slots = ActionRingResolver.resolve(
            slotIDs: ["color", "", "gone", ActionRingBuiltin.playPause.rawValue],
            commands: commands, runBuiltin: { ran.append($0.rawValue) })
        XCTAssertEqual(slots.map(\.item.slotID), ["color", "gone", "ring:playPause"])
        XCTAssertEqual(slots.map(\.item.index), [0, 1, 2])
        XCTAssertFalse(slots[0].item.isMissing)
        XCTAssertTrue(slots[1].item.isMissing)
        XCTAssertEqual(slots[1].item.symbol, "questionmark")
        XCTAssertNil(slots[1].run)
        slots[0].run?()
        slots[2].run?()
        XCTAssertEqual(ran, ["color", "ring:playPause"])
    }

    func testResolverKeepsAtMostEightSlots() {
        let ids = (0..<12).map { "id\($0)" }
        let slots = ActionRingResolver.resolve(slotIDs: ids, commands: [], runBuiltin: { _ in })
        XCTAssertEqual(slots.count, 8)
    }

    func testPickableCommandsSkipDynamicEntries() {
        func command(_ id: String) -> PaletteCommand { PaletteCommand(id: id, title: id, subtitle: "", symbol: "star", action: {}) }
        let result = ActionRingResolver.pickableCommands(from: ["read", "clipboard-1", "app-x", "read", "snippet-3"].map(command))
        XCTAssertEqual(result.map(\.id), ["read", "snippet-3"])
    }

    // MARK: Feature

    func testHotkeyRegisteredOnStartAndRemovedOnStop() throws {
        let registrar = RingRecordingRegistrar()
        var context = FeatureContext.testing(defaults: try makeDefaults())
        context.hotkeys = GlobalHotkeyCenter(registrar: registrar)
        let feature = ActionRingFeature()
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertTrue(feature.requirements.isEmpty)
        XCTAssertEqual(feature.id, "action-ring")

        feature.start(context: context)
        XCTAssertEqual(context.hotkeys.hotkey(for: ActionRingFeature.hotkeyID), ActionRingStore.defaultHotkey)
        XCTAssertEqual(registrar.registered.count, 1)
        XCTAssertEqual(feature.paletteCommands().map(\.id), ["action-ring.show"])

        feature.stop()
        XCTAssertNil(context.hotkeys.hotkey(for: ActionRingFeature.hotkeyID))
        XCTAssertTrue(registrar.registered.isEmpty)
    }

    func testClearedHotkeyIsNotRegistered() throws {
        let defaults = try makeDefaults()
        ActionRingStore(store: FeatureDefaults(featureID: "action-ring", defaults: defaults)).setHotkey(nil)
        let registrar = RingRecordingRegistrar()
        var context = FeatureContext.testing(defaults: defaults)
        context.hotkeys = GlobalHotkeyCenter(registrar: registrar)
        let feature = ActionRingFeature()
        feature.start(context: context)
        XCTAssertTrue(registrar.registered.isEmpty)
        feature.stop()
    }

    // MARK: Rendering

    private func items(_ count: Int) -> [ActionRingItem] {
        let symbols = ["command", "note.text", "text.viewfinder", "eyedropper", "playpause.fill",
                       "text.badge.checkmark", "sun.max", "gearshape"]
        return (0..<count).map {
            ActionRingItem(index: $0, slotID: "s\($0)", title: "Biçimlendirmesiz yapıştır", symbol: symbols[$0], isMissing: $0 == 3 && count > 4)
        }
    }

    private func assertRenders(count: Int, highlighted: Int?, dark: Bool, file: StaticString = #filePath, line: UInt = #line) throws {
        let side = ActionRingGeometry.windowSize(count: count).width
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let bitmap = try renderTestBitmap(
            AnyView(ActionRingView(items: items(count), highlighted: highlighted, isShown: true, reduceTransparency: true)),
            size: NSSize(width: side, height: side), appearance: appearance)
        var contentPixels = 0
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if alpha > 0.02 { contentPixels += 1 }
                let onEdge = x < 2 || y < 2 || x >= bitmap.pixelsWide - 2 || y >= bitmap.pixelsHigh - 2
                if onEdge, alpha > 0.02 {
                    XCTFail("Ring content touches the window edge at (\(x), \(y)) for \(count) slots", file: file, line: line)
                    return
                }
            }
        }
        XCTAssertGreaterThan(contentPixels, 500, "Ring did not draw for \(count) slots", file: file, line: line)
    }

    func testRingRendersWithoutClipping() throws {
        for count in [1, 5, 8] {
            for highlighted in [nil, 0, count - 1] as [Int?] {
                for dark in [true, false] {
                    try assertRenders(count: count, highlighted: highlighted, dark: dark)
                }
            }
        }
    }

    func testDiscsAndHighlightStayInsideWindow() {
        for count in 1...8 {
            let extent = ActionRingGeometry.extent(count: count)
            let reach = ActionRingGeometry.discDiameter * ActionRingGeometry.highlightScale / 2 + 8 // plus shadow
            for offset in ActionRingGeometry.slotOffsets(count: count) {
                XCTAssertLessThanOrEqual(abs(offset.x) + reach, extent)
                XCTAssertLessThanOrEqual(abs(offset.y) + reach, extent)
            }
        }
    }
}
