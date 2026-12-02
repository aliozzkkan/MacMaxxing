import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Ada yüzeylerinde ortak boş durum: simge, başlık ve isteğe bağlı açıklama.
/// Tek bir erişilebilirlik öğesi olarak okunur; metin boyutu ayarını izler.
struct IslandEmptyState: View {
    let symbol: String
    let title: String
    var detail: String?
    /// Yatay düzen (simge solda); varsayılan dikey ve ortalı.
    var horizontal = false
    /// Sürükle-bırak hedefi vurgusu gibi güçlü durum.
    var highlighted = false

    var body: some View {
        Group {
            if horizontal {
                HStack(spacing: 14) { icon; texts(alignment: .leading) }
            } else {
                VStack(spacing: 6) { icon; texts(alignment: .center) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title))
        .accessibilityValue(Text(verbatim: detail ?? ""))
    }

    private var icon: some View {
        Image(systemName: symbol)
            .islandFont(horizontal ? IslandTheme.Typography.symbolLarge : IslandTheme.Typography.symbol)
            .foregroundStyle(highlighted ? AnyShapeStyle(IslandTheme.Focus.color) : AnyShapeStyle(IslandTheme.Text.tertiary))
    }

    private func texts(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(verbatim: title)
                .islandFont(horizontal ? IslandTheme.Typography.headlineRounded : IslandTheme.Typography.body)
                .foregroundStyle(highlighted ? IslandTheme.Text.primary : IslandTheme.Text.secondary)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
                .lineLimit(2)
            if let detail {
                Text(verbatim: detail)
                    .islandFont(IslandTheme.Typography.detail)
                    .foregroundStyle(IslandTheme.Text.tertiary)
                    .multilineTextAlignment(alignment == .center ? .center : .leading)
                    .lineLimit(2)
            }
        }
    }
}

/// Yükleniyor yer tutucusu: parıldayan iskelet çubukları. Hareketi azalt açıkken durağandır.
struct IslandLoadingPlaceholder: View {
    var title: String?
    var lines = 3
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sweep = false
    @Environment(\.widgetPanelIsLight) private var panelIsLight

    private static let widths: [CGFloat] = [0.92, 0.7, 0.82, 0.55]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<max(lines, 1), id: \.self) { index in
                GeometryReader { proxy in
                    RoundedRectangle(cornerRadius: IslandTheme.Radius.chip / 2, style: .continuous)
                        .fill(IslandTheme.Surface.fill)
                        .frame(width: proxy.size.width * Self.widths[index % Self.widths.count])
                        .overlay(alignment: .leading) { shimmer(width: proxy.size.width * Self.widths[index % Self.widths.count]) }
                        .clipShape(RoundedRectangle(cornerRadius: IslandTheme.Radius.chip / 2, style: .continuous))
                }
                .frame(height: 9)
            }
            if let title {
                Text(verbatim: title)
                    .islandFont(IslandTheme.Typography.caption)
                    .foregroundStyle(IslandTheme.Text.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: title ?? L10n.tr("Yükleniyor")))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { sweep = true }
        }
    }

    @ViewBuilder
    private func shimmer(width: CGFloat) -> some View {
        if !reduceMotion {
            LinearGradient(colors: [.clear, WidgetInk.color(0.12, isLight: panelIsLight), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: max(width * 0.4, 20))
                .offset(x: sweep ? width : -width * 0.4)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Klavye

private struct IslandFocusRing: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content.overlay {
            if focused {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(IslandTheme.Focus.color, lineWidth: IslandTheme.Focus.lineWidth)
                    .padding(-2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

extension View {
    /// Odaktayken ada odak halkası çizer; `.focusable()` öncesinde uygulanmalıdır.
    func islandFocusRing(cornerRadius: CGFloat = IslandTheme.Radius.control) -> some View {
        modifier(IslandFocusRing(cornerRadius: cornerRadius))
    }

    /// Düğme olmayan etkileşimli öğeyi (raf karosu vb.) klavyeyle odaklanabilir yapar:
    /// görünür odak halkası; Return ve Boşluk eylemi çalıştırır.
    func islandActivatable(cornerRadius: CGFloat = IslandTheme.Radius.control, action: @escaping () -> Void) -> some View {
        modifier(IslandFocusRing(cornerRadius: cornerRadius))
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.return) { action(); return .handled }
            .onKeyPress(.space) { action(); return .handled }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, action)
    }

    /// Yalnızca renkle iletilen durum için görünür, renksiz ipucu: "Renk olmadan ayırt et" açıkken
    /// etkin öğenin altına ince bir çizgi çizer.
    func islandStateCue(_ active: Bool, cornerRadius: CGFloat = IslandTheme.Radius.control) -> some View {
        modifier(IslandStateCue(active: active, cornerRadius: cornerRadius))
    }
}

private struct IslandStateCue: ViewModifier {
    let active: Bool
    let cornerRadius: CGFloat
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.widgetIncreasedContrast) private var increasedContrast

    func body(content: Content) -> some View {
        content.overlay {
            if active, differentiate || increasedContrast {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(IslandTheme.Surface.outline, lineWidth: 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}
