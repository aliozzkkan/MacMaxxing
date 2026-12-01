import AppKit
import SwiftUI

// Liquid Glass: the artwork's dominant colour accents media controls only (scrubber fill, play
// button, waveform). It never reaches the card surface (AGENTS.md: surface = widgetSurfaceColor).

/// Pure colour extraction, unit tested.
public enum ComponentKitArtworkAccent {
    struct Components: Equatable {
        var hue: Double
        var saturation: Double
        var brightness: Double
    }

    static let minimumBrightness = 0.62
    static let maximumBrightness = 0.95

    /// A readable-on-dark accent from `image`; nil when the image has no visible pixels.
    static func components(from image: CGImage) -> Components? {
        let side = 8
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }

        // Vivid pixels weigh more so a mostly-grey cover with a colourful subject still reads as colour.
        var red = 0.0, green = 0.0, blue = 0.0, total = 0.0
        for index in 0..<(side * side) {
            let alpha = Double(pixels[index * 4 + 3]) / 255
            guard alpha > 0.05 else { continue }
            let r = Double(pixels[index * 4]) / 255 / alpha
            let g = Double(pixels[index * 4 + 1]) / 255 / alpha
            let b = Double(pixels[index * 4 + 2]) / 255 / alpha
            let spread = max(r, g, b) - min(r, g, b)
            let weight = alpha * (0.1 + spread)
            red += min(r, 1) * weight
            green += min(g, 1) * weight
            blue += min(b, 1) * weight
            total += weight
        }
        guard total > 0 else { return nil }
        let average = NSColor(deviceRed: red / total, green: green / total, blue: blue / total, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        // Near-grey covers have no usable hue: fall back to a soft white instead of a dim grey.
        let boosted = min(1, Double(saturation) * 1.3 + 0.08)
        if Double(saturation) < greySaturationThreshold {
            return Components(hue: 0, saturation: 0, brightness: softWhiteBrightness)
        }
        var result = Components(
            hue: Double(hue), saturation: boosted,
            brightness: min(max(Double(brightness), minimumBrightness), maximumBrightness)
        )
        // Dark or saturated-dark covers (deep blue, maroon) still need to read against the near-black
        // surface: raise brightness first, then wash the colour out until the contrast is enough.
        while contrast(of: result) < minimumContrast {
            if result.brightness < maximumBrightness {
                result.brightness = min(maximumBrightness, result.brightness + 0.05)
            } else if result.saturation > 0.2 {
                result.saturation = max(0.2, result.saturation - 0.04)
            } else {
                break
            }
        }
        return result
    }

    /// Surfaces are near-black (about 2 % relative luminance); graphics need at least 3:1 (WCAG 1.4.11).
    static let surfaceLuminance = 0.02
    static let minimumContrast = 3.0
    static let greySaturationThreshold = 0.12
    static let softWhiteBrightness = 0.92

    static func relativeLuminance(of components: Components) -> Double {
        let color = NSColor(hue: components.hue, saturation: components.saturation, brightness: components.brightness, alpha: 1)
            .usingColorSpace(.sRGB) ?? .white
        func linear(_ value: CGFloat) -> Double {
            let v = Double(value)
            return v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
    }

    static func contrast(of components: Components) -> Double {
        (relativeLuminance(of: components) + 0.05) / (surfaceLuminance + 0.05)
    }

    static func color(from image: CGImage) -> Color? {
        components(from: image).map { Color(hue: $0.hue, saturation: $0.saturation, brightness: $0.brightness) }
    }

    @MainActor private static let cache = NSCache<NSString, NSColor>()

    /// Cached per content handle. A handle whose image is not available yet is not cached.
    @MainActor
    public static func color(for image: NSImage, handle: String) -> Color? {
        if let cached = cache.object(forKey: handle as NSString) { return Color(nsColor: cached) }
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let components = components(from: cgImage) else { return nil }
        let color = NSColor(hue: components.hue, saturation: components.saturation, brightness: components.brightness, alpha: 1)
        cache.setObject(color, forKey: handle as NSString)
        return Color(nsColor: color)
    }
}

// MARK: - Publishing the accent to sibling controls

struct MediaArtworkAccentPreferenceKey: PreferenceKey {
    static var defaultValue: Color? { nil }
    static func reduce(value: inout Color?, nextValue: () -> Color?) {
        value = value ?? nextValue()
    }
}

private struct MediaArtworkAccentKey: EnvironmentKey {
    static var defaultValue: Color? { nil }
}

extension EnvironmentValues {
    /// The current artwork accent; nil unless Liquid Glass artwork tint is on and an image published one.
    var mediaArtworkAccent: Color? {
        get { self[MediaArtworkAccentKey.self] }
        set { self[MediaArtworkAccentKey.self] = newValue }
    }
}

/// Collects the accent published by `image` nodes and re-injects it for the controls below.
struct ComponentKitArtworkAccentScope<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.widgetMediaArtworkTintEnabled) private var enabled
    @State private var accent: Color?

    var body: some View {
        if enabled {
            content
                .onPreferenceChange(MediaArtworkAccentPreferenceKey.self) { accent = $0 }
                .environment(\.mediaArtworkAccent, accent)
        } else {
            content
        }
    }
}

// MARK: - Waveform

private struct WidgetAudioLevelsKey: EnvironmentKey {
    static var defaultValue: (@Sendable () -> [Double]?)? { nil }
}

public extension EnvironmentValues {
    /// Canlı ses düzeyi sağlayıcısı (5 bant, 0...1). nil veya nil dönerse hazır animasyon kullanılır.
    /// Bu modül uygulamayı görmediğinden düzeyler ortam değeriyle gelir.
    var widgetAudioLevels: (@Sendable () -> [Double]?)? {
        get { self[WidgetAudioLevelsKey.self] }
        set { self[WidgetAudioLevelsKey.self] = newValue }
    }
}

/// Small animated bars; they move only while `isPlaying` and stay static under Reduce Motion.
struct ComponentKitWaveform: View {
    let isPlaying: Bool
    let color: Color
    static let barCount = 5
    static let size = CGSize(width: 22, height: 10)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.widgetAudioLevels) private var audioLevels

    static func heights(phase: Double, animated: Bool, live: [Double]? = nil) -> [Double] {
        (0..<barCount).map { index in
            guard animated else { return [0.4, 0.7, 1, 0.62, 0.45][index] }
            if let live, index < live.count { return 0.12 + 0.88 * min(1, max(0, live[index])) }
            let wave = sin(phase * 3.4 + Double(index) * 1.15) * 0.5 + 0.5
            return 0.28 + 0.72 * wave
        }
    }

    var body: some View {
        let animated = isPlaying && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated)) { timeline in
            let heights = Self.heights(phase: timeline.date.timeIntervalSinceReferenceDate, animated: animated, live: animated ? audioLevels?() : nil)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<Self.barCount, id: \.self) { index in
                    Capsule()
                        .fill(color.opacity(isPlaying ? 0.9 : 0.45))
                        .frame(width: 2.5, height: Self.size.height * heights[index])
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
        }
        .animation(.easeInOut(duration: 0.4), value: color)
        .accessibilityHidden(true)
    }
}
