import AppKit
import SwiftUI

enum RenderTestSupportError: Error {
    case bitmapCreationFailed
}

@MainActor
func renderTestBitmap(
    _ view: AnyView,
    size: NSSize,
    scale: CGFloat = 2,
    appearance: NSAppearance? = nil,
    settleSeconds: TimeInterval = 0
) throws -> NSBitmapImageRep {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    if let appearance { host.appearance = appearance }
    host.frame = NSRect(origin: .zero, size: size)
    host.wantsLayer = true
    host.layer?.backgroundColor = NSColor.clear.cgColor
    host.layer?.contentsScale = scale
    var window: NSWindow?
    if settleSeconds > 0 {
        let surface = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                               styleMask: .borderless, backing: .buffered, defer: false)
        surface.isReleasedWhenClosed = false
        surface.appearance = appearance
        surface.contentView = host
        surface.orderFront(nil)
        window = surface
        RunLoop.main.run(until: Date().addingTimeInterval(settleSeconds))
    }
    defer { window?.orderOut(nil); window?.close() }
    host.layoutSubtreeIfNeeded()
    host.displayIfNeeded()

    guard let representation = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(ceil(size.width * scale)),
        pixelsHigh: Int(ceil(size.height * scale)),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bitmapFormat: [],
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw RenderTestSupportError.bitmapCreationFailed
    }
    representation.size = size
    host.cacheDisplay(in: host.bounds, to: representation)
    return representation
}
