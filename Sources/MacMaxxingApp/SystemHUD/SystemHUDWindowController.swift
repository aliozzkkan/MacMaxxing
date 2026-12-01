import AppKit
import MacMaxxingCore
import Observation
import SwiftUI

@MainActor
@Observable
final class SystemHUDModel {
    var state = SystemHUDState(kind: .volume, level: 0)
    var notchSize: CGSize?
    var isPresented = false
    var style = SystemHUDStyle.full
}

/// Borderless non-activating panel at `.statusBar` level, same level and spaces
/// behaviour as the notch panel. Deliberately NOT tied to `TopSurfaceSuppressor`:
/// the system's own HUD also shows over full-screen apps, and this one is transient
/// (1.5 s) and click-through, so it cannot get in the way. It is created lazily on
/// first use and torn down by `tearDown()` when the feature is disabled.
@MainActor
final class SystemHUDWindowController {
    private let model = SystemHUDModel()
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    private var orderOutTask: Task<Void, Never>?

    var isVisible: Bool { panel?.isVisible ?? false }

    var preferences = SystemHUDPreferences()

    /// Tells the host when the indicator takes or frees the notch, so the live activity can step aside.
    var onVisibilityChanged: ((Bool) -> Void)?

    func show(_ state: SystemHUDState, on screen: NSScreen? = nil) {
        guard let screen = screen ?? IslandScreenResolver.currentTarget() else { return }
        let style = preferences.style
        model.style = style
        let panel = ensurePanel()
        let notchSize = Self.notchSize(on: screen)
        model.notchSize = notchSize
        model.state = state
        let size = SystemHUDLayout.panelSize(for: state, style: style, notch: notchSize)
        panel.setFrame(Self.frame(size: size, notchHeight: notchSize?.height, style: style, screen: screen), display: false)
        orderOutTask?.cancel()
        if !panel.isVisible {
            model.isPresented = false
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            onVisibilityChanged?(true)
            DispatchQueue.main.async { [weak self] in self?.model.isPresented = true }
        } else {
            model.isPresented = true
        }
        scheduleHide()
    }

    func hide() {
        hideTask?.cancel()
        model.isPresented = false
        orderOutTask?.cancel()
        orderOutTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(320))
            guard !Task.isCancelled else { return }
            self?.panel?.orderOut(nil)
            self?.onVisibilityChanged?(false)
        }
    }

    func tearDown() {
        hideTask?.cancel()
        orderOutTask?.cancel()
        if panel?.isVisible == true { onVisibilityChanged?(false) }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        model.isPresented = false
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(SystemHUDLayout.autoHideDelay))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: SystemHUDLayout.noNotchSize),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: HUDRoot(model: model))
        panel.contentView = host
        self.panel = panel
        return panel
    }

    private struct HUDRoot: View {
        let model: SystemHUDModel
        var body: some View {
            SystemHUDView(state: model.state, notchSize: model.notchSize, isPresented: model.isPresented, style: model.style)
        }
    }

    static func notchSize(on screen: NSScreen) -> CGSize? {
        guard let notch = IslandScreenResolver.notchMetrics(for: screen) else { return nil }
        return CGSize(width: notch.width, height: notch.height)
    }

    /// Full style with a notch: flush with the physical top edge. Slim style with a notch: hangs right below
    /// the notch. No notch: just below the menu bar.
    static func frame(size: CGSize, notchHeight: CGFloat?, style: SystemHUDStyle, screen: NSScreen) -> NSRect {
        let top: CGFloat
        if let notchHeight {
            top = SystemHUDLayout.hugsNotchBottom(style: style, hasNotch: true) ? screen.frame.maxY - notchHeight : screen.frame.maxY
        } else {
            top = screen.visibleFrame.maxY - 6
        }
        return NSRect(x: screen.frame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }
}
