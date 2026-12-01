import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Renders a native detail inside the popup chrome in the glass dark / glass light look and checks
/// text contrast against the surface. `NSVisualEffectView` is transparent offscreen, so a flat
/// backdrop stands in for the blurred desktop.
@MainActor
enum GlassDetailCheck {
    static let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))

    enum Look: String, CaseIterable {
        case glassDark, glassLight
        var isLight: Bool { self == .glassLight }
    }

    static func render(_ name: String, look: Look, content: AnyView, entry: OfficialDetailEntry = OfficialDetailEntry(make: { _ in AnyView(EmptyView()) })) throws -> NSBitmapImageRep {
        let backdrop = look.isLight ? Color(white: 0.9) : Color(white: 0.12)
        let view = OfficialDetailSurface(entry: entry, content: content)
            .frame(width: size.width, height: size.height)
            .background(backdrop)
            .environment(\.widgetCardSurfaceStyle, .glass)
            .environment(\.widgetPanelIsLight, look.isLight)
            .environment(\.colorScheme, look.isLight ? .light : .dark)
        let image = try renderTestBitmap(AnyView(view), size: size)
        if let path = ProcessInfo.processInfo.environment["MACMAXXING_OFFICIAL_DETAIL_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try image.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("\(name)-\(look.rawValue).png"), options: .atomic)
        }
        return image
    }

    private static func luminance(_ c: NSColor) -> Double {
        func lin(_ v: CGFloat) -> Double { let v = Double(v); return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.redComponent) + 0.7152 * lin(c.greenComponent) + 0.0722 * lin(c.blueComponent)
    }

    /// Asserts the detail drew text-like ink with real contrast against the surface, in the right polarity.
    static func assertContrast(_ image: NSBitmapImageRep, look: Look, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        // Surface sample: the left margin of the popup, beside every control.
        let surface = image.colorAt(x: 12, y: image.pixelsHigh / 2)?.usingColorSpace(.deviceRGB) ?? .gray
        let surfaceL = luminance(surface)
        var strong = 0   // contrast >= 4.5 against the surface
        var inverted = 0 // ink of the wrong polarity (white on light / black on dark) that is also strong
        for y in stride(from: 0, to: image.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: image.pixelsWide, by: 2) {
                guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.9 else { continue }
                let l = luminance(c)
                let ratio = (max(l, surfaceL) + 0.05) / (min(l, surfaceL) + 0.05)
                guard ratio >= 4.5 else { continue }
                strong += 1
                if look.isLight ? l > surfaceL : l < surfaceL { inverted += 1 }
            }
        }
        XCTAssertGreaterThan(strong, 150, "\(name) \(look.rawValue): no readable text against the glass surface", file: file, line: line)
        XCTAssertLessThan(inverted, strong / 3, "\(name) \(look.rawValue): text uses the wrong polarity", file: file, line: line)
        if look.isLight {
            XCTAssertGreaterThan(surfaceL, 0.55, "\(name): light glass surface is not light", file: file, line: line)
        } else {
            XCTAssertLessThan(surfaceL, 0.2, "\(name): dark glass surface is not dark", file: file, line: line)
        }
    }
}
