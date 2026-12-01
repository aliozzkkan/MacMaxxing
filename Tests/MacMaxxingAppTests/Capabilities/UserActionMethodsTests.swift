import Foundation
@testable import MacMaxxingApp
import XCTest

/// Methods that change user data, device state, open windows or raise system prompts must not run from a timer.
@MainActor
final class UserActionMethodsTests: XCTestCase {
    func testNotesMutationsNeedAUserAction() {
        let gated = NotesScratchpadCapability.userActionMethods
        XCTAssertTrue(["delete", "append", "create", "update", "open", "commit"].allSatisfy(gated.contains))
        XCTAssertTrue(["list", "read", "editor"].allSatisfy { !gated.contains($0) }, "refresh timers keep reading")
    }

    func testSecureShelfMutationsNeedAUserAction() {
        let gated = SecureShelfCapability.userActionMethods
        XCTAssertTrue(["unlock", "pickFiles", "add", "newNote", "saveNote", "copyNote", "export", "remove"].allSatisfy(gated.contains))
        XCTAssertTrue(["state", "list"].allSatisfy { !gated.contains($0) })
    }

    func testSonySettersNeedAUserAction() {
        let gated = SonyHeadphonesCapability.userActionMethods
        let setters = [
            "connect", "setNoiseControl", "setAmbientLevel", "setFocusOnVoice", "setEqualizer", "setSpeakToChat",
            "setSpeakToChatConfig", "setPauseWhenTakenOff", "setAutomaticPowerOff", "switchPlayback"
        ]
        XCTAssertTrue(setters.allSatisfy(gated.contains))
        XCTAssertTrue(["state", "refresh"].allSatisfy { !gated.contains($0) })
    }

    func testAppCommandsWindowsNeedAUserAction() {
        let gated = AppCommandsCapability.userActionMethods
        XCTAssertTrue(["quit", "openSettings", "openWidgetLibrary", "openPermissions"].allSatisfy(gated.contains))
        XCTAssertFalse(gated.contains("refresh"))
    }

    func testRemindersAccessPromptNeedsAUserAction() {
        XCTAssertEqual(RemindersCapability.userActionMethods, ["requestAccess"])
    }

    func testScreenshotOCRAndPromptsNeedAUserAction() {
        let gated = ScreenshotsHistoryCapability.userActionMethods
        XCTAssertTrue(["trash", "readText", "requestFolderAccess", "openShelfSettings"].allSatisfy(gated.contains))
        XCTAssertFalse(gated.contains("list"))
    }
}
