import MacMaxxingCore
import SwiftUI

/// What a package's settings surface shows. The right-click panel and Settings → Widgets use the
/// same list, so both offer the same choices; a package that is not installed keeps its size and
/// appearance choices (they are host preferences), only its own content settings are gone.
enum PackageWidgetSettingsSection: Equatable {
    case size
    case appearance
    case content

    static func sections(isAvailable: Bool) -> [PackageWidgetSettingsSection] {
        isAvailable ? [.size, .appearance, .content] : [.size, .appearance]
    }
}

/// The per-widget appearance choices (colours, opacity, text size) both settings surfaces show
/// for package widgets. Edits `WidgetPreferences` keys the package tile reads.
struct WidgetAppearanceSettingsSection: View {
    @Binding var preferences: WidgetPreferences
    /// The dashboard colours used while the widget follows them.
    let dashboardSurfaceColor: Color
    let dashboardActionColor: Color
    var primaryTextColor: Color = .white.opacity(0.86)
    var secondaryTextColor: Color = .white.opacity(0.42)

    static let editedTextKeys = [WidgetAppearancePreferences.surfaceColorKey, WidgetAppearancePreferences.actionColorKey]
    static let editedIntegerKeys = [
        WidgetAppearancePreferences.opacityPercentageKey,
        WidgetAppearancePreferences.detailOpacityPercentageKey,
        WidgetTextSizing.optionKey
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(L10n.tr("Genel widget renklerini kullan"), L10n.tr("Kapalıyken bu widget için ayrı yüzey ve vurgu renkleri seçebilirsin")) {
                Toggle("", isOn: usesDashboardColors)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            row(L10n.tr("Widget rengi"), L10n.tr("Bu kartın yüzey rengini değiştirir")) {
                ColorPicker(L10n.tr("Widget rengi"), selection: color(WidgetAppearancePreferences.surfaceColorKey, fallback: dashboardSurfaceColor), supportsOpacity: false)
                    .labelsHidden()
                    .disabled(WidgetAppearancePreferences.usesDashboardColors(in: preferences))
            }
            row(L10n.tr("Buton ve vurgu rengi"), L10n.tr("Aktif kontroller ve widget vurguları")) {
                ColorPicker(L10n.tr("Buton ve vurgu rengi"), selection: color(WidgetAppearancePreferences.actionColorKey, fallback: dashboardActionColor), supportsOpacity: false)
                    .labelsHidden()
                    .disabled(WidgetAppearancePreferences.usesDashboardColors(in: preferences))
            }
            row(L10n.tr("Widget opaklığı"), L10n.tr("Kartın dashboard üzerinde ne kadar görünür olacağını ayarlar")) {
                percentSlider(WidgetAppearancePreferences.opacityPercentageKey, value: WidgetAppearancePreferences.opacityPercentage(in: preferences))
            }
            row(L10n.tr("Detay sayfası opaklığı"), L10n.tr("İçeriği değiştirmeden bu widgetın detay arka planını ayarlar")) {
                percentSlider(WidgetAppearancePreferences.detailOpacityPercentageKey, value: WidgetAppearancePreferences.detailOpacityPercentage(in: preferences))
            }
            row(L10n.tr("Yazı boyutu"), L10n.tr("Yalnızca bu widget içindeki yazıları değiştirir")) {
                Stepper(
                    L10n.tr("%\(preferences.fontSizePercentage)"),
                    value: Binding(
                        get: { preferences.fontSizePercentage },
                        set: { preferences.integerOptions[WidgetTextSizing.optionKey] = WidgetTextSizing.sanitized($0) }
                    ),
                    in: WidgetTextSizing.allowedPercentageRange,
                    step: WidgetTextSizing.step
                )
                .frame(width: 112)
            }
        }
    }

    private var usesDashboardColors: Binding<Bool> {
        Binding(
            get: { WidgetAppearancePreferences.usesDashboardColors(in: preferences) },
            set: { follows in
                if follows {
                    for key in Self.editedTextKeys { preferences.textOptions.removeValue(forKey: key) }
                } else {
                    preferences.textOptions[WidgetAppearancePreferences.surfaceColorKey] = dashboardSurfaceColor.appColorValue.rawValue
                    preferences.textOptions[WidgetAppearancePreferences.actionColorKey] = dashboardActionColor.appColorValue.rawValue
                }
            }
        )
    }

    private func color(_ key: String, fallback: Color) -> Binding<Color> {
        Binding(
            get: { preferences.textOptions[key].flatMap(AppColorValue.init(rawValue:))?.swiftUIColor ?? fallback },
            set: { preferences.textOptions[key] = $0.appColorValue.rawValue }
        )
    }

    private func percentSlider(_ key: String, value: Int) -> some View {
        HStack(spacing: 8) {
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { preferences.integerOptions[key] = Int($0.rounded()) }
                ),
                in: Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.lowerBound)...Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.upperBound),
                step: Double(WidgetAppearancePreferences.opacityStep)
            )
            .frame(width: 96)
            Text(verbatim: L10n.tr("%\(value)"))
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 34, alignment: .trailing)
        }
    }

    private func row<Control: View>(_ title: String, _ subtitle: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(verbatim: subtitle)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control()
        }
    }
}
