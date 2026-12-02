import AppKit
import SwiftUI

/// Uygulamadaki tüm "pencerenin arkasını bulanıklaştıran" yüzeylerin tek kaynağı.
/// Saydamlığı azalt, Düşük Güç Modu ve Artırılmış Kontrast mantığı yalnızca burada yaşar;
/// varsayılan görünüm eski `NSVisualEffectView` sarmalayıcılarıyla birebir aynıdır.
enum GlassBackdropRole: Equatable {
    /// Koyu `hudWindow` camı (eski `AppGlassMaterialView`).
    case hud
    /// Panel / detay camı: koyuda `hudWindow`, açıkta `popover` (eski ada yedek camı ve detay camı).
    case panel(isLight: Bool)
    /// Köşeleri maskelenmiş koyu cam (Now Playing cam oynatıcı).
    case rounded(cornerRadius: CGFloat)
    /// İnce SwiftUI malzemesi (`.ultraThinMaterial`); yalnızca SwiftUI tarafında.
    case thin

    var isLight: Bool {
        if case .panel(let light) = self { return light }
        return false
    }

    var material: NSVisualEffectView.Material {
        isLight ? .popover : .hudWindow
    }

    var appearance: NSAppearance? {
        NSAppearance(named: isLight ? .aqua : .darkAqua)
    }
}

enum GlassBackdrop {
    /// Saydamlığı azaltılmış / düşük güç yüzeyinin düz rengi.
    static func solidColor(isLight: Bool) -> Color {
        isLight ? Color(red: 0.95, green: 0.96, blue: 0.97) : Color(red: 0.07, green: 0.08, blue: 0.09)
    }

    /// Ayarlardaki "Düşük Güç Modunda düz yüzey" tercihi (`LiquidGlassAppearance.usesSolidInLowPowerMode`);
    /// ayar yüklenirken/kaydedilirken `SettingsStore` günceller.
    nonisolated(unsafe) static var solidInLowPower = true

    /// Cam yerine düz yüzey çizilmeli mi (AppKit tarafı için senkron okuma).
    static var prefersSolid: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            || (solidInLowPower && ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    /// `NSVisualEffectView` ayarı; SwiftUI ve saf AppKit yüzeyleri aynı kodu kullanır.
    @MainActor
    static func configure(_ view: NSVisualEffectView, role: GlassBackdropRole) {
        view.blendingMode = .behindWindow
        view.state = .active
        view.material = role.material
        view.appearance = role.appearance
        if case .hud = role { view.isEmphasized = true }
        if case .rounded(let radius) = role { view.maskImage = maskImage(cornerRadius: radius) }
    }

    /// Saf AppKit yüzeyler (sabitlenmiş yakalama vb.) için hazır cam görünümü.
    @MainActor
    static func makeView(role: GlassBackdropRole, frame: NSRect = .zero) -> NSVisualEffectView {
        let view = NSVisualEffectView(frame: frame)
        configure(view, role: role)
        if prefersSolid {
            view.state = .inactive
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor(
                srgbRed: role.isLight ? 0.95 : 0.07, green: role.isLight ? 0.96 : 0.08,
                blue: role.isLight ? 0.97 : 0.09, alpha: 1
            ).cgColor
        }
        return view
    }

    static func maskImage(cornerRadius: CGFloat) -> NSImage {
        let edge = cornerRadius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
        image.resizingMode = .stretch
        return image
    }
}

private struct GlassBackdropMaterial: NSViewRepresentable {
    let role: GlassBackdropRole

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        GlassBackdrop.configure(view, role: role)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        GlassBackdrop.configure(nsView, role: role)
    }
}

private struct GlassReduceTransparencyOverrideKey: EnvironmentKey {
    static let defaultValue: Bool? = nil
}

extension EnvironmentValues {
    /// Saydamlığı azalt ayarını geçersiz kılar (`nil` = sistem); render testleri için.
    var glassReduceTransparencyOverride: Bool? {
        get { self[GlassReduceTransparencyOverrideKey.self] }
        set { self[GlassReduceTransparencyOverrideKey.self] = newValue }
    }
}

/// Tek cam yüzeyi. Saydamlığı azalt veya Düşük Güç açıkken düz yüzey, Artırılmış Kontrastta
/// camın üstüne ek bir perde çizer. Dekoratiftir; erişilebilirlik ağacından gizlenir.
struct GlassBackdropView: View {
    let role: GlassBackdropRole
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.widgetIncreasedContrast) private var increasedContrast
    @Environment(\.glassReduceTransparencyOverride) private var reduceTransparencyOverride
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        Group {
            if (reduceTransparencyOverride ?? reduceTransparency) || (lowPower && GlassBackdrop.solidInLowPower) {
                solid
            } else {
                ZStack {
                    glass
                    if increasedContrast {
                        (role.isLight ? Color.white : Color.black).opacity(0.3)
                    }
                }
            }
        }
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    @ViewBuilder
    private var glass: some View {
        if case .thin = role {
            Rectangle().fill(.ultraThinMaterial)
        } else {
            GlassBackdropMaterial(role: role)
        }
    }

    @ViewBuilder
    private var solid: some View {
        if case .rounded(let radius) = role {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(GlassBackdrop.solidColor(isLight: false))
        } else {
            Rectangle().fill(GlassBackdrop.solidColor(isLight: role.isLight))
        }
    }
}

/// Eski ad: koyu `hudWindow` camı. Çağrı yerleri değişmeden tek cam mantığına bağlanır.
struct AppGlassMaterialView: View {
    var body: some View { GlassBackdropView(role: .hud) }
}
