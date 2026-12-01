import AppKit
import MacMaxxingCore
import SwiftUI

/// Ana sekme: kullanıcının seçtiği öğeler yan yana (varsayılan: solda oynatıcı, sağda bugünün
/// takvimi). Satır dikey ortalanır; dış boşluk 20 pt. Ayrıntı `IslandHomeGridView` içinde.
struct IslandHomeView: View {
    @ObservedObject var model: IslandModel

    var body: some View {
        IslandHomeGridView(model: model)
            .padding(IslandTheme.Spacing.outer)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Sütunlar arasındaki 24 pt'lik boşluğun ortasında ince ayırıcı.
struct IslandColumnDivider: View {
    var body: some View {
        Rectangle()
            .fill(IslandTheme.Surface.divider)
            .frame(width: 0.5)
            .padding(.vertical, 6)
            .padding(.horizontal, IslandTheme.Spacing.columnGap / 2)
            .accessibilityHidden(true)
    }
}
