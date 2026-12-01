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
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(IslandTheme.Text.secondary)
            .lineLimit(1)
            .fixedSize()
            ForEach(actions, id: \.self) { action in
                Button {
                    model.runShelfAction(action, on: items)
                    model.dismissRecentShelf()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: action.symbol).font(.system(size: 10, weight: .semibold))
                        Text(verbatim: action.stripTitle).font(.system(size: 11, weight: .semibold))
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
                    .font(.system(size: 10, weight: .bold))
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
