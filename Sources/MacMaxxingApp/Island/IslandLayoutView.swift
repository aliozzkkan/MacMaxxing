import MacMaxxingCore
import SwiftUI

/// Sekme değişiminde içeriğin hafif bulanıklıktan netleşerek girip çıkması.
private struct IslandContentFade: ViewModifier {
    let amount: CGFloat

    func body(content: Content) -> some View {
        content
            .blur(radius: 8 * amount)
            .opacity(1 - amount)
            .scaleEffect(1 - 0.03 * amount, anchor: .top)
    }
}

extension AnyTransition {
    static func islandContent(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .modifier(active: IslandContentFade(amount: 1), identity: IslandContentFade(amount: 0))
    }
}

/// Ada düzeni: çentik bölgesinin altında seçili sekmenin içeriği. Sekme çubuğu adanın dışında,
/// ayrı bir kapsüldür (`IslandTabBar`). Widgetlar sekmesi mevcut ızgarayı taşır.
/// Görünüm kendi boyutunu `IslandLayoutMetrics.bodySize` ile belirler; şekil ve arka plan dışarıdadır.
struct IslandLayoutView<Widgets: View>: View {
    @ObservedObject var model: IslandModel
    /// Widget ızgarasının (çentik köprüsü hariç) boyutu.
    let gridSize: CGSize
    let connectorHeight: CGFloat
    @ViewBuilder var widgets: () -> Widgets

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tab = model.selectedTab
        let size = model.bodySize(gridSize: gridSize)
        VStack(spacing: 0) {
            Color.clear
                .frame(height: connectorHeight)
                .allowsHitTesting(false)

            ZStack(alignment: .top) {
                tabContent(tab, size: size)
                    .id(tab)
                    .transition(.islandContent(reduceMotion: reduceMotion))
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .accessibilitySortPriority(2)
        }
        .frame(width: size.width, height: size.height + connectorHeight, alignment: .top)
    }

    @ViewBuilder
    private func tabContent(_ tab: IslandTab, size: CGSize) -> some View {
        switch tab {
        case .home:
            IslandHomeView(model: model)
                .frame(width: size.width, height: size.height, alignment: .top)
        case .media:
            IslandMediaTabView(model: model)
                .frame(width: size.width, height: size.height, alignment: .top)
        case .shelf:
            IslandShelfView(model: model)
                .frame(width: size.width, height: size.height, alignment: .top)
        case .widgets:
            widgets()
                .frame(width: gridSize.width, height: gridSize.height, alignment: .top)
        }
    }
}
