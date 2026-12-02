import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var behaviorSection: some View {
        VStack(spacing: 14) {
            ContextProfilesSettingsView(colorScheme: resolvedColorScheme)
            IslandHideSettingsView(colorScheme: resolvedColorScheme)
            settingsCard(title: L10n.tr("Ekran Görüntüsü Rafı"), systemImage: "rectangle.stack") {
                settingRow(
                    title: L10n.tr("Yeni ekran görüntülerini rafta göster"),
                    subtitle: L10n.tr("Yeni çekimler sağ altta karar verene kadar yukarı doğru birikir")
                ) {
                    Toggle("", isOn: $screenshotShelfEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                        .accessibilityLabel(L10n.tr("Ekran Görüntüsü Rafı"))
                }

                settingRow(
                    title: L10n.tr("macOS önizlemesinin yerine kullan"),
                    subtitle: L10n.tr("Sistem önizlemesini kapatır; görüntüler MacMaxxing rafına daha hızlı gelir")
                ) {
                    Toggle("", isOn: $screenshotShelfReplacesSystemThumbnail)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!screenshotShelfEnabled)
                        .appInteractiveHover(scale: 1.012)
                        .accessibilityLabel(L10n.tr("MacMaxxing rafını sistem önizlemesinin yerine kullan"))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label(L10n.tr("Sakla dosyayı yerinde bırakır; Sil Çöp Sepeti'ne taşır."), systemImage: "tray.and.arrow.down")
                    Label(L10n.tr("Bir görseli Codex, Finder, Mail veya başka bir uygulamaya sürükleyebilirsin."), systemImage: "hand.draw")
                }
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            settingsCard(title: L10n.tr("Davranış"), systemImage: "cursorarrow.motionlines") {
                settingRow(title: L10n.tr("Yenileme hızı"), subtitle: L10n.tr("Düşük değer daha canlı, yüksek değer daha sakin çalışır")) {
                    Picker(L10n.tr("Yenileme"), selection: $refreshIntervalSeconds) {
                        ForEach(AppSettings.allowedRefreshIntervals, id: \.self) { value in
                            Text(verbatim: L10n.tr("\(value) sn")).tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                    .appInteractiveHover(scale: 1.012)
                }
            }
        }
    }
}
