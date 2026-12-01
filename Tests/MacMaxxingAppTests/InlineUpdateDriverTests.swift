import AppKit
import MacMaxxingCore
import Sparkle
import SwiftUI
@testable import MacMaxxingApp
import XCTest

@MainActor
final class InlineUpdateDriverTests: LocalizedTestCase {
    func testLanguageChangePreservesPendingInstallationAndProgress() {
        defer { L10n.setLanguageOverride(nil) }
        let driver = InlineUpdateDriver()
        var replies = 0
        driver.showReady { _ in replies += 1 }
        L10n.setLanguageOverride("en")
        driver.refreshLanguage()
        XCTAssertEqual(driver.state.message, "Update ready to install")
        XCTAssertEqual(driver.primaryTitle, "Install and restart")
        XCTAssertEqual(driver.secondaryTitle, "Later")
        XCTAssertEqual(replies, 0)
        L10n.setLanguageOverride("tr")
        driver.refreshLanguage()
        XCTAssertEqual(driver.primaryTitle, "Yükle ve yeniden başlat")
        driver.performSecondaryAction()
        XCTAssertEqual(replies, 1)
        driver.showDownloadInitiated(cancellation: {})
        driver.showDownloadDidReceiveExpectedContentLength(100)
        driver.showDownloadDidReceiveData(ofLength: 25)
        L10n.setLanguageOverride("en")
        driver.refreshLanguage()
        XCTAssertEqual(driver.state.message, "Downloading update")
        XCTAssertEqual(driver.secondaryTitle, "Cancel")
        XCTAssertEqual(driver.progress, 0.25)
    }

    func testCheckingCancellationAndTerminalResultsDoNotOpenWindows() {
        let windows = NSApplication.shared.windows.count
        let driver = InlineUpdateDriver()
        var cancellations = 0
        driver.showUserInitiatedUpdateCheck { cancellations += 1 }
        XCTAssertEqual(driver.state.status, .checking)
        XCTAssertFalse(driver.canCheck)
        driver.performSecondaryAction()
        driver.performSecondaryAction()
        XCTAssertEqual(cancellations, 1)
        var acknowledged = 0
        driver.showUpdateNotFoundWithError(NSError(domain: "test", code: 1)) { acknowledged += 1 }
        driver.dismissUpdateInstallation()
        XCTAssertEqual(driver.state.status, .upToDate)
        driver.showUpdaterError(NSError(domain: "test", code: 2)) { acknowledged += 1 }
        driver.dismissUpdateInstallation()
        XCTAssertEqual(driver.state.status, .failed)
        XCTAssertEqual(acknowledged, 2)
        XCTAssertTrue(driver.canCheck)
        XCTAssertEqual(NSApplication.shared.windows.count, windows)
    }

    func testDownloadProgressAndInstallRequireExplicitChoice() {
        let driver = InlineUpdateDriver()
        driver.showDownloadInitiated(cancellation: {})
        XCTAssertNil(driver.progress)
        driver.showDownloadDidReceiveExpectedContentLength(200)
        driver.showDownloadDidReceiveData(ofLength: 50)
        XCTAssertEqual(driver.progress, 0.25)
        driver.showDownloadDidReceiveData(ofLength: UInt64.max)
        XCTAssertEqual(driver.progress, 1)
        driver.showDownloadDidStartExtractingUpdate()
        XCTAssertNil(driver.secondaryTitle)
        driver.showExtractionReceivedProgress(.nan)
        XCTAssertNil(driver.progress)
        var replies: [SPUUserUpdateChoice] = []
        driver.showReady(toInstallAndRelaunch: { replies.append($0) })
        XCTAssertTrue(replies.isEmpty)
        XCTAssertEqual(driver.state.status, .ready)
        driver.performPrimaryAction()
        driver.performPrimaryAction()
        XCTAssertEqual(replies, [.install])
    }

    func testPermissionChoiceDoesNotEnableTelemetryOrOpenAWindow() {
        let driver = InlineUpdateDriver()
        var responses: [SUUpdatePermissionResponse] = []
        driver.show(SPUUpdatePermissionRequest(systemProfile: [])) { responses.append($0) }
        XCTAssertTrue(responses.isEmpty)
        driver.performPrimaryAction()
        XCTAssertEqual(responses.count, 1)
        XCTAssertTrue(responses[0].automaticUpdateChecks)
        XCTAssertFalse(responses[0].sendSystemProfile)
        driver.show(SPUUpdatePermissionRequest(systemProfile: [])) { responses.append($0) }
        driver.performSecondaryAction()
        XCTAssertFalse(responses[1].automaticUpdateChecks)
    }

    func testAvailableUpdateKeepsInstallDismissAndSkipChoices() throws {
        let item = try XCTUnwrap(SUAppcastItem(dictionary: [
            "title": "Test release", "description": "<p>Release notes</p>",
            "enclosure": ["url": "https://example.com/update.zip", "sparkle:version": "999", "sparkle:shortVersionString": "9.9"]
        ]))
        for choice in [SPUUserUpdateChoice.install, .dismiss, .skip] {
            let driver = InlineUpdateDriver()
            var replies: [SPUUserUpdateChoice] = []
            driver.presentUpdate(item, stage: .notDownloaded) { replies.append($0) }
            XCTAssertEqual(driver.state.status, .available)
            XCTAssertFalse(driver.canCheck)
            XCTAssertEqual(driver.releaseNotes, "Release notes")
            XCTAssertTrue(replies.isEmpty)
            switch choice {
            case .install: driver.performPrimaryAction()
            case .dismiss: driver.performSecondaryAction()
            case .skip: driver.performSkipAction()
            @unknown default: XCTFail("Unknown choice")
            }
            driver.performPrimaryAction()
            XCTAssertEqual(replies, [choice])
        }
    }

    func testReleaseNotesAreInertText() {
        XCTAssertEqual(InlineUpdateDriver.plainText("<script>alert(1)</script><p>Safe &amp; simple</p>"), "Safe & simple")
    }

    func testInlineUpdateStatesRenderAtNarrowSettingsWidth() throws {
        let driver = InlineUpdateDriver()
        let states: [UpdateState.Status] = [.idle, .checking, .failed, .upToDate, .downloading, .extracting, .ready]
        for state in states {
            driver.setState(.init(status: state, message: String(repeating: "Güncelleme durumu. ", count: 12)))
            if state == .ready { driver.showReady(toInstallAndRelaunch: { _ in }) }
            let image = try renderTestBitmap(AnyView(
                InlineUpdateStatusView(driver: driver, onCheck: {}).padding(18)
                    .frame(width: 460, height: 360, alignment: .topLeading)
                    .background(Color(white: 0.1)).preferredColorScheme(.dark)
            ), size: NSSize(width: 460, height: 360))
            XCTAssertEqual(image.pixelsWide, 920)
            if let folder = ProcessInfo.processInfo.environment["MACMAXXING_UPDATE_PREVIEW_DIR"] {
                let root = URL(fileURLWithPath: folder)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent("\(state).png"))
            }
        }
    }
}
