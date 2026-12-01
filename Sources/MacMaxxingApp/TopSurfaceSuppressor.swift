import AppKit

/// Fades a notch-pinned panel out while the dashboard is open and keeps it
/// from being re-raised or clicked until the dashboard has closed.
@MainActor
final class TopSurfaceSuppressor {
    private let window: NSWindow
    private(set) var isSuppressed = false
    private(set) var wantsVisible = false

    init(window: NSWindow) {
        self.window = window
    }

    func show() {
        wantsVisible = true
        guard !isSuppressed else { return }
        window.orderFrontRegardless()
    }

    func hide() {
        wantsVisible = false
        window.orderOut(nil)
    }

    func setSuppressed(_ suppressed: Bool, animated: Bool) {
        guard suppressed != isSuppressed else { return }
        isSuppressed = suppressed
        let target: CGFloat = suppressed ? 0 : 1
        if suppressed {
            window.ignoresMouseEvents = true
        } else {
            window.ignoresMouseEvents = false
            if wantsVisible, !window.isVisible {
                window.alphaValue = 0
                window.orderFrontRegardless()
            }
        }
        let canAnimate = animated && window.isVisible
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard canAnimate else {
            window.alphaValue = target
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = suppressed ? 0.12 : 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().alphaValue = target
        }
    }
}
