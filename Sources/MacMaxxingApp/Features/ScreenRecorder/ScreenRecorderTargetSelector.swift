import MacMaxxingCore
import AppKit
@preconcurrency import ScreenCaptureKit
import SwiftUI

extension NSScreen {
    var recordingDisplayID: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    static func screen(forDisplayID id: UInt32) -> NSScreen? {
        NSScreen.screens.first { $0.recordingDisplayID == id }
    }

    static var underPointer: NSScreen? {
        let point = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }
}

/// Real target resolution: pointer display, the system window picker and the dragged-area overlay.
@MainActor
final class SystemRecordingTargetSelector: NSObject, ScreenRecordingTargetSelecting {
    private var overlay: AreaSelectionOverlayController?
    private var pickerContinuation: CheckedContinuation<ResolvedRecordingTarget?, Never>?
    private var pickerObserving = false

    func resolve(_ target: ScreenRecordingTarget) async throws -> ResolvedRecordingTarget? {
        switch target {
        case .display(let id):
            guard let id = id ?? NSScreen.underPointer?.recordingDisplayID else {
                throw ScreenRecordingError(message: L10n.tr("Ekran bulunamadı."))
            }
            return .display(id: id)
        case .area:
            let controller = AreaSelectionOverlayController()
            overlay = controller
            defer { overlay = nil }
            guard let selection = await controller.run() else { return nil }
            return .area(displayID: selection.displayID, rect: selection.displayRect)
        case .window:
            return await pickWindow()
        }
    }

    func cancelSelection() {
        overlay?.cancel()
        finishPicker(with: nil)
    }

    func scale(for target: ResolvedRecordingTarget) -> CGFloat {
        switch target {
        case .display(let id), .area(let id, _):
            return NSScreen.screen(forDisplayID: id)?.backingScaleFactor ?? 2
        case .window(let object, _):
            return CGFloat((object as? SCContentFilter)?.pointPixelScale ?? 2)
        }
    }

    // MARK: Window picker

    private func pickWindow() async -> ResolvedRecordingTarget? {
        await withCheckedContinuation { continuation in
            pickerContinuation?.resume(returning: nil)
            pickerContinuation = continuation
            let picker = SCContentSharingPicker.shared
            var configuration = SCContentSharingPickerConfiguration()
            configuration.allowedPickerModes = .singleWindow
            picker.defaultConfiguration = configuration
            picker.maximumStreamCount = 1
            if !pickerObserving {
                picker.add(self)
                pickerObserving = true
            }
            picker.isActive = true
            picker.present()
        }
    }

    private func finishPicker(with target: ResolvedRecordingTarget?) {
        guard let continuation = pickerContinuation else { return }
        pickerContinuation = nil
        let picker = SCContentSharingPicker.shared
        picker.isActive = false
        if pickerObserving {
            picker.remove(self)
            pickerObserving = false
        }
        continuation.resume(returning: target)
    }
}

extension SystemRecordingTargetSelector: SCContentSharingPickerObserver {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor in self.finishPicker(with: nil) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let filter = filter
        Task { @MainActor in
            var title = ""
            if #available(macOS 15.2, *) { title = filter.includedWindows.first?.title ?? "" }
            self.finishPicker(with: .window(filter: filter, title: title))
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.finishPicker(with: nil) }
    }
}

// MARK: - Area selection overlay

struct AreaSelection {
    let displayID: UInt32
    /// Display points, top-left origin.
    let displayRect: CGRect
}

/// Dims every display; the user drags a rectangle. Esc or a click without a drag cancels.
@MainActor
final class AreaSelectionOverlayController {
    private var windows: [AreaSelectionWindow] = []
    private var continuation: CheckedContinuation<AreaSelection?, Never>?

    func run() async -> AreaSelection? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            for screen in NSScreen.screens {
                let window = AreaSelectionWindow(screen: screen)
                window.selectionView.onFinish = { [weak self, weak screen] rect in
                    guard let self, let screen else { return }
                    self.finish(rect: rect, on: screen)
                }
                windows.append(window)
                window.orderFrontRegardless()
            }
            NSApp.activate(ignoringOtherApps: true)
            (windows.first { $0.screen === NSScreen.underPointer } ?? windows.first)?.makeKeyAndOrderFront(nil)
            NSCursor.crosshair.push()
        }
    }

    func cancel() { complete(with: nil) }

    private func finish(rect: CGRect?, on screen: NSScreen) {
        guard let rect, let valid = ScreenRecordingGeometry.validatedArea(rect, in: screen.frame),
              let id = screen.recordingDisplayID else { return complete(with: nil) }
        complete(with: AreaSelection(displayID: id,
                                     displayRect: ScreenRecordingGeometry.displayRect(fromCocoa: valid, screenFrame: screen.frame)))
    }

    private func complete(with selection: AreaSelection?) {
        guard let continuation else { return }
        self.continuation = nil
        NSCursor.pop()
        let closing = windows
        windows = []
        closing.forEach { $0.orderOut(nil) }
        continuation.resume(returning: selection)
    }
}

private final class AreaSelectionWindow: NSWindow {
    let selectionView: AreaSelectionView

    init(screen: NSScreen) {
        selectionView = AreaSelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = selectionView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { selectionView.onFinish(nil) }
}

private final class AreaSelectionView: NSView {
    var onFinish: (CGRect?) -> Void = { _ in }
    private var anchor: CGPoint?
    private var current: CGPoint?
    private var label: NSHostingView<AreaSizeLabel>?

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private var selection: CGRect? {
        guard let anchor, let current else { return nil }
        return ScreenRecordingGeometry.normalizedRect(from: anchor, to: current)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onFinish(nil) } else { super.keyDown(with: event) }
    }

    override func mouseDown(with event: NSEvent) {
        anchor = convert(event.locationInWindow, from: nil)
        current = anchor
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        needsDisplay = true
        updateLabel()
    }

    override func mouseUp(with event: NSEvent) {
        current = convert(event.locationInWindow, from: nil)
        guard let rect = selection, let window else { return onFinish(nil) }
        // Local view points to Cocoa screen coordinates.
        onFinish(rect.offsetBy(dx: window.frame.minX, dy: window.frame.minY))
    }

    override func draw(_ dirtyRect: NSRect) {
        let dim = NSBezierPath(rect: bounds)
        if let rect = selection, rect.width > 0, rect.height > 0 {
            dim.append(NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3))
            dim.windingRule = .evenOdd
        }
        NSColor.black.withAlphaComponent(0.38).setFill()
        dim.fill()
        if let rect = selection, rect.width > 0, rect.height > 0 {
            let border = NSBezierPath(roundedRect: rect.insetBy(dx: -0.5, dy: -0.5), xRadius: 3, yRadius: 3)
            NSColor.white.withAlphaComponent(0.9).setStroke()
            border.lineWidth = 1.2
            border.stroke()
        }
    }

    private func updateLabel() {
        guard let rect = selection else { return }
        let text = AreaSizeLabel(width: Int(rect.width), height: Int(rect.height))
        let host: NSHostingView<AreaSizeLabel>
        if let label {
            host = label
            host.rootView = text
        } else {
            host = NSHostingView(rootView: text)
            addSubview(host)
            label = host
        }
        let size = host.fittingSize
        var origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - size.height - 8)
        if origin.y < 8 { origin.y = rect.maxY + 8 }
        origin.x = min(max(8, origin.x), bounds.width - size.width - 8)
        host.frame = NSRect(origin: origin, size: size)
    }
}

/// Small glass capsule with the live selection size.
struct AreaSizeLabel: View {
    let width: Int
    let height: Int
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(verbatim: "\(width) × \(height)")
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background { surface }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
            .padding(2)
            .preferredColorScheme(.dark)
            .accessibilityLabel(L10n.tr("Seçim boyutu \(width) × \(height)"))
    }

    @ViewBuilder private var surface: some View {
        if reduceTransparency {
            Color(white: 0.14)
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Capsule())
        } else {
            AppGlassMaterialView()
        }
    }
}
