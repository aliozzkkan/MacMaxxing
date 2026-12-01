import AppKit
import MacMaxxingCore
import SwiftUI

/// Owns the floating emoji picker panel. Picking calls `onPick`; the feature copies and pastes into `previousApplication`.
@MainActor
final class EmojiPickerController {
    static let windowSize = NSSize(width: EmojiPickerView.width, height: EmojiPickerView.height)

    /// Panel theme and glass kind; defaults to the saved Liquid Glass settings.
    var appearance: @MainActor () -> DashboardAppearance = { SettingsStore().load().dashboardAppearance }
    private let recents: @MainActor () -> [String]
    private let onPick: @MainActor (String) -> Void
    private var window: NSPanel?
    private var keyMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var suppressResignHide = false
    private(set) var previousApplication: NSRunningApplication?

    var isVisible: Bool { window?.isVisible == true }

    init(recents: @escaping @MainActor () -> [String], onPick: @escaping @MainActor (String) -> Void) {
        self.recents = recents
        self.onPick = onPick
    }

    func toggle() { isVisible && window?.isKeyWindow == true ? hide() : show() }

    func show() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        // Opened from the palette: we are frontmost, so keep the app the palette captured.
        previousApplication = frontmost == NSRunningApplication.current ? PaletteContext.previousApplication : frontmost
        PaletteContext.previousApplication = previousApplication
        if window == nil {
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.windowSize),
                                styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            panel.title = L10n.tr("MacMaxxing Emoji")
            panel.isReleasedWhenClosed = false
            AppWindowChrome.configure(panel)
            window = panel
        }
        guard let window else { return }
        window.alphaValue = 1
        window.contentView = AppWindowHostingView(rootView: EmojiPickerView(
            appearance: appearance(), recents: recents(),
            dismiss: { [weak self] in self?.hide() },
            pick: { [weak self] glyph, keepOpen in self?.handlePick(glyph, keepOpen: keepOpen) }))
        window.setContentSize(Self.windowSize)
        center(window)
        installObservers(for: window)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Centers on the screen that holds the mouse.
    private func center(_ window: NSPanel) {
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else {
            window.center(); return
        }
        let frame = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x: frame.midX - window.frame.width / 2, y: frame.midY - window.frame.height / 2 + frame.height * 0.08))
    }

    private func handlePick(_ glyph: String, keepOpen: Bool) {
        if keepOpen {
            // Pasting activates the other app; take the focus back afterwards and ignore the resign in between.
            suppressResignHide = true
            onPick(glyph)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.suppressResignHide = false
                    guard let window = self.window, window.isVisible else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                }
            }
        } else {
            hide()
            // Let the panel give the focus back before the paste starts.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                MainActor.assumeIsolated { self?.onPick(glyph) }
            }
        }
    }

    private func installObservers(for window: NSPanel) {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard self?.window?.isKeyWindow == true else { return event }
                let key: EmojiPickerKey?
                switch event.keyCode {
                case 123: key = .left
                case 124: key = .right
                case 125: key = .down
                case 126: key = .up
                case 36, 76: key = event.modifierFlags.contains(.option) ? .pickKeepOpen : .pick
                case 53: self?.hide(); return nil
                default: key = nil
                }
                guard let key else { return event }
                NotificationCenter.default.post(name: .macMaxxingEmojiPickerKey, object: key)
                return nil
            }
        }
        if resignObserver == nil {
            resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window,
                                                                    queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.suppressResignHide else { return }
                    self.hide()
                }
            }
        }
    }

    private func removeObservers() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }

    /// Fades the panel out (no animation with Reduce Motion).
    func hide() {
        guard let window, window.isVisible else { return }
        removeObservers()
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                // A show() during the fade restored the alpha; leave that window alone.
                guard window.alphaValue < 0.05 else { return }
                window.orderOut(nil)
                window.alphaValue = 1
            }
        })
    }

    func stop() {
        removeObservers()
        window?.orderOut(nil)
    }
}
