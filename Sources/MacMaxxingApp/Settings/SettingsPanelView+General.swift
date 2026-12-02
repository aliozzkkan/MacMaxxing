import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var generalSection: some View {
        settingsCard(title: L10n.tr("Genel"), systemImage: "gearshape") {
            settingRow(title: L10n.tr("Dil"), subtitle: L10n.tr("Uygulama dili anında uygulanır")) {
                Picker(L10n.tr("Dil"), selection: Binding(
                    get: { language.selection }, set: { language.select($0) }
                )) {
                    Text(L10n.tr("Sistem")).tag("system")
                    ForEach(L10n.availableLanguages, id: \.self) { code in
                        Text(verbatim: AppLanguageStore.displayName(for: code)).tag(code)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
                .accessibilityIdentifier("settings.language")
            }
            settingRow(title: L10n.tr("Tema"), subtitle: L10n.tr("Uygulamanın açık/koyu görünümü")) {
                Picker(L10n.tr("Tema"), selection: $theme) {
                    Text(verbatim: L10n.tr("Sistem")).tag(AppTheme.system)
                    Text(verbatim: L10n.tr("Açık tema")).tag(AppTheme.light)
                    Text(verbatim: L10n.tr("Koyu tema")).tag(AppTheme.dark)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
                .appInteractiveHover(scale: 1.012)
            }

            settingRow(title: L10n.tr("Mac açılınca başlat"), subtitle: L10n.tr("MacMaxxing arka planda hazır başlar")) {
                Toggle("", isOn: $launchAtLogin)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(title: L10n.tr("Ayar yedeği"), subtitle: L10n.tr("Görünüm ve widget düzenini başka bir Mac'e taşı")) {
                HStack(spacing: 8) {
                    Button(L10n.tr("Dışa aktar")) { SettingsTransferService.exportSettings() }
                    Button(L10n.tr("İçe aktar")) {
                        flushPendingSave()
                        if SettingsTransferService.importSettings() { onSave(SettingsStore().load()) }
                    }
                }
                .buttonStyle(.bordered)
                .appInteractiveHover()
            }
        }
    }
}
