import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// "Az önce eklendi" şeridi: bırakılan dosyalara uygulanabilir en fazla 4 eylem kapsül düğmesi ve
/// kapatma düğmesi. İnce, düşük kontrastlı çerçeve; dolgulu dekoratif kutu yok.
struct IslandShelfRecentStrip: View {
    @ObservedObject var model: IslandModel
    let items: [FileShelfItem]
    let actions: [FileShelfTrayAction]

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text(verbatim: L10n.tr("Az önce eklendi"))
                if items.count > 1 {
                    Text(verbatim: "· \(items.count)").monospacedDigit()
                }
            }
            .islandFont(IslandTheme.Typography.detailStrong)
            .foregroundStyle(IslandTheme.Text.secondary)
            .lineLimit(1)
            .fixedSize()
            ForEach(actions, id: \.self) { action in
                Button {
                    model.runShelfAction(action, on: items)
                    model.dismissRecentShelf()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: action.symbol).islandFont(IslandTheme.Typography.microPlainStrong)
                        Text(verbatim: action.stripTitle).islandFont(IslandTheme.Typography.smallStrong)
                    }
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.outline))
                    .contentShape(Capsule())
                }
                .buttonStyle(IslandButtonStyle())
                .help(action.title)
                .accessibilityLabel(action.title)
            }
            Spacer(minLength: 0)
            Button {
                model.dismissRecentShelf()
            } label: {
                Image(systemName: "xmark")
                    .islandFont(IslandTheme.Typography.microBold)
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(IslandButtonStyle())
            .help(L10n.tr("Kapat"))
            .accessibilityLabel(L10n.tr("Kapat"))
        }
        .frame(height: 28)
        .accessibilityElement(children: .contain)
    }
}
