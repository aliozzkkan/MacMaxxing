import AppKit
import MacMaxxingCore
import SwiftUI

struct AppGlassMaterialView: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.isEmphasized = true
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.state = .active
        nsView.appearance = NSAppearance(named: .darkAqua)
    }
}

private struct DetailSurfaceOpacityKey: EnvironmentKey {
    static let defaultValue = 0.82
}

extension EnvironmentValues {
    var detailSurfaceOpacity: Double {
        get { self[DetailSurfaceOpacityKey.self] }
        set { self[DetailSurfaceOpacityKey.self] = newValue }
    }
}

/// Ayarlardaki widget özelleştirmeleri (`AppSettings.widgetPreferences`): her yüzey kartı buradan okur,
/// böylece dashboard, ada ana ekranı ve detay pencereleri aynı renk ve opaklığı gösterir.
private struct DashboardWidgetPreferencesKey: EnvironmentKey {
    static let defaultValue: [DashboardWidgetID: WidgetPreferences] = [:]
}

extension EnvironmentValues {
    var dashboardWidgetPreferences: [DashboardWidgetID: WidgetPreferences] {
        get { self[DashboardWidgetPreferencesKey.self] }
        set { self[DashboardWidgetPreferencesKey.self] = newValue }
    }
}

private struct DashboardWidgetColorKey: EnvironmentKey {
    static let defaultValue = Color(red: 0.118, green: 0.124, blue: 0.128)
}

private struct DashboardButtonColorKey: EnvironmentKey {
    static let defaultValue = Color(red: 0.275, green: 0.608, blue: 1.0)
}

extension EnvironmentValues {
    var dashboardWidgetColor: Color {
        get { self[DashboardWidgetColorKey.self] }
        set { self[DashboardWidgetColorKey.self] = newValue }
    }

    var dashboardButtonColor: Color {
        get { self[DashboardButtonColorKey.self] }
        set { self[DashboardButtonColorKey.self] = newValue }
    }
}

extension AppColorValue {
    var swiftUIColor: Color {
        let value = UInt64(rawValue, radix: 16) ?? 0
        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

extension Color {
    var appColorValue: AppColorValue {
        let color = NSColor(self).usingColorSpace(.deviceRGB) ?? .black
        return AppColorValue(
            red: UInt8((min(max(color.redComponent, 0), 1) * 255).rounded()),
            green: UInt8((min(max(color.greenComponent, 0), 1) * 255).rounded()),
            blue: UInt8((min(max(color.blueComponent, 0), 1) * 255).rounded())
        )
    }
}

/// Uygulamadaki bütün tıklanabilir yüzeylere ortak ve erişilebilir bir geri
/// bildirim verir. Efekt, kontrolün mevcut görünümünü değiştirmeden üzerinde
/// çalıştığı için düz kartlarda ve sistem butonlarında birlikte kullanılabilir.
private struct AppInteractiveHoverModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    let scale: CGFloat
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered && isEnabled && !reduceMotion ? scale : 1)
            .brightness(isHovered && isEnabled ? 0.08 : 0)
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.white.opacity(isHovered && isEnabled ? 0.075 : 0))
            }
            .shadow(
                color: Color.black.opacity(isHovered && isEnabled ? 0.24 : 0),
                radius: isHovered && isEnabled ? 8 : 0,
                y: isHovered && isEnabled ? 3 : 0
            )
            .animation(
                reduceMotion ? nil : .easeOut(duration: 0.14),
                value: isHovered
            )
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

extension View {
    /// Tıklanabilir bir öğenin işaretçi altında olduğunu görünür kılar.
    func appInteractiveHover(
        scale: CGFloat = 1.025,
        cornerRadius: CGFloat = 10
    ) -> some View {
        modifier(AppInteractiveHoverModifier(scale: scale, cornerRadius: cornerRadius))
    }
}

/// Ayarlar penceresi ve bütün widget detaylarında kullanılan ortak nötr yüzey.
/// Widget vurgu renkleri içerikte kalır; panel arka planını değiştirmez.
struct AppSettingsSurfaceBackground: View {
    var materialOpacity = 1.0
    var colorScheme: ColorScheme = .dark

    var body: some View {
        if colorScheme == .light {
            ZStack {
                Color(red: 0.95, green: 0.96, blue: 0.98)
                LinearGradient(colors: [.white.opacity(0.8), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        } else {
            darkSurface
        }
    }

    private var darkSurface: some View {
        ZStack {
            Rectangle()
                .fill(.ultraThinMaterial)
                .opacity(min(max(materialOpacity, 0), 1))

            Color.black.opacity(0.38)

            LinearGradient(
                colors: [
                    Color(red: 0.10, green: 0.16, blue: 0.22).opacity(0.42),
                    Color(red: 0.035, green: 0.040, blue: 0.048).opacity(0.28),
                    Color.black.opacity(0.52)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            LinearGradient(
                colors: [
                    Color.white.opacity(0.10),
                    Color.clear
                ],
                startPoint: .topLeading,
                endPoint: .center
            )
        }
    }
}

/// SwiftUI dışında oluşturulan az sayıdaki AppKit butonunda da aynı hover
/// dilini kullanır.
final class AppHoverButton: NSButton {
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHovered(false)
    }

    private func setHovered(_ hovered: Bool) {
        wantsLayer = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.14
            animator().layer?.transform = CATransform3DMakeScale(
                hovered ? 1.025 : 1,
                hovered ? 1.025 : 1,
                1
            )
            animator().layer?.backgroundColor = NSColor.white
                .withAlphaComponent(hovered ? 0.075 : 0)
                .cgColor
        }
    }
}

/// Pencereleri sadece isimleriyle değil, yüzey renkleriyle de birbirinden ayırır.
/// Yeni bir ana yüzey eklenirken rastgele renk vermek yerine burada semantik bir
/// rol tanımlanmalıdır.
enum AppSurfaceRole {
    case dashboard
    case widgetLibrary
    case community
    case detail(accent: Color)

    fileprivate var colors: [Color] {
        switch self {
        case .dashboard:
            return [
                Color(red: 0.035, green: 0.038, blue: 0.040),
                Color(red: 0.010, green: 0.011, blue: 0.012),
                .black
            ]
        case .widgetLibrary:
            return [
                Color(red: 0.045, green: 0.100, blue: 0.150),
                Color(red: 0.018, green: 0.042, blue: 0.072),
                Color(red: 0.008, green: 0.018, blue: 0.034)
            ]
        case .community:
            return [
                Color(red: 0.125, green: 0.070, blue: 0.175),
                Color(red: 0.058, green: 0.030, blue: 0.095),
                Color(red: 0.022, green: 0.014, blue: 0.040)
            ]
        case let .detail(accent):
            return [
                accent.opacity(0.12),
                Color(red: 0.045, green: 0.047, blue: 0.052),
                Color(red: 0.012, green: 0.013, blue: 0.016)
            ]
        }
    }

    fileprivate var borderColor: Color {
        switch self {
        case .dashboard:
            return .white
        case .widgetLibrary:
            return .cyan
        case .community:
            return .purple
        case let .detail(accent):
            return accent
        }
    }

    fileprivate var borderOpacity: Double {
        switch self {
        case .dashboard:
            // Dashboard kendi dis ve ic cizgilerini panel chrome'unda cizer.
            return 0
        case .widgetLibrary, .community, .detail:
            return 0.20
        }
    }

    fileprivate func solidColor(dashboardTint: Color) -> Color {
        switch self {
        case .dashboard:
            return dashboardTint
        case .widgetLibrary:
            return Color(red: 0.045, green: 0.100, blue: 0.150)
        case .community:
            return Color(red: 0.125, green: 0.070, blue: 0.175)
        case let .detail(accent):
            return accent
        }
    }
}

func appSurfaceBackground(
    role: AppSurfaceRole,
    cornerRadius: CGFloat,
    opacity: Double = 0.82,
    dashboardTint: Color = .black,
    usesDashboardDarkOverlay: Bool = true,
    showsShadow: Bool = false
) -> some View {
    let level = min(max(opacity, 0), 1)

    return ZStack {
        // %0'da seçili renk tam opaktır. Cam yoğunluğu arttıkça bu katman
        // saydamlaşır ve arkasındaki macOS blur materyali görünür hale gelir.
        role.solidColor(dashboardTint: dashboardTint)
            .opacity(1 - level)

        AppGlassMaterialView()
            .opacity(level)

        switch role {
        case .dashboard:
            if usesDashboardDarkOverlay {
                // Dynamic Island hissi için ana yüzeyi siyaha yakın tutar.
                Color.black.opacity(0.68)
            }
            // Cam yoğunluğu %100 olsa bile kullanıcının seçtiği dashboard
            // rengi görünür kalır. Koyu katman açıkken ton karartılır, yok edilmez.
            dashboardTint.opacity(usesDashboardDarkOverlay ? 0.24 : 0.36)

        case .widgetLibrary, .community, .detail:
            LinearGradient(
                colors: role.colors.map { $0.opacity(level * 0.18) },
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }

        switch role {
        case .dashboard:
            if usesDashboardDarkOverlay {
                Color.black.opacity(0.12)
                // Seçilen siyah, blur nedeniyle griye dönüşmemeli: kamera
                // çentiğiyle birleşen yüzey RGB 0/0/0 olarak kalır.
                if dashboardTint.appColorValue == AppColorValue(red: 0, green: 0, blue: 0) {
                    Color.black
                }
            }
        case .widgetLibrary, .community, .detail:
            Color.black.opacity(level * 0.14)
            LinearGradient(
                colors: [Color.white.opacity(level * 0.09), .clear],
                startPoint: .topLeading,
                endPoint: .center
            )
        }
    }
    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    .overlay(
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .stroke(role.borderColor.opacity(role.borderOpacity), lineWidth: 1)
    )
    .shadow(
        color: showsShadow ? Color.black.opacity(0.38) : .clear,
        radius: showsShadow ? 24 : 0,
        x: 0,
        y: showsShadow ? 14 : 0
    )
}

struct AppDetailGlassBackground: View {
    // Kaynak uyumluluğu için korunur; arka plan rengi artık bu vurgudan bağımsızdır.
    let accent: Color
    @Environment(\.detailSurfaceOpacity) private var opacity
    @Environment(\.widgetDetailSurfaceOpacity) private var surfaceOpacity

    var body: some View {
        ZStack {
            // %100 detay opaklığında arkadaki dashboardun hiçbir izi görünmez.
            Color(red: 0.018, green: 0.023, blue: 0.030)

            // Yüzey opaklaştıkça arka planı örnekleyen cam materyali azaltılır.
            AppSettingsSurfaceBackground(materialOpacity: opacity * (1 - surfaceOpacity))
        }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: 1)
            )
            .opacity(surfaceOpacity)
            .accessibilityHidden(true)
            // Dekoratif yüzey tıklamayı yutmamalı; altındaki pencere sürükleme
            // katmanı boş alanlardan taşımayı sağlar.
            .allowsHitTesting(false)
    }
}
