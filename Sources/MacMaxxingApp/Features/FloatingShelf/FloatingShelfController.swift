import AppKit
import MacMaxxingCore
import SwiftUI

private final class FloatingShelfPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Owns the small glass panel: shows it under the pointer, hides it again and forwards drops.
@MainActor
final class FloatingShelfController {
    static let autoHideDelay: TimeInterval = 3

    let state = FloatingShelfState()
    private let model: IslandModel
    private let addFiles: ([URL]) -> Void
    private let addText: (String) -> Void
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    init(model: IslandModel = .shared, addFiles: @escaping ([URL]) -> Void, addText: @escaping (String) -> Void) {
        self.model = model
        self.addFiles = addFiles
        self.addText = addText
    }

    var isVisible: Bool { panel?.isVisible == true }

    /// Shows the panel under `pointer` (Cocoa screen coordinates).
    func show(at pointer: CGPoint) {
        cancelAutoHide()
        model.reloadShelf()
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = FloatingShelfPlacement.frame(pointer: pointer, visibleFrame: visible)
        let panel = ensurePanel()
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
    }

    /// Opens the panel near the pointer without any drag (palette command or hotkey).
    func showAtPointer() {
        state.isPinned = true
        show(at: NSEvent.mouseLocation)
    }

    func hide() {
        cancelAutoHide()
        panel?.orderOut(nil)
        state.isDropTargeted = false
        state.isPinned = false
    }

    func tearDown() {
        hide()
        panel?.contentView = nil
        panel = nil
        state.isPinned = false
    }

    /// The drag that opened the panel finished somewhere else: hide after a short wait.
    func dragEnded() {
        guard isVisible else { return }
        scheduleAutoHide(after: Self.autoHideDelay)
    }

    func scheduleAutoHide(after delay: TimeInterval) {
        cancelAutoHide()
        guard isVisible else { return }
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.autoHideTick()
        }
    }

    private func autoHideTick() {
        guard isVisible, !state.isPinned else { return }
        if let panel, panel.frame.contains(NSEvent.mouseLocation) {
            scheduleAutoHide(after: 1.5)
            return
        }
        hide()
    }

    private func cancelAutoHide() {
        hideTask?.cancel()
        hideTask = nil
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        cancelAutoHide()
        FloatingShelfDropReader.read(providers) { [weak self] urls, texts in
            guard let self else { return }
            if !urls.isEmpty { self.addFiles(urls) }
            for text in texts { self.addText(text) }
            self.model.reloadShelf()
            if !self.state.isPinned { self.scheduleAutoHide(after: 4) }
        }
        return providers.contains { provider in
            FloatingShelfDropReader.acceptedTypes.contains { provider.hasItemConformingToTypeIdentifier($0.identifier) }
        }
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let size = FloatingShelfPlacement.panelSize
        let panel = FloatingShelfPanel(contentRect: NSRect(origin: .zero, size: size),
                                       styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = true
        panel.title = L10n.tr("Yüzen raf")
        let root = FloatingShelfPanelView(model: model, state: state,
                                          onClose: { [weak self] in self?.hide() },
                                          onDrop: { [weak self] providers in self?.handleDrop(providers) ?? false })
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        self.panel = panel
        return panel
    }
}

/// Watches system-wide drags and reports a shake. Global monitors only observe; no permission needed.
@MainActor
final class FloatingShelfMonitor {
    var requiredReversals: Int {
        didSet { detector.requiredReversals = requiredReversals }
    }
    var onShake: (CGPoint) -> Void = { _ in }
    var onDragEnd: () -> Void = {}

    private var detector: DragShakeDetector
    private var monitors: [Any] = []
    private var baseChangeCount = 0
    private var dragCarriesContent = false
    private var isDragging = false
    private let dragPasteboard: NSPasteboard

    init(requiredReversals: Int, dragPasteboard: NSPasteboard = NSPasteboard(name: .drag)) {
        self.requiredReversals = requiredReversals
        self.detector = DragShakeDetector(requiredReversals: requiredReversals)
        self.dragPasteboard = dragPasteboard
    }

    var isRunning: Bool { !monitors.isEmpty }

    func start() {
        guard monitors.isEmpty else { return }
        let down = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseDown() }
        }
        let dragged = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] event in
            let time = event.timestamp
            let location = NSEvent.mouseLocation
            MainActor.assumeIsolated { self?.mouseDragged(at: location, time: time) }
        }
        let up = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            MainActor.assumeIsolated { self?.mouseUp() }
        }
        monitors = [down, dragged, up].compactMap { $0 }
    }

    func stop() {
        for monitor in monitors { NSEvent.removeMonitor(monitor) }
        monitors.removeAll()
        resetDrag()
    }

    private func mouseDown() {
        resetDrag()
        baseChangeCount = dragPasteboard.changeCount
    }

    private func mouseDragged(at location: CGPoint, time: TimeInterval) {
        if !isDragging {
            // A real drag-and-drop session rewrites the drag pasteboard; a plain mouse drag does not.
            guard dragPasteboard.changeCount != baseChangeCount, Self.carriesContent(dragPasteboard) else { return }
            isDragging = true
            dragCarriesContent = true
        }
        guard dragCarriesContent else { return }
        if detector.feed(location, at: time) { onShake(location) }
    }

    private func mouseUp() {
        let wasDragging = isDragging
        resetDrag()
        if wasDragging { onDragEnd() }
    }

    private func resetDrag() {
        detector.reset()
        isDragging = false
        dragCarriesContent = false
    }

    /// File URLs, links or text.
    static func carriesContent(_ pasteboard: NSPasteboard) -> Bool {
        guard let types = pasteboard.types else { return false }
        let accepted: Set<NSPasteboard.PasteboardType> = [.fileURL, .URL, .string, NSPasteboard.PasteboardType("NSFilenamesPboardType")]
        return types.contains { accepted.contains($0) }
    }
}
