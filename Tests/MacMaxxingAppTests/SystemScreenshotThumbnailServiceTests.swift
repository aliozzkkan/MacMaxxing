import XCTest
@testable import MacMaxxingApp

@MainActor
final class SystemScreenshotThumbnailServiceTests: LocalizedTestCase {
    func testReplacementDisablesSystemThumbnailAndRestoresMissingPreference() {
        withDefaults { systemDefaults, appDefaults in
            let service = SystemScreenshotThumbnailService(
                systemDefaults: systemDefaults,
                appDefaults: appDefaults
            )

            service.setReplacementEnabled(true)
            XCTAssertEqual(systemDefaults.object(forKey: "show-thumbnail") as? Bool, false)

            service.setReplacementEnabled(false)
            XCTAssertNil(systemDefaults.object(forKey: "show-thumbnail"))
        }
    }

    func testReplacementRestoresExplicitSystemPreference() {
        withDefaults { systemDefaults, appDefaults in
            systemDefaults.set(true, forKey: "show-thumbnail")
            let service = SystemScreenshotThumbnailService(
                systemDefaults: systemDefaults,
                appDefaults: appDefaults
            )

            service.setReplacementEnabled(true)
            service.setReplacementEnabled(false)

            XCTAssertEqual(systemDefaults.object(forKey: "show-thumbnail") as? Bool, true)
        }
    }

    func testShutdownRestoresMissingSystemPreferenceAndReleasesReceipt() {
        withDefaults { systemDefaults, appDefaults in
            let service = SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
            service.setReplacementEnabled(true)
            service.shutdown()
            XCTAssertNil(systemDefaults.object(forKey: "show-thumbnail"))
            XCTAssertNil(appDefaults.object(forKey: "screenshotShelf.systemThumbnail.capturedOriginal"))
            XCTAssertNil(appDefaults.object(forKey: "screenshotShelf.systemThumbnail.originalWasExplicit"))
            XCTAssertNil(appDefaults.object(forKey: "screenshotShelf.systemThumbnail.originalValue"))
        }
    }

    func testShutdownRestoresExplicitTrueAndFalseSystemPreferences() {
        for original in [true, false] {
            withDefaults { systemDefaults, appDefaults in
                systemDefaults.set(original, forKey: "show-thumbnail")
                let service = SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
                service.setReplacementEnabled(true)
                service.setReplacementEnabled(true)
                service.shutdown()
                XCTAssertEqual(systemDefaults.object(forKey: "show-thumbnail") as? Bool, original)
            }
        }
    }

    func testRepeatedShutdownDoesNotOverwriteSubsequentExternalPreference() {
        withDefaults { systemDefaults, appDefaults in
            systemDefaults.set(true, forKey: "show-thumbnail")
            let service = SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
            service.setReplacementEnabled(true)
            service.shutdown()
            systemDefaults.set(false, forKey: "show-thumbnail")
            service.shutdown()
            XCTAssertEqual(systemDefaults.object(forKey: "show-thumbnail") as? Bool, false)
        }
    }

    func testShutdownWithoutOverridePreservesUserPreferencesAndShelfSetting() {
        withDefaults { systemDefaults, appDefaults in
            appDefaults.set(true, forKey: "screenshotShelfEnabled")
            appDefaults.set(true, forKey: "screenshotShelfReplacesSystemThumbnail")
            let service = SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
            service.shutdown()
            XCTAssertNil(systemDefaults.object(forKey: "show-thumbnail"))
            systemDefaults.set(true, forKey: "show-thumbnail")
            service.shutdown()
            XCTAssertEqual(systemDefaults.object(forKey: "show-thumbnail") as? Bool, true)
            XCTAssertTrue(appDefaults.bool(forKey: "screenshotShelfEnabled"))
            XCTAssertTrue(appDefaults.bool(forKey: "screenshotShelfReplacesSystemThumbnail"))
        }
    }

    func testNewServiceAfterInterruptedSessionPreservesOriginalPreference() {
        withDefaults { systemDefaults, appDefaults in
            systemDefaults.set(true, forKey: "show-thumbnail")
            SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
                .setReplacementEnabled(true)
            // Simulate process loss: the original preference remains durably
            // recorded. Reopening must not mistake our false override for it.
            let reopened = SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
            reopened.setReplacementEnabled(true)
            reopened.shutdown()
            XCTAssertEqual(systemDefaults.object(forKey: "show-thumbnail") as? Bool, true)
        }
    }

    func testReopeningAfterShutdownCapturesTheNewUserPreference() {
        withDefaults { systemDefaults, appDefaults in
            systemDefaults.set(true, forKey: "show-thumbnail")
            let service = SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
            service.setReplacementEnabled(true)
            service.shutdown()
            systemDefaults.set(false, forKey: "show-thumbnail")
            let reopened = SystemScreenshotThumbnailService(systemDefaults: systemDefaults, appDefaults: appDefaults)
            reopened.setReplacementEnabled(true)
            reopened.shutdown()
            XCTAssertEqual(systemDefaults.object(forKey: "show-thumbnail") as? Bool, false)
        }
    }

    private func withDefaults(_ body: (UserDefaults, UserDefaults) -> Void) {
        let systemSuite = "SystemScreenshotThumbnailServiceTests.system.\(UUID().uuidString)"
        let appSuite = "SystemScreenshotThumbnailServiceTests.app.\(UUID().uuidString)"
        let systemDefaults = InMemoryTestDefaults(suiteName: systemSuite)!
        let appDefaults = InMemoryTestDefaults(suiteName: appSuite)!
        defer {
            systemDefaults.removePersistentDomain(forName: systemSuite)
            appDefaults.removePersistentDomain(forName: appSuite)
        }
        body(systemDefaults, appDefaults)
    }
}
