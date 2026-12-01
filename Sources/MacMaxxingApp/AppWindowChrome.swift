import AppKit
import MacMaxxingCore
import SwiftUI

/// Shared chrome for app-owned floating windows. System file and permission
/// dialogs keep their system-managed presentation.
@MainActor
enum AppWindowChrome {
    static let cornerRadius: CGFloat = 28
    /// App-owned windows must sit above the always-on-top dashboard panel.
    static let dashboardChildWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    static let modalWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
    private static let windows = NSHashTable<NSWindow>.weakObjects()
    private static var dragMonitor: Any?
    @MainActor private final class ModalPresentation {
        var active = true
    }

    /// AppKit can reset ordering while entering a modal loop. Parent the dialog
    /// and reapply its level inside that loop, above every visible app window.
    static func runModal(
        for window: NSWindow,
        parentWindow: NSWindow? = nil,
        operation: () -> NSApplication.ModalResponse
    ) -> NSApplication.ModalResponse {
        let previousLevel = window.level
        let previousBehavior = window.collectionBehavior
        let previousHidesOnDeactivate = window.hidesOnDeactivate
        // AppKit's modal setup can temporarily lower the dialog itself. Suspend
        // other app windows' elevated levels so floating previews cannot cover
        // it during that transition, then restore every level on completion.
        let backgroundWindows = NSApp.windows.filter { $0 !== window && $0.isVisible }
            .map { ($0, $0.level) }
        let parent = window.parent ?? parentWindow ?? NSApp.keyWindow ?? NSApp.mainWindow
            ?? NSApp.orderedWindows.first(where: { $0 !== window && $0.isVisible })
            ?? NSApp.windows.filter { $0 !== window && $0.isVisible }.max(by: { $0.level.rawValue < $1.level.rawValue })
        let ownsParent = window.parent == nil && parent !== window
        let level = NSWindow.Level(rawValue: max(
            modalWindowLevel.rawValue,
            (NSApp.windows.filter { $0 !== window && $0.isVisible }.map { $0.level.rawValue }.max()
                ?? dashboardChildWindowLevel.rawValue) + 1
        ))
        let presentation = ModalPresentation()
        for (background, _) in backgroundWindows { background.level = .normal }
        if ownsParent { parent?.addChildWindow(window, ordered: .above) }
        // A dialog whose buttons are off screen leaves the app waiting on an
        // answer nobody can give; keep it inside the visible screen while the
        // modal loop runs, including after background drags or resizes.
        let keepVisible: @MainActor @Sendable () -> Void = {
            guard let visible = (window.screen ?? parent?.screen ?? NSScreen.main)?.visibleFrame else { return }
            let frame = keptOnScreen(window.frame, visibleFrame: visible)
            if frame != window.frame { window.setFrame(frame, display: true) }
        }
        let frameObservers = [NSWindow.didMoveNotification, NSWindow.didResizeNotification].map {
            NotificationCenter.default.addObserver(forName: $0, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { keepVisible() }
            }
        }
        let bringForward: @MainActor @Sendable () -> Void = {
            keepVisible()
            window.level = level
            window.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
            window.hidesOnDeactivate = false
            window.orderFrontRegardless()
            window.makeKey()
        }
        // A timer runs after AppKit has entered the loop; run-loop perform
        // blocks can be consumed while AppKit is still preparing the dialog.
        let orderingTimer = Timer(timeInterval: 0.01, repeats: false) { _ in
            MainActor.assumeIsolated {
                guard presentation.active else { return }
                bringForward()
            }
        }
        defer {
            presentation.active = false
            orderingTimer.invalidate()
            frameObservers.forEach(NotificationCenter.default.removeObserver)
            if ownsParent { parent?.removeChildWindow(window) }
            for (background, originalLevel) in backgroundWindows { background.level = originalLevel }
            window.level = previousLevel
            window.collectionBehavior = previousBehavior
            window.hidesOnDeactivate = previousHidesOnDeactivate
        }
        NSApp.activate(ignoringOtherApps: true)
        bringForward()
        // Main-queue tasks cannot reenter DispatchQueue.main during runModal.
        RunLoop.main.add(orderingTimer, forMode: .modalPanel)
        RunLoop.main.add(orderingTimer, forMode: .common)
        return operation()
    }

    /// Moves `frame` fully inside `visibleFrame` (centering it when it is larger)
    /// without resizing it.
    nonisolated static func keptOnScreen(_ frame: NSRect, visibleFrame: NSRect) -> NSRect {
        func axis(_ origin: CGFloat, _ length: CGFloat, _ min: CGFloat, _ available: CGFloat) -> CGFloat {
            guard length <= available else { return min + (available - length) / 2 }
            return Swift.min(Swift.max(origin, min), min + available - length)
        }
        return NSRect(x: axis(frame.minX, frame.width, visibleFrame.minX, visibleFrame.width),
                      y: axis(frame.minY, frame.height, visibleFrame.minY, visibleFrame.height),
                      width: frame.width, height: frame.height)
    }

    static func configure(_ window: NSWindow) {
        window.level = dashboardChildWindowLevel
        window.styleMask.insert(.fullSizeContentView)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isMovable = true
        window.isMovableByWindowBackground = true
        windows.add(window)
        if dragMonitor == nil {
            dragMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                guard event.modifierFlags.contains(.option), let window = event.window,
                      windows.contains(window), !window.styleMask.contains(.fullScreen) else { return event }
                window.performDrag(with: event)
                return nil
            }
        }
    }
}

struct AppWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }
}

/// Native editing and selection keep their own mouse handling; unhandled
/// background clicks can move the window from anywhere in its content.
final class AppWindowHostingView<Content: View>: NSHostingView<Content> {
    override var mouseDownCanMoveWindow: Bool { true }
    // These windows float above other apps without becoming active first. Without
    // first-mouse clicks, pressing a button in an inactive window only starts a
    // background drag, so a modal dialog could never be answered.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct AppWindowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .foregroundStyle(.white.opacity(enabled ? 0.9 : 0.35))
            .background(.white.opacity(configuration.isPressed ? 0.12 : 0.025), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(enabled ? 0.16 : 0.06)))
            .appInteractiveHover(scale: 1.015)
    }
}

struct AppWindowCloseButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(.white.opacity(0.06), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .appInteractiveHover(cornerRadius: 15)
        .accessibilityLabel(L10n.tr("Kapat"))
        .help(L10n.tr("Kapat"))
    }
}

struct AppWindowShell<Content: View>: View {
    let title: String
    let symbol: String
    let onClose: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Color.accentColor)
                    .font(.system(size: 20, weight: .semibold))
                Text(title).font(.system(size: 20, weight: .bold, design: .rounded))
                    .lineLimit(2)
                Spacer(minLength: 12)
                AppWindowCloseButton(action: onClose)
            }
            .padding(.horizontal, 22).padding(.vertical, 18)
            .background(AppWindowDragArea())
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 22)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(AppWindowButtonStyle())
        .textFieldStyle(.plain)
        .font(.system(size: 13, design: .rounded))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .background(AppWindowDragArea())
        .background(AppDetailGlassBackground(accent: .clear))
        .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
        .ignoresSafeArea()
    }
}

/// Retains the existing alert button order and modal response contract while
/// presenting app-owned messages with the same chrome as widget details.
@MainActor
private final class AppThemedAlertPanel: NSPanel {
    var onCancel: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

@MainActor
final class AppThemedAlert {
    var messageText = ""
    var informativeText = ""
    var alertStyle: NSAlert.Style = .informational
    var icon: NSImage?
    var accessoryView: NSView?
    private(set) var buttons: [NSButton] = []
    let window: NSPanel

    init() {
        let panel = AppThemedAlertPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 340),
                         styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window = panel
        panel.onCancel = { [weak self] in self?.finish(.abort) }
        AppWindowChrome.configure(window)
        window.isReleasedWhenClosed = false
        window.level = AppWindowChrome.modalWindowLevel
    }

    @discardableResult
    func addButton(withTitle title: String) -> NSButton {
        let button = NSButton(title: title, target: nil, action: nil)
        buttons.append(button)
        return button
    }

    func finish(_ response: NSApplication.ModalResponse) {
        NSApp.stopModal(withCode: response)
        window.orderOut(nil)
    }

    @discardableResult
    func runModal(parentWindow: NSWindow? = nil) -> NSApplication.ModalResponse {
        if buttons.isEmpty { addButton(withTitle: L10n.tr("Tamam")) }
        window.title = messageText
        let size = NSSize(width: max(560, (accessoryView?.frame.width ?? 0) + 48),
                          height: min(680, max(320, (accessoryView?.frame.height ?? 0) + 250)))
        let hostingView = AppWindowHostingView(rootView: AppWindowShell(title: messageText,
            symbol: alertStyle == .warning || alertStyle == .critical ? "exclamationmark.triangle" : "info.circle",
            onClose: { [weak self] in self?.finish(.abort) }) {
                VStack(alignment: .leading, spacing: 18) {
                    ScrollView {
                        Text(informativeText).textSelection(.enabled)
                            .foregroundStyle(.white.opacity(0.72))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if let accessoryView {
                        AppWindowAccessory(view: accessoryView)
                            .frame(height: accessoryView.frame.height)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack { alertButtons }
                        VStack(alignment: .trailing) { alertButtons }
                    }.frame(maxWidth: .infinity, alignment: .trailing)
                }.padding(24)
            }.onExitCommand { self.finish(.abort) })
        // The alert has a fixed size; letting long accessory content drive the
        // window size can move it off screen.
        hostingView.sizingOptions = []
        window.contentView = hostingView
        window.setContentSize(size)
        if let visible = (parentWindow?.screen ?? NSApp.keyWindow?.screen ?? NSScreen.main)?.visibleFrame {
            window.setFrame(AppWindowChrome.keptOnScreen(NSRect(
                x: visible.midX - window.frame.width / 2, y: visible.midY - window.frame.height / 2,
                width: window.frame.width, height: window.frame.height), visibleFrame: visible), display: false)
        } else {
            window.center()
        }
        let result = AppWindowChrome.runModal(for: window, parentWindow: parentWindow) {
            NSApp.runModal(for: window)
        }
        window.orderOut(nil)
        window.contentView = nil
        return result
    }

    @ViewBuilder private var alertButtons: some View {
        ForEach(Array(buttons.enumerated()), id: \.offset) { index, button in
            Button(button.title) { self.finish(NSApplication.ModalResponse(rawValue: 1000 + index)) }
                .keyboardShortcut(index == 0 ? KeyboardShortcut.defaultAction : nil)
        }
    }
}

struct AppWindowAccessory: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}
