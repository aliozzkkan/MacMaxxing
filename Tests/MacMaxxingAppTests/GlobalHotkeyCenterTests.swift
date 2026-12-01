import Carbon
import XCTest
@testable import MacMaxxingApp

@MainActor
private final class StubRegistrar: HotkeyRegistrar {
    var onEvent: (@MainActor (UInt32, Bool) -> Void)?
    var registered: [UInt32: Hotkey] = [:]
    var refuse = false

    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool {
        guard !refuse else { return false }
        registered[numericID] = hotkey
        return true
    }
    func unregister(numericID: UInt32) { registered[numericID] = nil }

    func fire(_ hotkey: Hotkey, pressed: Bool) {
        for (id, value) in registered where value == hotkey { onEvent?(id, pressed) }
    }
}

@MainActor
final class GlobalHotkeyCenterTests: LocalizedTestCase {
    private let left = Hotkey(keyCode: UInt32(kVK_LeftArrow), modifiers: UInt32(controlKey | optionKey))
    private let right = Hotkey(keyCode: UInt32(kVK_RightArrow), modifiers: UInt32(controlKey | optionKey))

    func testDisplayString() {
        XCTAssertEqual(left.displayString, "⌃⌥←")
        XCTAssertEqual(Hotkey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey)).displayString, "⇧⌘K")
        XCTAssertEqual(Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey)).displayString, "⌃⌥Space")
        XCTAssertTrue(left.hasRequiredModifier)
        XCTAssertFalse(Hotkey(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(shiftKey)).hasRequiredModifier)
    }

    func testPressAndReleaseCallbacks() {
        let registrar = StubRegistrar()
        let center = GlobalHotkeyCenter(registrar: registrar)
        var presses = 0, releases = 0
        XCTAssertTrue(center.register(id: "a", hotkey: left, onPress: { presses += 1 }, onRelease: { releases += 1 }))
        registrar.fire(left, pressed: true)
        registrar.fire(left, pressed: false)
        XCTAssertEqual(presses, 1)
        XCTAssertEqual(releases, 1)
    }

    func testReleaseCallbackIsOptional() {
        let registrar = StubRegistrar()
        let center = GlobalHotkeyCenter(registrar: registrar)
        var presses = 0
        center.register(id: "a", hotkey: left, onPress: { presses += 1 })
        registrar.fire(left, pressed: false)
        XCTAssertEqual(presses, 0)
    }

    func testReRegisterReplacesPreviousShortcut() {
        let registrar = StubRegistrar()
        let center = GlobalHotkeyCenter(registrar: registrar)
        var presses = 0
        center.register(id: "a", hotkey: left, onPress: { presses += 1 })
        center.register(id: "a", hotkey: right, onPress: { presses += 10 })
        XCTAssertEqual(registrar.registered.count, 1)
        registrar.fire(left, pressed: true)
        XCTAssertEqual(presses, 0)
        registrar.fire(right, pressed: true)
        XCTAssertEqual(presses, 10)
        XCTAssertEqual(center.hotkey(for: "a"), right)
    }

    func testFailedRegistrationReportsFalseAndDropsOldBinding() {
        let registrar = StubRegistrar()
        let center = GlobalHotkeyCenter(registrar: registrar)
        center.register(id: "a", hotkey: left, onPress: {})
        registrar.refuse = true
        XCTAssertFalse(center.register(id: "a", hotkey: right, onPress: {}))
        XCTAssertTrue(registrar.registered.isEmpty)
        XCTAssertNil(center.hotkey(for: "a"))
    }

    func testUnregisterAndUnregisterAll() {
        let registrar = StubRegistrar()
        let center = GlobalHotkeyCenter(registrar: registrar)
        center.register(id: "a", hotkey: left, onPress: {})
        center.register(id: "b", hotkey: right, onPress: {})
        center.unregister(id: "a")
        XCTAssertEqual(registrar.registered.count, 1)
        center.unregisterAll()
        XCTAssertTrue(registrar.registered.isEmpty)
    }
}
