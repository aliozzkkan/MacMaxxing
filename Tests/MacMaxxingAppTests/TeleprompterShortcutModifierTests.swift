import AppKit
@testable import MacMaxxingApp
import XCTest

final class TeleprompterShortcutModifierTests: XCTestCase {
    func testArrowKeyFlagsAreIgnoredWhenComparingModifiers() {
        let flags: NSEvent.ModifierFlags = [.command, .shift, .function, .numericPad]
        XCTAssertEqual(TeleprompterGlobalShortcutMonitor.normalized(flags), [.command, .shift])
        XCTAssertEqual(TeleprompterGlobalShortcutMonitor.normalized([.command, .shift]), [.command, .shift])
        XCTAssertNotEqual(TeleprompterGlobalShortcutMonitor.normalized([.command, .shift, .option]), [.command, .shift])
    }
}
