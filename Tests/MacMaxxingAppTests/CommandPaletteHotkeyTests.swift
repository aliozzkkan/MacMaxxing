import Carbon
import XCTest
@testable import MacMaxxingApp

@MainActor
final class CommandPaletteHotkeyTests: XCTestCase {
    private func makeStore() throws -> FeatureDefaults {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "CommandPaletteHotkeyTests.\(UUID().uuidString)"))
        return FeatureDefaults(featureID: "command-palette", defaults: defaults)
    }

    func testUnsetResolvesToDefaultControlOptionSpace() throws {
        let model = CommandPaletteHotkeyModel(store: try makeStore())
        XCTAssertEqual(model.hotkey, CommandPaletteHotkeyModel.defaultHotkey)
        XCTAssertEqual(model.hotkey?.displayString, "⌃⌥Space")
    }

    func testClearedIsDistinguishableFromUnset() throws {
        let store = try makeStore()
        let model = CommandPaletteHotkeyModel(store: store)
        model.set(nil)
        XCTAssertNil(CommandPaletteHotkeyModel(store: store).hotkey)
        model.reset()
        XCTAssertEqual(CommandPaletteHotkeyModel(store: store).hotkey, CommandPaletteHotkeyModel.defaultHotkey)
    }

    func testCustomHotkeyPersistsAndNotifies() throws {
        let store = try makeStore()
        let model = CommandPaletteHotkeyModel(store: store)
        var calls = 0
        model.onChange = { calls += 1 }
        model.set(CommandPaletteHotkeyModel.spotlightLikeHotkey)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(CommandPaletteHotkeyModel(store: store).hotkey?.displayString, "⌥Space")
    }

    func testLocalMatchUsesStoredHotkey() throws {
        let model = CommandPaletteHotkeyModel(store: try makeStore())
        XCTAssertTrue(model.matches(keyCode: UInt16(kVK_Space), flags: [.control, .option]))
        XCTAssertFalse(model.matches(keyCode: UInt16(kVK_Space), flags: [.option]))
        model.set(CommandPaletteHotkeyModel.spotlightLikeHotkey)
        XCTAssertTrue(model.matches(keyCode: UInt16(kVK_Space), flags: [.option]))
        model.set(nil)
        XCTAssertFalse(model.matches(keyCode: UInt16(kVK_Space), flags: [.control, .option]))
    }

    func testBareSpaceIsRejected() {
        XCTAssertFalse(Hotkey(keyCode: UInt32(kVK_Space), modifiers: 0).hasRequiredModifier)
        XCTAssertFalse(Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(shiftKey)).hasRequiredModifier)
        XCTAssertTrue(CommandPaletteHotkeyModel.defaultHotkey.hasRequiredModifier)
    }
}
