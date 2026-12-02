import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var logsSection: some View {
        settingsCard(title: L10n.tr("Loglar"), systemImage: "doc.text.magnifyingglass") {
            settingRow(title: L10n.tr("Tanılama dosyası"), subtitle: logPath.isEmpty ? L10n.tr("Log yolu hazırlanıyor") : logPath) {
                Button(L10n.tr("Finder'da göster"), action: onRevealLogs)
                    .appInteractiveHover()
            }
        }
    }
}
