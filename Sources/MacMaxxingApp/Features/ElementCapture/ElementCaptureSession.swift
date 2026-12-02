import AppKit
import ApplicationServices
import MacMaxxingCore
import SwiftUI

/// One interactive capture: a click-capturing overlay per display, four modes, a glass mode bar.
/// It only decides *what* to capture and hands the target to `onFinish`; it never reads pixels.
@MainActor
final class ElementCaptureSession {
    private var machine: CaptureStateMachine
    private let model: ElementCaptureOverlayModel
    private var windows: [CaptureOverlayWindow] = []
    private var overlays: [CaptureOverlayView] = []
    private var accessoryViews: [NSView] = []
    private var cards: [NSView] = []
    private var accessibilityTimer: Timer?
    private var screenObserver: NSObjectProtocol?

    private let onFinish: (CaptureTarget?) -> Void
    private let onShadowChanged: (Bool) -> Void
    private let onModeChanged: (ElementCaptureMode) -> Void

    private(set) var highlight: CaptureHighlight?
    private var elementSelection: ElementSelection<AXElementNode>?
    private var areaSelection: ElementCaptureAreaSelection?
    private var pickedWindow: PickedWindow?
    private var axGeneration = 0
    private let axQueue = DispatchQueue(label: "io.appnor.macmaxxing.element-capture.ax", qos: .userInteractive)
    private var lastPointer: CGPoint = .zero

    var mode: ElementCaptureMode { machine.mode }
    var includeWindowShadow: Bool { model.includeWindowShadow }

    init(mode: ElementCaptureMode, includeWindowShadow: Bool,
         onShadowChanged: @escaping (Bool) -> Void,
         onModeChanged: @escaping (ElementCaptureMode) -> Void,
         onFinish: @escaping (CaptureTarget?) -> Void) {
        machine = CaptureStateMachine(mode: mode)
        model = ElementCaptureOverlayModel(mode: mode, includeWindowShadow: includeWindowShadow,
                                           accessibilityGranted: AXIsProcessTrusted())
        self.onShadowChanged = onShadowChanged
        self.onModeChanged = onModeChanged
        self.onFinish = onFinish
    }

    // MARK: Lifecycle

    func start() {
        guard windows.isEmpty else { return }
        let pointer = NSEvent.mouseLocation
        var keyWindow: CaptureOverlayWindow?
        for screen in NSScreen.screens {
            let window = CaptureOverlayWindow(screen: screen)
            let view = CaptureOverlayView(session: self, frame: NSRect(origin: .zero, size: screen.frame.size))
            window.contentView = view
            install(accessories: window, screen: screen, in: view)
            window.orderFrontRegardless()
            windows.append(window)
            overlays.append(view)
            if screen.frame.contains(pointer) { keyWindow = window }
        }
        NSApp.activate(ignoringOtherApps: true)
        let key = keyWindow ?? windows.first
        key?.makeKeyAndOrderFront(nil)
        key?.makeFirstResponder(key?.contentView)
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.finish(with: nil) } }
        accessibilityTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshAccessibility() }
        }
        accessibilityTimer?.tolerance = 0.3
        updateCards()
        pointerMoved(to: CaptureSystem.pointerLocation())
    }

    private func install(accessories window: CaptureOverlayWindow, screen: NSScreen, in view: NSView) {
        let bar = NSHostingView(rootView: ElementCaptureModeBar(
            model: model,
            onSelect: { [weak self] in self?.select(mode: $0) },
            onShadowChange: { [weak self] value in
                self?.model.includeWindowShadow = value
                self?.onShadowChanged(value)
            },
            onCancel: { [weak self] in self?.handle(.escape) }))
        let barSize = bar.fittingSize
        let visible = screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        bar.frame = NSRect(x: (screen.frame.width - barSize.width) / 2, y: visible.minY + 28,
                           width: barSize.width, height: barSize.height)
        view.addSubview(bar)
        accessoryViews.append(bar)

    }

    private func finish(with target: CaptureTarget?) {
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        axGeneration += 1
        for window in windows { window.orderOut(nil); window.contentView = nil; window.close() }
        windows = []
        overlays = []
        accessoryViews = []
        cards = []
        onFinish(target)
    }

    func cancel() {
        guard !windows.isEmpty else { return }
        finish(with: nil)
    }

    private func refreshAccessibility() {
        let trusted = AXIsProcessTrusted()
        if trusted != model.accessibilityGranted { model.accessibilityGranted = trusted }
        updateCards()
    }

    /// The explanation card exists only while Element mode lacks Accessibility; otherwise it would take clicks.
    private func updateCards() {
        let shouldShow = machine.mode == .element && !model.accessibilityGranted && !windows.isEmpty
        if !shouldShow {
            cards.forEach { $0.removeFromSuperview() }
            cards = []
            return
        }
        guard cards.isEmpty else { return }
        for overlay in overlays {
            let card = NSHostingView(rootView: ElementCaptureAccessibilityCard(
                onGrant: { FeatureRequirement.accessibility.request() },
                onUseWindow: { [weak self] in self?.select(mode: .window) }))
            let size = card.fittingSize
            card.frame = NSRect(x: (overlay.bounds.width - size.width) / 2, y: (overlay.bounds.height - size.height) / 2,
                                width: size.width, height: size.height)
            overlay.addSubview(card)
            cards.append(card)
        }
    }

    // MARK: Keys and modes

    func handle(_ key: CaptureKey) {
        let effect = machine.send(key: key)
        apply(effect)
    }

    func select(mode: ElementCaptureMode) {
        apply(machine.select(mode: mode))
    }

    private func apply(_ effect: CaptureEffect) {
        switch effect {
        case .cancel: finish(with: nil)
        case .modeChanged(let mode):
            model.mode = mode
            onModeChanged(mode)
            areaSelection = nil
            pickedWindow = nil
            elementSelection = nil
            highlight = nil
            refreshAccessibility()
            updateCards()
            overlays.forEach { $0.window?.invalidateCursorRects(for: $0) }
            pointerMoved(to: lastPointer == .zero ? CaptureSystem.pointerLocation() : lastPointer)
        case .selectParent:
            if elementSelection?.up() == true { updateElementHighlight() }
        case .selectChild:
            if elementSelection?.down() == true { updateElementHighlight() }
        case .none, .commit: break
        }
    }

    // MARK: Pointer

    func pointerMoved(to point: CGPoint) {
        lastPointer = point
        guard machine.isActive else { return }
        switch machine.mode {
        case .element: queryElement(at: point)
        case .window: updateWindow(at: point)
        case .display: updateDisplay(at: point)
        case .area: break
        }
    }

    func pointerDown(at point: CGPoint) {
        guard machine.isActive else { return }
        lastPointer = point
        if machine.mode == .area {
            machine.beginDrag()
            areaSelection = ElementCaptureAreaSelection(start: point)
            updateAreaHighlight()
        }
    }

    func pointerDragged(to point: CGPoint, shift: Bool, space: Bool) {
        guard machine.isActive, machine.mode == .area, areaSelection != nil else { return }
        areaSelection?.update(to: point, shift: shift, space: space)
        updateAreaHighlight()
    }

    func pointerUp(at point: CGPoint) {
        guard machine.isActive else { return }
        switch machine.mode {
        case .area:
            guard let selection = areaSelection, !selection.isDegenerate else {
                // A plain click without a drag selects nothing.
                areaSelection = nil
                highlight = nil
                machine.select(mode: .area)
                redraw()
                return
            }
            commit(.rect(selection.rect))
        case .element:
            guard model.accessibilityGranted, let frame = elementSelection?.current.frame else { return }
            commit(.rect(frame))
        case .window:
            guard let window = pickedWindow else { return }
            commit(.window(window))
        case .display:
            guard let display = CaptureGeometry.display(containing: point, in: CaptureSystem.displays()) else { return }
            commit(.display(display))
        }
    }

    private func commit(_ target: CaptureTarget) {
        guard machine.click() == .commit else { return }
        finish(with: target)
    }

    // MARK: Highlights

    private func queryElement(at point: CGPoint) {
        guard model.accessibilityGranted else {
            highlight = nil
            redraw()
            return
        }
        axGeneration += 1
        let generation = axGeneration
        let windows = CaptureSystem.windowList()
        let ownPID = CaptureSystem.ownPID
        axQueue.async { [weak self] in
            let node = AXElementNode.element(at: point, windows: windows, ownPID: ownPID)
            // Warm the frame off the main thread; later reads on the main thread hit the same element.
            _ = node?.frame
            nonisolated(unsafe) let found = node
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.axGeneration == generation, self.machine.isActive,
                          self.machine.mode == .element else { return }
                    self.elementSelection = found.map { ElementSelection(leaf: $0) }
                    self.updateElementHighlight()
                }
            }
        }
    }

    private func updateElementHighlight() {
        guard let node = elementSelection?.current, let frame = node.frame else {
            highlight = nil
            redraw()
            return
        }
        let name = ElementRoleNames.title(for: node.role)
        highlight = CaptureHighlight(rect: frame, label: "\(name) · \(ElementRoleNames.sizeText(frame.size))")
        redraw()
    }

    private func updateWindow(at point: CGPoint) {
        pickedWindow = WindowPicker.window(at: point, in: CaptureSystem.windowList(), ownPID: CaptureSystem.ownPID)
        if let window = pickedWindow {
            let name = window.title.isEmpty ? window.ownerName : "\(window.ownerName) — \(window.title)"
            highlight = CaptureHighlight(rect: window.frame, label: "\(name) · \(ElementRoleNames.sizeText(window.frame.size))")
        } else {
            highlight = nil
        }
        redraw()
    }

    private func updateDisplay(at point: CGPoint) {
        if let display = CaptureGeometry.display(containing: point, in: CaptureSystem.displays()) {
            let pixels = CaptureGeometry.pixelSize(of: display)
            highlight = CaptureHighlight(rect: display.frame, label: "\(L10n.tr("Ekran")) · \(ElementRoleNames.sizeText(pixels)) px")
        } else {
            highlight = nil
        }
        redraw()
    }

    private func updateAreaHighlight() {
        guard let selection = areaSelection else { return }
        let rect = selection.rect
        highlight = CaptureHighlight(rect: rect, label: ElementRoleNames.sizeText(rect.size))
        redraw()
    }

    private func redraw() {
        overlays.forEach { $0.needsDisplay = true }
    }
}
