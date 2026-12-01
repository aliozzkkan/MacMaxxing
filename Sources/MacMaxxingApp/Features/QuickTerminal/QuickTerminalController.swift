import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

private final class QuickTerminalPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class QuickTerminalBadgePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Pure placement so the geometry is testable: centred under the menu bar of `screen`.
enum QuickTerminalPlacement {
    static let panelSize = CGSize(width: 620, height: 360)

    static func frame(visibleFrame: CGRect, size: CGSize = panelSize) -> CGRect {
        let width = min(size.width, visibleFrame.width)
        let height = min(size.height, visibleFrame.height)
        return CGRect(x: visibleFrame.midX - width / 2, y: visibleFrame.maxY - height, width: width, height: height)
    }

    /// Where the panel starts when it slides down: one panel height higher, behind the menu bar.
    static func slideStart(_ frame: CGRect) -> CGRect {
        frame.offsetBy(dx: 0, dy: frame.height)
    }
}

/// Owns the drop-down panel and the small badge that stands in for it while a command runs hidden.
@MainActor
final class QuickTerminalController {
    static let badgeLinger: TimeInterval = 5

    let session: QuickTerminalSession
    private let appearance: () -> DashboardAppearance
    private let addToShelf: (String) -> Void
    private var panel: QuickTerminalPanel?
    private var badge: QuickTerminalBadgePanel?
    private var cancellables: Set<AnyCancellable> = []
    private var badgeTask: Task<Void, Never>?
    private var hosting: NSHostingView<QuickTerminalView>?
    private var targetScreen: NSScreen?

    init(session: QuickTerminalSession, appearance: @escaping () -> DashboardAppearance, addToShelf: @escaping (String) -> Void) {
        self.session = session
        self.appearance = appearance
        self.addToShelf = addToShelf
        session.$isRunning
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] running in MainActor.assumeIsolated { self?.runningChanged(running) } }
            .store(in: &cancellables)
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        badgeTask?.cancel()
        hideBadge()
        session.reload()
        let screen = IslandScreenResolver.currentTarget() ?? NSScreen.main
        targetScreen = screen
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
        let finalFrame = QuickTerminalPlacement.frame(visibleFrame: visible)
        let panel = ensurePanel()
        hosting?.rootView = makeRootView()
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if panel.isVisible { panel.setFrame(finalFrame, display: true); panel.makeKeyAndOrderFront(nil); return }
        if reduceMotion {
            panel.setFrame(finalFrame, display: true)
            panel.alphaValue = 0
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                panel.animator().alphaValue = 1
            }
        } else {
            panel.alphaValue = 1
            panel.setFrame(QuickTerminalPlacement.slideStart(finalFrame), display: true)
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.24
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                panel.animator().setFrame(finalFrame, display: true)
            }
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        let frame = panel.frame
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let finish: @Sendable () -> Void = { [weak self] in
            MainActor.assumeIsolated {
                // A show() during the animation keeps the panel; only close what is still fading out.
                guard let panel = self?.panel else { return }
                if reduceMotion ? panel.alphaValue < 0.05 : panel.frame.minY >= frame.minY + frame.height * 0.9 {
                    panel.orderOut(nil)
                    panel.alphaValue = 1
                }
            }
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = reduceMotion ? 0.12 : 0.18
            if reduceMotion {
                panel.animator().alphaValue = 0
            } else {
                panel.animator().setFrame(QuickTerminalPlacement.slideStart(frame), display: true)
            }
        }, completionHandler: finish)
        if session.isRunning { showBadge() }
    }

    func tearDown() {
        badgeTask?.cancel()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        hosting = nil
        hideBadge()
        badge?.contentView = nil
        badge = nil
        cancellables.removeAll()
    }

    // MARK: Pieces

    private func makeRootView() -> QuickTerminalView {
        QuickTerminalView(
            session: session, appearance: appearance(),
            onHide: { [weak self] in self?.hide() },
            onAddToShelf: { [weak self] in self?.addToShelf($0) },
            onPickDirectory: { [weak self] in self?.pickDirectory() })
    }

    private func ensurePanel() -> QuickTerminalPanel {
        if let panel { return panel }
        let size = QuickTerminalView.size
        let panel = QuickTerminalPanel(contentRect: NSRect(origin: .zero, size: size),
                                       styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.title = L10n.tr("Hızlı terminal")
        panel.onCancel = { [weak self] in self?.hide() }
        let hosting = NSHostingView(rootView: makeRootView())
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        self.hosting = hosting
        self.panel = panel
        return panel
    }

    private func pickDirectory() {
        let open = NSOpenPanel()
        open.canChooseDirectories = true
        open.canChooseFiles = false
        open.allowsMultipleSelection = false
        open.directoryURL = URL(fileURLWithPath: session.workingDirectory)
        open.prompt = L10n.tr("Seç")
        // The terminal panel must not vanish behind the picker.
        panel?.level = .normal
        open.begin { [weak self] response in
            MainActor.assumeIsolated {
                self?.panel?.level = .floating
                if response == .OK, let url = open.url { self?.session.setDirectory(url.path) }
                self?.panel?.makeKeyAndOrderFront(nil)
            }
        }
    }

    // MARK: Badge

    private func runningChanged(_ running: Bool) {
        guard !isVisible else { return }
        if running {
            showBadge()
        } else {
            // Finished while hidden: show the outcome for a few seconds.
            showBadge()
            badgeTask?.cancel()
            badgeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(Self.badgeLinger))
                guard !Task.isCancelled else { return }
                self?.hideBadge()
            }
        }
    }

    private func showBadge() {
        let screen = targetScreen ?? IslandScreenResolver.currentTarget() ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 875)
        let badge = ensureBadge()
        let size = (badge.contentView as? NSHostingView<QuickTerminalBadgeView>)?.fittingSize ?? CGSize(width: 80, height: 24)
        let frame = CGRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 6, width: size.width, height: size.height)
        badge.setFrame(frame, display: true)
        badge.orderFrontRegardless()
    }

    private func hideBadge() {
        badge?.orderOut(nil)
    }

    private func ensureBadge() -> QuickTerminalBadgePanel {
        if let badge { return badge }
        let panel = QuickTerminalBadgePanel(contentRect: NSRect(x: 0, y: 0, width: 80, height: 24),
                                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.title = L10n.tr("Hızlı terminal")
        let hosting = NSHostingView(rootView: QuickTerminalBadgeView(session: session, onTap: { [weak self] in self?.show() }))
        panel.contentView = hosting
        badge = panel
        return panel
    }
}
