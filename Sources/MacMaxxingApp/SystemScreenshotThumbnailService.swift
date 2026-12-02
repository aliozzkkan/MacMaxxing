import Foundation

@MainActor
final class SystemScreenshotThumbnailService {
    private enum Key {
        static let systemThumbnail = "show-thumbnail"
        static let capturedOriginal = "screenshotShelf.systemThumbnail.capturedOriginal"
        static let originalWasExplicit = "screenshotShelf.systemThumbnail.originalWasExplicit"
        static let originalValue = "screenshotShelf.systemThumbnail.originalValue"
    }

    private let systemDefaults: UserDefaults
    private let appDefaults: UserDefaults

    init(
        systemDefaults: UserDefaults = UserDefaults(suiteName: "com.apple.screencapture") ?? .standard,
        appDefaults: UserDefaults = AppPreferences.shared
    ) {
        self.systemDefaults = systemDefaults
        self.appDefaults = appDefaults
    }

    func setReplacementEnabled(_ enabled: Bool) {
        if enabled {
            captureOriginalPreferenceIfNeeded()
            systemDefaults.set(false, forKey: Key.systemThumbnail)
        } else {
            restoreOriginalPreferenceIfNeeded()
        }
        // No explicit synchronize(): cfprefsd propagates `set` to other processes
        // (SystemUIServer reads this domain) without it.
    }

    /// The shelf cannot replace the system preview after the app has exited.
    /// Keep the app's enabled preference, but release its system override.
    func shutdown() {
        setReplacementEnabled(false)
    }

    private func captureOriginalPreferenceIfNeeded() {
        guard !appDefaults.bool(forKey: Key.capturedOriginal) else { return }

        let explicitValue = systemDefaults.object(forKey: Key.systemThumbnail) as? Bool
        appDefaults.set(explicitValue != nil, forKey: Key.originalWasExplicit)
        appDefaults.set(explicitValue ?? true, forKey: Key.originalValue)
        appDefaults.set(true, forKey: Key.capturedOriginal)
    }

    private func restoreOriginalPreferenceIfNeeded() {
        guard appDefaults.bool(forKey: Key.capturedOriginal) else { return }

        if appDefaults.bool(forKey: Key.originalWasExplicit) {
            systemDefaults.set(appDefaults.bool(forKey: Key.originalValue), forKey: Key.systemThumbnail)
        } else {
            systemDefaults.removeObject(forKey: Key.systemThumbnail)
        }
        appDefaults.removeObject(forKey: Key.capturedOriginal)
        appDefaults.removeObject(forKey: Key.originalWasExplicit)
        appDefaults.removeObject(forKey: Key.originalValue)
    }
}
