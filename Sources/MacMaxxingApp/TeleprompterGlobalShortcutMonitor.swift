import AppKit

@MainActor
final class TeleprompterGlobalShortcutMonitor {
    var onPlayPause: () -> Void = {}
    var onRestart: () -> Void = {}
    var onSpeedUp: () -> Void = {}
    var onSpeedDown: () -> Void = {}

    /// True while a prompter window is visible; the local monitor never consumes keys otherwise.
    var isPrompterActive: () -> Bool = { false }

    private var globalMonitor: Any?
    private var localMonitor: Any?

    func start() {
        guard globalMonitor == nil, localMonitor == nil else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = Self.normalized(event.modifierFlags)
            Task { @MainActor [weak self] in self?.handle(keyCode: keyCode, modifiers: modifiers) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isPrompterActive(), !Self.isEditingText(in: event.window) else { return event }
            let handled = self.handle(keyCode: event.keyCode, modifiers: Self.normalized(event.modifierFlags))
            return handled ? nil : event
        }
    }

    /// Arrow keys also carry `.function` / `.numericPad`; they are not part of the shortcut.
    nonisolated static func normalized(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad])
    }

    /// Select-to-line-start/end and similar keys must keep working in text fields.
    private static func isEditingText(in window: NSWindow?) -> Bool {
        guard let text = window?.firstResponder as? NSText else { return false }
        return text.isEditable
    }

    @discardableResult
    private func handle(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let required: NSEvent.ModifierFlags = [.command, .shift]
        guard modifiers == required else { return false }
        switch keyCode {
        case 49: onPlayPause()       // Space
        case 123: onRestart()        // Sol ok
        case 126: onSpeedUp()        // Yukarı ok
        case 125: onSpeedDown()      // Aşağı ok
        default: return false
        }
        return true
    }
}
