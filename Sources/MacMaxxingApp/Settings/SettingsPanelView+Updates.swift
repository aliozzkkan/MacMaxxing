import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var updatesSection: some View {
        settingsCard(title: L10n.tr("Güncellemeler"), systemImage: "arrow.down.circle") {
            InlineUpdateStatusView(driver: .shared, onCheck: onCheckForUpdates)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
    }
}
