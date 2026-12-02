import MacMaxxingCore
import SwiftUI

/// Ayarlar > Davranış: adayı (çentik paneli, hap ve canlı aktivite) belirli durumlarda gizleme kuralları.
/// Varsayılan olarak ikisi de kapalıdır.
struct IslandHideSettingsView: View {
    let colorScheme: ColorScheme
    private let defaults = AppPreferences.shared

    @State private var preferences = IslandHidePreferences()

    private var palette: ProfileSettingsPalette { .init(colorScheme: colorScheme) }

    var body: some View {
        ProfileSettingsCard(palette: palette, title: L10n.tr("Adayı gizle"), systemImage: "eye.slash") {
            ProfileSettingsRow(
                palette: palette,
                title: L10n.tr("Tam ekran uygulamalarda gizle"),
                subtitle: L10n.tr("Öndeki uygulama bir ekranı tam ekran kaplarken ada ve hap yalnızca o ekranda gizlenir")
            ) {
                Toggle("", isOn: Binding(
                    get: { preferences.hidesInFullscreen },
                    set: { value in change { $0.hidesInFullscreen = value } }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(L10n.tr("Tam ekran uygulamalarda gizle"))
            }
            ProfileSettingsRow(
                palette: palette,
                title: L10n.tr("Şu uygulamalar öndeyken gizle"),
                subtitle: L10n.tr("Listedeki bir uygulama öndeyken ada tüm ekranlarda gizlenir; menü çubuğu simgesiyle yine açılabilir")
            ) {
                AppBundleListEditor(
                    palette: palette,
                    bundleIDs: Binding(
                        get: { preferences.hiddenAppBundleIDs },
                        set: { value in change { $0.hiddenAppBundleIDs = IslandHidePreferences.sanitized(value) } }
                    ),
                    limit: IslandHidePreferences.maximumApps
                )
                .frame(maxWidth: 280, alignment: .trailing)
            }
        }
        .onAppear { preferences = IslandHidePreferences.load(from: defaults) }
    }

    private func change(_ mutate: (inout IslandHidePreferences) -> Void) {
        var copy = preferences
        mutate(&copy)
        preferences = copy
        copy.save(to: defaults)
        NotificationCenter.default.post(name: IslandHidePreferences.didChange, object: nil)
    }
}
