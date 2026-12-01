import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

enum RenderTestSupportError: Error {
    case bitmapCreationFailed
}

@MainActor
func renderTestBitmap(
    _ view: AnyView,
    size: NSSize,
    scale: CGFloat = 2
) throws -> NSBitmapImageRep {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = NSRect(origin: .zero, size: size)
    host.wantsLayer = true
    host.layer?.backgroundColor = NSColor.clear.cgColor
    host.layer?.contentsScale = scale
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

/// Real dashboard tile size for a grid size, from `NotchPanelLayout` metrics.
func renderTestDashboardFrameSize(for size: AppWidgetSize) -> NSSize {
    let span = WidgetGridLayout.span(for: size)
    let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
    let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
    return NSSize(
        width: CGFloat(span.columns) * unit + CGFloat(max(0, span.columns - 1)) * gap,
        height: CGFloat(span.rows) * unit + CGFloat(max(0, span.rows - 1)) * gap
    )
}

/// Shared foreground predicate for render checks: an opaque pixel brighter than the
/// neutral card surface (text, symbols, controls, chart strokes, accent fills).
func renderTestIsForegroundPixel(_ color: NSColor?) -> Bool {
    guard let color = color?.usingColorSpace(.deviceRGB) else { return false }
    return color.alphaComponent > 0.5
        && max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36
}

/// Counts foreground pixels inside a region given as fractions (0...1) of the image.
func renderTestForegroundPixelCount(
    _ image: NSBitmapImageRep,
    xRange: ClosedRange<Double> = 0...1,
    yRange: ClosedRange<Double> = 0...1
) -> Int {
    let width = Double(image.pixelsWide), height = Double(image.pixelsHigh)
    var count = 0
    for y in Int(yRange.lowerBound * height)..<Int(yRange.upperBound * height) {
        for x in Int(xRange.lowerBound * width)..<Int(xRange.upperBound * width)
        where renderTestIsForegroundPixel(image.colorAt(x: x, y: y)) {
            count += 1
        }
    }
    return count
}

/// Counts foreground pixels inside the `safeContentInset` band on any edge of a real-size
/// dashboard tile. The outer 2 pt border stroke is excluded.
func renderTestForegroundPixelsOutsideSafeInset(_ image: NSBitmapImageRep, size: AppWidgetSize) -> Int {
    let scale = CGFloat(image.pixelsWide) / renderTestDashboardFrameSize(for: size).width
    let inset = Int((WidgetSurfaceMetrics.safeContentInset(for: size) * scale).rounded(.down))
    let border = Int((2 * scale).rounded(.up))
    var count = 0
    for y in border..<(image.pixelsHigh - border) {
        for x in border..<(image.pixelsWide - border)
        where (x < inset || x >= image.pixelsWide - inset || y < inset || y >= image.pixelsHigh - inset)
            && renderTestIsForegroundPixel(image.colorAt(x: x, y: y)) {
            count += 1
        }
    }
    return count
}
