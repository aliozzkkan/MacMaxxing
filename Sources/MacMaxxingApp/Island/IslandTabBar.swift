import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Adanın altında, adadan ayrı yüzen kapsül sekme çubuğu: ada ile aynı siyah/cam malzeme, kendi gölgesi.
/// Seçili sekme `matchedGeometryEffect` ile kayar.
struct IslandTabBar: View {
    @ObservedObject var model: IslandModel
    /// `nil` = cam yok (saydamlık azaltıldı): düz siyah.
    var material: LiquidGlassMaterial?
    var glassOpacity: Double = 0.9
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let itemSize = CGSize(width: 46, height: 28)
    static let inset: CGFloat = 4
    static var size: CGSize {
        let count = CGFloat(IslandTab.allCases.count)
        return CGSize(
            width: itemSize.width * count + 2 * (count - 1) + inset * 2,
            height: itemSize.height + inset * 2
        )
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(IslandTab.allCases) { tab in
                tabButton(tab)
            }
        }
        .padding(Self.inset)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { surface }
        .clipShape(Capsule())
        .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.hairline))
        .shadow(color: .black.opacity(0.32), radius: 9, x: 0, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilitySortPriority(3)
    }

    @ViewBuilder
    private var surface: some View {
        if let material {
            LiquidGlassPanelBackground(
                material: material,
                shape: AnyShape(Capsule()),
                opacity: glassOpacity,
                connectorHeight: 0,
                panelHeight: Self.size.height,
                visibleHeight: Self.size.height,
                edge: .none
            )
        } else {
            Color.black.opacity(0.94)
        }
    }

    private func tabButton(_ tab: IslandTab) -> some View {
        let selected = model.selectedTab == tab
        return Button {
            model.select(tab, reduceMotion: reduceMotion)
        } label: {
            Image(systemName: tab.symbol)
                .islandFont(IslandTheme.Typography.symbolMedium)
                .frame(width: Self.itemSize.width, height: Self.itemSize.height)
                .foregroundStyle(WidgetInk.fg(selected ? 0.98 : 0.55))
                .background {
                    if selected {
                        Capsule()
                            .fill(IslandTheme.Surface.fillStrong)
                            .matchedGeometryEffect(id: "island-tab-highlight", in: highlight)
                    }
                }
                .islandStateCue(selected, cornerRadius: Self.itemSize.height / 2)
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .keyboardShortcut(KeyEquivalent(tab.shortcutKey), modifiers: .command)
        .help(tab.title)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Kapsül biçimli ince çerçeve. `Capsule().strokeBorder` kapanış noktasında (sol/sağ uç) küçük
/// çizgi kalıntısı bırakabildiğinden yuvarlatılmış dikdörtgenle çizilir.
struct IslandCapsuleOutline: View {
    var color: AnyShapeStyle
    var lineWidth: CGFloat = 0.75

    init<S: ShapeStyle>(color: S, lineWidth: CGFloat = 0.75) {
        self.color = AnyShapeStyle(color)
        self.lineWidth = lineWidth
    }

    var body: some View {
        GeometryReader { proxy in
            RoundedRectangle(cornerRadius: min(proxy.size.width, proxy.size.height) / 2, style: .circular)
                .strokeBorder(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }
}
