import MacMaxxingCore
import SwiftUI

private struct WidgetSurfaceColorKey: EnvironmentKey {
    static let defaultValue = Color(red: 31 / 255, green: 38 / 255, blue: 35 / 255)
}

private struct WidgetActionColorKey: EnvironmentKey {
    static let defaultValue = Color(red: 0.275, green: 0.608, blue: 1.0)
}

private struct WidgetSurfaceOpacityKey: EnvironmentKey {
    static let defaultValue = 1.0
}

private struct WidgetDetailSurfaceOpacityKey: EnvironmentKey {
    static let defaultValue = 1.0
}

/// Kart yüzeyinin çizim biçimi. `.glass`, Liquid Glass görünümünün sade kartlarıdır;
/// renk yine yalnızca `widgetSurfaceColor` değerinden gelir.
public enum WidgetCardSurfaceStyle: Equatable, Sendable {
    case solid
    case glass
}

private struct WidgetCardSurfaceStyleKey: EnvironmentKey {
    static let defaultValue = WidgetCardSurfaceStyle.solid
}

private struct WidgetMediaArtworkTintKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    var widgetCardSurfaceStyle: WidgetCardSurfaceStyle {
        get { self[WidgetCardSurfaceStyleKey.self] }
        set { self[WidgetCardSurfaceStyleKey.self] = newValue }
    }

    /// Liquid Glass açıkken medya bileşenleri kapak rengini vurgu olarak kullanır.
    var widgetMediaArtworkTintEnabled: Bool {
        get { self[WidgetMediaArtworkTintKey.self] }
        set { self[WidgetMediaArtworkTintKey.self] = newValue }
    }

    var widgetSurfaceColor: Color {
        get { self[WidgetSurfaceColorKey.self] }
        set { self[WidgetSurfaceColorKey.self] = newValue }
    }

    var widgetActionColor: Color {
        get { self[WidgetActionColorKey.self] }
        set { self[WidgetActionColorKey.self] = newValue }
    }

    var widgetSurfaceOpacity: Double {
        get { self[WidgetSurfaceOpacityKey.self] }
        set { self[WidgetSurfaceOpacityKey.self] = min(max(newValue, 0), 1) }
    }


    var widgetDetailSurfaceOpacity: Double {
        get { self[WidgetDetailSurfaceOpacityKey.self] }
        set { self[WidgetDetailSurfaceOpacityKey.self] = min(max(newValue, 0), 1) }
    }
}

public enum DataWidgetPresentationStyle: Sendable {
    case command, compact, historyRows, visualData, standard
}

public enum WidgetAccentRole: Equatable, Sendable {
    case action, green, orange, purple, mint, indigo, cyan, teal, red, white, blue

    public func color(actionColor: Color) -> Color {
        switch self {
        case .action: actionColor
        case .green: .green
        case .orange: .orange
        case .purple: .purple
        case .mint: .mint
        case .indigo: .indigo
        case .cyan: .cyan
        case .teal: .teal
        case .red: .red
        case .white: .white
        case .blue: .blue
        }
    }
}

public struct WidgetCardBackground: View {
    private let cornerRadius: CGFloat
    @Environment(\.widgetSurfaceColor) private var surfaceColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    @Environment(\.widgetPanelIsLight) private var panelIsLight

    public init(cornerRadius: CGFloat, accent _: Color, intensity _: Double) {
        self.cornerRadius = cornerRadius
    }

    @ViewBuilder
    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        switch surfaceStyle {
        case .solid:
            shape
                .fill(surfaceColor)
                .overlay {
                    shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                }
        case .glass where panelIsLight:
            // Açık panel: kart rengi yerine açık, yarı saydam cam; kenar koyu ve çok ince.
            shape
                .fill(Color.white.opacity(0.46))
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.7), Color.black.opacity(0.08)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                }
        case .glass:
            // Renk yalnızca widgetSurfaceColor'dan gelir; vurgu rengi yüzeyi tonlamaz.
            shape
                .fill(surfaceColor.opacity(0.55))
                .overlay {
                    // Üstten çok hafif iç aydınlanma (kartın üst ~%30'u).
                    shape
                        .fill(LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.04), location: 0),
                                .init(color: Color.white.opacity(0), location: 0.3)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.16), Color.white.opacity(0.03)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
                }
        }
    }
}

/// Dashboard kartlarının dış biçimi için tek kaynak.
/// Widget içeriği slotundan büyük çizilse bile bu sınırın dışına taşamaz.
public enum WidgetSurfaceMetrics {
    public static let outerCornerRadius: CGFloat = 24
    /// Widget başlığının dış sınıra olan mesafesini bütün kenarlarda koruyan
    /// minimum içerik güvenli alanı. İçerik bu mesafeyi doldurabilir, fakat
    /// çizim ve etkileşim hedefleri dış sınıra daha fazla yaklaşamaz.
    public static let contentPadding: CGFloat = 14
    public static let compactContentPadding: CGFloat = 10
    public static let contentSpacing: CGFloat = 10
    public static let innerCornerRadius: CGFloat = 14
    /// Tüm widget başlıklarında kullanılan ortak ikon rengi.
    /// Anlık Güç widgetının başarılı güç akışı yeşilini temel alır.
    public static let headerIconColor = Color(red: 0.20, green: 0.86, blue: 0.38)
    public static let headerIconSize: CGFloat = 12
    public static let headerTitleSize: CGFloat = 12
    public static let bodyFontSize: CGFloat = 10
    public static let heroFontSize: CGFloat = 22

    public static func safeContentInset(for size: AppWidgetSize) -> CGFloat {
        let rows = WidgetGridLayout.span(for: size).rows
        if rows == 1 { return compactContentPadding }
        return rows >= 3 ? contentPadding : 12
    }

    /// Kaynak uyumluluğu için eski ad. Yeni widget yerleşimleri güvenlik
    /// niyetini açıkça belirten `safeContentInset(for:)` kullanmalı.
    public static func contentPadding(for size: AppWidgetSize) -> CGFloat {
        safeContentInset(for: size)
    }
}

/// Tüm bilgi widgetlarının aynı başlık yüksekliğini, yazı ağırlığını ve durum
/// rozetini kullanmasını sağlayan ortak başlık satırı.
public struct WidgetCardHeader: View {
    private let title: String
    private let systemImage: String
    private let accent: Color
    private let onOpenDetails: () -> Void
    private let accessorySystemImage: String?
    private let onAccessoryAction: (() -> Void)?
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    public init(
        title: String,
        systemImage: String,
        accent: Color,
        onOpenDetails: @escaping () -> Void,
        accessorySystemImage: String? = nil,
        onAccessoryAction: (() -> Void)? = nil
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
        self.onOpenDetails = onOpenDetails
        self.accessorySystemImage = accessorySystemImage
        self.onAccessoryAction = onAccessoryAction
    }

    public var body: some View {
        HStack(spacing: 8) {
            Button(action: onOpenDetails) {
                HStack(spacing: 8) {
                    // Liquid Glass: the name alone, quiet; no leading icon.
                    if surfaceStyle != .glass {
                        Image(systemName: systemImage)
                            .font(.system(size: WidgetSurfaceMetrics.headerIconSize, weight: .bold))
                            .foregroundStyle(WidgetSurfaceMetrics.headerIconColor)
                            .frame(width: 18)
                    }
                    Text(title)
                        .widgetTitleFont(size: WidgetSurfaceMetrics.headerTitleSize, weight: surfaceStyle == .glass ? .semibold : .bold)
                        .tracking(surfaceStyle == .glass ? 0.3 : 0)
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(WidgetInk.fg(surfaceStyle == .glass ? 0.55 : 0.76))
                }
            }
            .buttonStyle(.plain)
            .widgetInteractiveHover(scale: 1.018, cornerRadius: 10)
            .help(L10n.tr("Widget detaylarını aç"))
            Spacer(minLength: 6)
            if let accessorySystemImage, let onAccessoryAction {
                Button(action: onAccessoryAction) {
                    Image(systemName: accessorySystemImage)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.75)) : AnyShapeStyle(accent))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(surfaceStyle == .glass
                            ? AnyShapeStyle(WidgetInk.fg(0.06)) : AnyShapeStyle(accent.opacity(0.12))))
                }
                .buttonStyle(.plain)
                .widgetInteractiveHover(cornerRadius: 999)
            }
        }
        .frame(minHeight: 24)
    }
}

/// Tek grid satırına sığan kartlarda kullanılan ortak, tıklanabilir widget adı.
/// Büyük başlıkla aynı ikon, ağırlık, renk ve hover dilini daha dar bir alana taşır.
public struct WidgetCompactHeader: View {
    private let title: String
    private let systemImage: String
    private let accent: Color
    private let onOpenDetails: () -> Void
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    public init(
        title: String,
        systemImage: String,
        accent: Color,
        onOpenDetails: @escaping () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.accent = accent
        self.onOpenDetails = onOpenDetails
    }

    public var body: some View {
        Button(action: onOpenDetails) {
            HStack(spacing: 7) {
                if surfaceStyle != .glass {
                    Image(systemName: systemImage)
                        .font(.system(size: WidgetSurfaceMetrics.headerIconSize, weight: .bold))
                        .foregroundStyle(WidgetSurfaceMetrics.headerIconColor)
                        .frame(width: 18)
                }
                Text(title)
                    .widgetTitleFont(size: 10, weight: surfaceStyle == .glass ? .semibold : .bold)
                    .tracking(surfaceStyle == .glass ? 0.3 : 0)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(WidgetInk.fg(surfaceStyle == .glass ? 0.55 : 0.5))
            }
        }
        .buttonStyle(.plain)
        .widgetInteractiveHover(scale: 1.018, cornerRadius: 10)
        .help(L10n.tr("Widget detaylarını aç"))
    }
}

/// Veri, izin veya kurulum bekleyen kartlarda büyük boş alan bırakmak yerine
/// aynı bilgi hiyerarşisini kullanan ortak durum paneli.
public struct WidgetCardStatePanel: View {
    private let systemImage: String
    private let title: String
    private let detail: String?
    private let accent: Color
    private let expanded: Bool
    private let compact: Bool
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    /// Liquid Glass states are calm and single-coloured; the accent only tints the solid card.
    private var symbolStyle: AnyShapeStyle { surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.45)) : AnyShapeStyle(accent) }

    public init(
        systemImage: String,
        title: String,
        detail: String? = nil,
        accent: Color,
        expanded: Bool = false,
        compact: Bool = false
    ) {
        self.compact = compact
        self.systemImage = systemImage
        self.title = title
        self.detail = detail
        self.accent = accent
        self.expanded = expanded
    }

    @ViewBuilder
    public var body: some View {
        if compact {
            // 1x1: the icon above one short caption, centred and inside the content width (no side padding).
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .widgetFont(size: 15, weight: .semibold)
                    .foregroundStyle(symbolStyle)
                Text(title)
                    .widgetFont(size: 9, weight: surfaceStyle.weight(solid: .bold, glass: .regular), design: surfaceStyle.design)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(WidgetInk.fg(surfaceStyle == .glass ? 0.7 : 0.9))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else if expanded {
            VStack(spacing: 10) {
                Image(systemName: systemImage)
                    .widgetFont(size: 36, weight: .semibold)
                    .foregroundStyle(symbolStyle)
                    .frame(height: 48)
                Text(title)
                    .widgetFont(size: 15, weight: .bold, design: .rounded)
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(WidgetInk.fg(surfaceStyle == .glass ? 0.7 : 0.92))
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .widgetFont(size: 11, weight: .semibold, design: .rounded)
                        .lineLimit(3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(WidgetInk.fg(0.46))
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .widgetFont(size: 17, weight: .semibold)
                    .foregroundStyle(symbolStyle)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .widgetFont(size: 13, weight: .bold, design: .rounded)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(WidgetInk.fg(surfaceStyle == .glass ? 0.7 : 0.9))
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: .semibold, design: .rounded)
                            .lineLimit(2)
                            .minimumScaleFactor(0.72)
                            .foregroundStyle(WidgetInk.fg(0.46))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        }
    }
}

private struct WidgetCardSurfaceModifier: ViewModifier {
    @Environment(\.widgetSurfaceOpacity) private var surfaceOpacity

    let cornerRadius: CGFloat
    let accent: Color
    let intensity: Double

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(WidgetCardBackground(
                cornerRadius: cornerRadius,
                accent: accent,
                intensity: intensity
            ).opacity(surfaceOpacity))
            .clipShape(shape)
            .contentShape(shape)
    }
}

private struct WidgetOuterBoundaryModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .clipShape(shape)
            .contentShape(shape)
    }
}

public struct WidgetPopupBackground: View {
    private let accent: Color
    @Environment(\.widgetDetailSurfaceOpacity) private var surfaceOpacity
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    @Environment(\.widgetPanelIsLight) private var panelIsLight

    public init(accent: Color) {
        self.accent = accent
    }

    @ViewBuilder
    public var body: some View {
        if surfaceStyle == .glass {
            // Liquid Glass: sakin yüzey, vurgu renginde çerçeve yok; yalnızca ince bir kenar çizgisi.
            let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
            shape
                .fill(panelIsLight ? Color.white.opacity(0.62) : Color.black.opacity(0.55))
                .overlay { shape.strokeBorder(WidgetInk.color(0.14, isLight: panelIsLight), lineWidth: 1) }
                .opacity(surfaceOpacity)
        } else {
            classicBody
        }
    }

    private var classicBody: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color.black)
            .overlay {
                LinearGradient(
                    colors: [accent.opacity(0.13), .clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(accent.opacity(0.20), lineWidth: 1)
            }
            .opacity(surfaceOpacity)
    }
}

private struct WidgetInteractiveHoverModifier: ViewModifier {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    @State private var isHovered = false
    let scale: CGFloat
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered && isEnabled && !reduceMotion ? scale : 1)
            .brightness(isHovered && isEnabled ? (surfaceStyle == .glass ? 0.04 : 0.08) : 0)
            .background {
                let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                let active = isHovered && isEnabled
                if surfaceStyle == .glass {
                    shape
                        .fill(WidgetInk.fg(active ? 0.06 : 0))
                        .overlay { shape.strokeBorder(WidgetInk.fg(active ? 0.12 : 0), lineWidth: 1) }
                } else {
                    shape.fill(WidgetInk.fg(active ? 0.075 : 0))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHovered)
            .onHover { isHovered = $0 }
    }
}

public extension View {
    func widgetCardSurface(
        accent: Color,
        intensity: Double,
        cornerRadius: CGFloat = WidgetSurfaceMetrics.outerCornerRadius
    ) -> some View {
        modifier(WidgetCardSurfaceModifier(
            cornerRadius: cornerRadius,
            accent: accent,
            intensity: intensity
        ))
    }

    func widgetOuterBoundary(
        cornerRadius: CGFloat = WidgetSurfaceMetrics.outerCornerRadius
    ) -> some View {
        modifier(WidgetOuterBoundaryModifier(cornerRadius: cornerRadius))
    }

    func widgetInteractiveHover(scale: CGFloat = 1.025, cornerRadius: CGFloat = 10) -> some View {
        modifier(WidgetInteractiveHoverModifier(scale: scale, cornerRadius: cornerRadius))
    }
}
