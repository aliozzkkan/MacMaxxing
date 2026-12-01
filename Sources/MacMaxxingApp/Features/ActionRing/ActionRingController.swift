import AppKit
import Carbon
import MacMaxxingCore
import SwiftUI

private final class ActionRingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the ring window and drives it from the hotkey and a light pointer poll (no extra permissions needed).
@MainActor
final class ActionRingController {
    let model = ActionRingModel()
    private let context: FeatureContext
    private let store: ActionRingStore
    private var interaction = ActionRingInteraction()
    private var slots: [ActionRingResolvedSlot] = []
    private var center = CGPoint.zero
    private var panel: NSPanel?
    private var pollTimer: Timer?
    private var escapeWasDown = false
    private var mouseWasDown = false
    private var hideToken = 0

    init(context: FeatureContext) {
        self.context = context
        self.store = ActionRingStore(store: FeatureDefaults(featureID: ActionRingFeature.featureID, defaults: context.defaults))
    }

    var isVisible: Bool { interaction.isOpen }

    // MARK: Hotkey

    func hotkeyPressed() {
        guard !interaction.isOpen else {
            apply(interaction.press())
            return
        }
        prepare()
        apply(interaction.press())
    }

    func hotkeyReleased() {
        updatePointer()
        apply(interaction.release())
    }

    /// Palette command: open pinned at the pointer.
    func showPinned() {
        guard !interaction.isOpen else { return }
        prepare()
        apply(interaction.openPinned())
    }

    func tearDown() {
        stopPolling()
        interaction = ActionRingInteraction()
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        model.isShown = false
    }

    // MARK: Flow

    private func prepare() {
        slots = ActionRingResolver.resolve(slotIDs: store.slotIDs, commands: context.allPaletteCommands(),
                                           runBuiltin: { [weak self] in self?.runBuiltin($0) })
        interaction = ActionRingInteraction(itemCount: slots.count, pinsOnTap: store.pinOnTap)
        model.items = slots.map(\.item)
        model.highlighted = nil
    }

    private func apply(_ outcome: ActionRingInteraction.Outcome) {
        switch outcome {
        case .none:
            break
        case .open:
            guard !slots.isEmpty else { interaction = ActionRingInteraction(); return }
            show()
        case .pin:
            panel?.ignoresMouseEvents = false
        case .run(let index):
            let run = slots.indices.contains(index) ? slots[index].run : nil
            hide()
            if let run { DispatchQueue.main.async { run() } }
        case .close:
            hide()
        }
        if interaction.phase == .pinned { panel?.ignoresMouseEvents = false }
    }

    private func show() {
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        center = ActionRingGeometry.clampedCenter(desired: pointer, in: area, count: slots.count)
        let size = ActionRingGeometry.windowSize(count: slots.count)
        let frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                           width: size.width, height: size.height)
        hideToken += 1
        let panel = ensurePanel()
        panel.ignoresMouseEvents = interaction.phase != .pinned
        panel.setFrame(frame, display: true)
        model.isShown = false
        panel.orderFrontRegardless()
        DispatchQueue.main.async { [weak self] in self?.model.isShown = true }
        escapeWasDown = Self.isEscapeDown()
        mouseWasDown = NSEvent.pressedMouseButtons & 1 != 0
        startPolling()
    }

    private func hide() {
        stopPolling()
        model.isShown = false
        model.highlighted = nil
        hideToken += 1
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, self.hideToken == token else { return }
            self.panel?.orderOut(nil)
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = ActionRingPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                    backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: ActionRingHostView(model: model, onClick: { [weak self] in self?.clickInside() }))
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView = host
        self.panel = panel
        return panel
    }

    // MARK: Polling

    private func startPolling() {
        stopPolling()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func poll() {
        guard interaction.isOpen else { stopPolling(); return }
        updatePointer()
        let escapeDown = Self.isEscapeDown()
        if escapeDown, !escapeWasDown { apply(interaction.escape()) }
        escapeWasDown = escapeDown
        let mouseDown = NSEvent.pressedMouseButtons & 1 != 0
        if mouseDown, !mouseWasDown, interaction.isOpen, let panel, !panel.frame.contains(NSEvent.mouseLocation) {
            apply(interaction.clickOutside())
        }
        mouseWasDown = mouseDown
    }

    private func updatePointer() {
        guard interaction.isOpen else { return }
        let mouse = NSEvent.mouseLocation
        let offset = CGPoint(x: mouse.x - center.x, y: center.y - mouse.y)
        if interaction.pointerMoved(to: offset) {
            model.highlighted = interaction.highlighted
            if interaction.highlighted != nil {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    private func clickInside() {
        updatePointer()
        apply(interaction.click())
    }

    private static func isEscapeDown() -> Bool {
        CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Escape))
    }

    // MARK: Built-ins

    private func runBuiltin(_ builtin: ActionRingBuiltin) {
        switch builtin {
        case .palette: context.showCommandPalette()
        case .island: context.openIsland(nil)
        case .playPause: SystemMediaControlService.send(.playPause, preferredAppName: nil)
        case .next: SystemMediaControlService.send(.next, preferredAppName: nil)
        case .previous: SystemMediaControlService.send(.previous, preferredAppName: nil)
        }
    }
}
