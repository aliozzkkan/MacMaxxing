import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

struct SettingsWindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableSettingsRegionView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

final class DraggableSettingsRegionView: NSView {
    private var initialMouseLocation: NSPoint?
    private var initialWindowOrigin: NSPoint?

    override var mouseDownCanMoveWindow: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        initialMouseLocation = NSEvent.mouseLocation
        initialWindowOrigin = window?.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let initialMouseLocation, let initialWindowOrigin else {
            return
        }

        let currentLocation = NSEvent.mouseLocation
        let delta = NSPoint(
            x: currentLocation.x - initialMouseLocation.x,
            y: currentLocation.y - initialMouseLocation.y
        )
        window.setFrameOrigin(
            NSPoint(
                x: initialWindowOrigin.x + delta.x,
                y: initialWindowOrigin.y + delta.y
            )
        )
    }

    override func mouseUp(with event: NSEvent) {
        initialMouseLocation = nil
        initialWindowOrigin = nil
    }
}
