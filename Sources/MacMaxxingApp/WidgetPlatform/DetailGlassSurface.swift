import AppKit
import MacMaxxingWidgetFoundation
import SwiftUI

/// Liquid Glass açıkken widget detay pencerelerinin sakin yüzeyi: ada paneliyle aynı buzlu cam,
/// ince tek çizgilik kenar, vurgu renginde çerçeve yok. Klasik (`.solid`) görünüm bunu kullanmaz.
enum DetailGlassMetrics {
    /// Pencere köşe yarıçapı; `AppWindowChrome` ve eski detay yüzeyiyle aynı.
    static let cornerRadius: CGFloat = 28
}

struct DetailGlassBackground: View {
    @Environment(\.widgetPanelIsLight) private var isLight
    @Environment(\.widgetDetailSurfaceOpacity) private var surfaceOpacity
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DetailGlassMetrics.cornerRadius, style: .continuous)
        ZStack {
            if reduceTransparency {
                (isLight ? Color(red: 0.95, green: 0.96, blue: 0.97) : Color(red: 0.07, green: 0.08, blue: 0.09))
            } else {
                DetailGlassMaterialView(isLight: isLight)
                // Ada panelindeki derin tonun daha yumuşak karşılığı; metin kontrastını korur.
                (isLight ? Color.white.opacity(0.34) : Color.black.opacity(0.38))
            }
        }
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                isLight ? Color.black.opacity(0.12) : Color.white.opacity(0.14),
                lineWidth: 1
            )
        }
        .opacity(max(surfaceOpacity, 0.6))
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct DetailGlassMaterialView: NSViewRepresentable {
    let isLight: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        apply(to: nsView)
    }

    private func apply(to view: NSVisualEffectView) {
        view.material = isLight ? .popover : .hudWindow
        view.appearance = NSAppearance(named: isLight ? .aqua : .darkAqua)
    }
}

/// Detay açılışı: ince bir yay ile hafif büyüyerek belirir (klasikte hiçbir şey yapmaz).
struct DetailGlassEntrance: ViewModifier {
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        if surfaceStyle == .glass {
            content
                .scaleEffect(shown || reduceMotion ? 1 : 0.94, anchor: .top)
                .opacity(shown || reduceMotion ? 1 : 0)
                .onAppear {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) { shown = true }
                }
        } else {
            content
        }
    }
}

// MARK: - Yazı tipi

/// Detaylarda cam görünümde varsayılan SF, klasikte yuvarlak tasarım.
private struct DetailFontModifier: ViewModifier {
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: surfaceStyle == .glass ? .default : .rounded))
    }
}

private struct DetailWidgetFontModifier: ViewModifier {
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.widgetFont(size: size, weight: weight, design: surfaceStyle == .glass ? .default : .rounded)
    }
}

private struct DetailTitleFontModifier: ViewModifier {
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    let size: CGFloat
    let weight: Font.Weight

    func body(content: Content) -> some View {
        content.widgetTitleFont(size: size, weight: weight, design: surfaceStyle == .glass ? .default : .rounded)
    }
}

extension View {
    func detailFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(DetailFontModifier(size: size, weight: weight))
    }

    func detailWidgetFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(DetailWidgetFontModifier(size: size, weight: weight))
    }

    func detailTitleFont(size: CGFloat, weight: Font.Weight = .semibold) -> some View {
        modifier(DetailTitleFontModifier(size: size, weight: weight))
    }
}

// MARK: - İç yüzey dolgusu

/// Detay içindeki iç panellerin koyultma katmanı. Koyuda tam olarak `Color.black.opacity(x)`;
/// açık camda ağır gri bir blok yerine çok hafif koyu mürekkep.
struct DetailInsetFill: ShapeStyle {
    let darkAlpha: Double

    init(_ darkAlpha: Double) {
        self.darkAlpha = darkAlpha
    }

    func resolve(in environment: EnvironmentValues) -> Color {
        guard environment.widgetPanelIsLight else { return Color.black.opacity(darkAlpha) }
        return Color(red: WidgetInk.lightInk.red, green: WidgetInk.lightInk.green, blue: WidgetInk.lightInk.blue)
            .opacity(darkAlpha * 0.14)
    }
}

/// Açık camda parlak vurgu renkli metin (yeşil, turuncu...) beyaza yakın zeminde okunmaz; renk
/// tonu korunarak koyulaştırılır. Koyu panelde hiçbir şey yapmaz.
private struct DetailTintInkModifier: ViewModifier {
    @Environment(\.widgetPanelIsLight) private var isLight

    func body(content: Content) -> some View {
        content.brightness(isLight ? -0.32 : 0)
    }
}

extension View {
    func detailTintInk() -> some View {
        modifier(DetailTintInkModifier())
    }
}
