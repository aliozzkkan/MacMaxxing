import AppKit
import SwiftUI

private struct WindowSnapPreviewView: View {
    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        content
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
            .padding(1)
    }

    @ViewBuilder
    private var content: some View {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            shape.fill(Color(white: 0.16, opacity: 0.92))
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            AppGlassMaterialView()
        }
    }
}

/// Click-through translucent rectangle that shows where a dragged window will land.
@MainActor
final class WindowSnapPreview {
    private var panel: NSPanel?

    func show(frame: CGRect) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let panel = self.panel ?? makePanel(initial: frame)
        if self.panel == nil {
            self.panel = panel
            panel.alphaValue = reduceMotion ? 1 : 0
            panel.orderFrontRegardless()
            if !reduceMotion {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.15
                    panel.animator().alphaValue = 1
                }
            }
            return
        }
        guard panel.frame != frame else { return }
        panel.setFrame(frame, display: true, animate: !reduceMotion)
        panel.orderFrontRegardless()
    }

    func hide() {
        guard let panel else { return }
        self.panel = nil
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { panel.orderOut(nil) } })
    }

    private func makePanel(initial: CGRect) -> NSPanel {
        let panel = NSPanel(contentRect: initial, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.contentView = NSHostingView(rootView: WindowSnapPreviewView())
        return panel
    }
}

/// Watches global mouse events; when a window is dragged to a screen edge it previews the target
/// and snaps on mouse-up. "A window is moving" is detected by comparing the focused window's frame
/// between drag events, so plain text selections or file drags never trigger it.
@MainActor
final class WindowSnapDragMonitor {
    private let service: WindowSnapService
    private let preview = WindowSnapPreview()
    private var monitor: Any?
    private var baseline: CGRect?
    private var baselineTaken = false
    private var dragging = false
    private var zone: WindowSnapAction?
    private var lastCheck = Date.distantPast

    init(service: WindowSnapService = .shared) { self.service = service }

    var isRunning: Bool { monitor != nil }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.handle(type) }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        reset()
    }

    private func reset() {
        baseline = nil
        baselineTaken = false
        dragging = false
        zone = nil
        preview.hide()
    }

    private func handle(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            reset()
        case .leftMouseDragged:
            drag()
        case .leftMouseUp:
            finish()
        default:
            break
        }
    }

    private func drag() {
        guard !NSApp.isActive, service.isTrusted else { return }
        let now = Date()
        guard now.timeIntervalSince(lastCheck) >= 0.04 else { return }
        lastCheck = now
        let pointer = NSEvent.mouseLocation

        if !baselineTaken {
            baselineTaken = true
            if let frame = service.focusedWindowFrame(), frame.insetBy(dx: -8, dy: -8).contains(pointer) {
                baseline = frame
            }
            return
        }
        guard let baseline else { return }
        if !dragging {
            guard let current = service.focusedWindowFrame(),
                  abs(current.width - baseline.width) < 2, abs(current.height - baseline.height) < 2,
                  abs(current.minX - baseline.minX) + abs(current.minY - baseline.minY) > 4 else { return }
            dragging = true
        }

        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(pointer) }
        let candidate = screen.flatMap { WindowSnapZones.action(pointer: pointer, screenFrame: $0.frame) }
        zone = candidate
        if let candidate, let screen {
            preview.show(frame: candidate.frame(in: screen.visibleFrame, current: baseline, gap: service.gap))
        } else {
            preview.hide()
        }
    }

    private func finish() {
        let action = dragging ? zone : nil
        let original = baseline
        reset()
        guard let action else { return }
        // Let the window server finish the drag before the window is moved again.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [service] in
            _ = service.perform(action, originalFrameOverride: original)
        }
    }
}
