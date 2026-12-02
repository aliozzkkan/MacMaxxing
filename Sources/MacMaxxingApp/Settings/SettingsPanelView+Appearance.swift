import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var appearanceSection: some View {
        VStack(spacing: 14) {
            // Yeni görünüm ve çentik özellikleri, bulunması kolay olsun diye sayfanın en üstünde.
            liquidGlassPreview
            AppearancePresetsSettingsView(colorScheme: resolvedColorScheme)

            primarySettingsCard(title: L10n.tr("Liquid Glass"), systemImage: "sparkles") {
                liquidGlassSettings
            }

            settingsCard(title: L10n.tr("Okunabilirlik"), systemImage: "textformat.size") {
                settingRow(
                    title: L10n.tr("Arayüz metin boyutu"),
                    subtitle: L10n.tr("Ada ve çentik yüzeylerindeki yazıları büyütür veya küçültür; widget başlıkları sabit kalır")
                ) {
                    Picker(L10n.tr("Arayüz metin boyutu"), selection: $interfaceTextSize) {
                        ForEach(IslandTextSize.allCases) { size in
                            Text(verbatim: size.title).tag(size.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
            }

            IslandCustomizationSettingsCards(textColor: primaryTextColor)

            primarySettingsCard(title: L10n.tr("Çentik özellikleri"), systemImage: "rectangle.topthird.inset.filled") {
                notchExtrasSettings
            }

            primarySettingsCard(title: L10n.tr("Canlı aktivite görünümü"), systemImage: "slider.horizontal.3") {
                LiveActivityAppearanceSettings(textColor: primaryTextColor)
            }

            primarySettingsCard(title: L10n.tr("Kilit ekranı"), systemImage: "lock.rectangle") {
                lockScreenSettings
            }

            settingsCard(title: L10n.tr("Panel"), systemImage: "rectangle.topthird.inset.filled") {
                settingRow(title: L10n.tr("Dashboard rengi"), subtitle: L10n.tr("Ana panelin arka plan rengi")) {
                    ColorPicker(L10n.tr("Dashboard rengi"), selection: $dashboardBackgroundColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }

                settingRow(title: L10n.tr("Dashboard cam yoğunluğu"), subtitle: L10n.tr("%0 düz seçili renk, %100 tamamen cam ve blur görünümü")) {
                    opacitySlider(value: $dashboardOpacity, range: AppSettings.dashboardOpacityRange)
                }

                settingRow(title: L10n.tr("Detay penceresi cam yoğunluğu"), subtitle: L10n.tr("%0 düz widget rengi, %100 tamamen cam ve blur görünümü")) {
                    opacitySlider(value: $detailPanelOpacity, range: AppSettings.detailPanelOpacityRange)
                }

                settingRow(title: L10n.tr("Çerçeve rengi"), subtitle: L10n.tr("Dashboard'un dış ve iç kenar çizgileri")) {
                    ColorPicker(L10n.tr("Çerçeve rengi"), selection: $dashboardBorderColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }
            }

            settingsCard(title: L10n.tr("Widgetlar"), systemImage: "square.grid.2x2") {
                settingRow(title: L10n.tr("Tüm widgetların rengi"), subtitle: L10n.tr("Özel renk seçilmemiş bütün widgetların ortak arka planı")) {
                    ColorPicker(L10n.tr("Tüm widgetların rengi"), selection: $dashboardWidgetColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }

                settingRow(title: L10n.tr("Tüm widgetların opaklığı"), subtitle: L10n.tr("Bütün widget kartlarının yüzey opaklığını birlikte ayarlar")) {
                    HStack(spacing: 10) {
                        Slider(
                            value: bulkWidgetOpacityBinding,
                            in: Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.lowerBound)...Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.upperBound),
                            step: Double(WidgetAppearancePreferences.opacityStep)
                        )
                        .frame(width: 150)
                        .appInteractiveHover(scale: 1.006)

                        Text(bulkWidgetOpacityTitle)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(secondaryTextColor)
                            .frame(width: 46, alignment: .trailing)
                    }
                }

                settingRow(title: L10n.tr("Tüm widget detaylarının opaklığı"), subtitle: L10n.tr("Detay içeriklerini değiştirmeden bütün detay sayfası arka planlarını birlikte ayarlar")) {
                    HStack(spacing: 10) {
                        Slider(
                            value: bulkWidgetDetailOpacityBinding,
                            in: Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.lowerBound)...Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.upperBound),
                            step: Double(WidgetAppearancePreferences.opacityStep)
                        )
                        .frame(width: 150)
                        .appInteractiveHover(scale: 1.006)

                        Text(bulkWidgetDetailOpacityTitle)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(secondaryTextColor)
                            .frame(width: 46, alignment: .trailing)
                    }
                }
            }

            settingsCard(title: L10n.tr("Kontroller"), systemImage: "switch.2") {
                accentPalettePicker

                settingRow(title: L10n.tr("Buton ve vurgu rengi"), subtitle: L10n.tr("Butonlar, aktif ikonlar ve seçim vurguları")) {
                    ColorPicker(L10n.tr("Buton ve vurgu rengi"), selection: $dashboardButtonColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }
            }

            settingsCard(title: L10n.tr("Simgeler"), systemImage: "app.badge") {
                iconPersonalizationSettings
            }

            settingsCard(title: L10n.tr("Varsayılanlar"), systemImage: "arrow.counterclockwise") {
                settingRow(title: L10n.tr("Varsayılan görünüm"), subtitle: L10n.tr("Renkleri, cam ayarlarını, cam tonunu ve simgeleri uygulamanın ilk görünümüne döndürür")) {
                    Button(L10n.tr("Varsayılana dön"), action: resetAppearanceColors)
                        .buttonStyle(.bordered)
                        .appInteractiveHover()
                }
            }
        }
    }

    func opacitySlider(
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 10) {
            Slider(value: value, in: range, step: 0.05)
                .frame(width: 150)
                .appInteractiveHover(scale: 1.006)

            Text(verbatim: L10n.tr("%\(Int((value.wrappedValue * 100).rounded()))"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 38, alignment: .trailing)
        }
    }

    /// 12 hazır vurgu rengi.
    var accentPalettePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Hazır renkler"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(L10n.tr("Bir renge tıklayarak vurgu rengini seç; Cam tonu \"Vurgu rengini izle\" ise cam da o renge boyanır."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }
            AccentSwatchRow(selection: $dashboardButtonColor, primaryText: primaryTextColor, separator: separatorColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    /// Menü çubuğu simgesi ve uygulama simgesi rengi; değişiklik hemen uygulanır.
    @ViewBuilder
    var iconPersonalizationSettings: some View {
        let personalization = AppIconPersonalization.shared
        settingRow(
            title: L10n.tr("Menü çubuğu simgesi"),
            subtitle: L10n.tr("Ekranın üstündeki menü çubuğunda MacMaxxing için gösterilen simge")
        ) {
            StatusItemSymbolPicker(
                selection: iconPreferences.statusSymbol,
                accent: dashboardButtonColor,
                primaryText: primaryTextColor,
                separator: separatorColor
            ) { symbol in
                personalization.update { $0.statusSymbol = symbol }
                iconPreferences = personalization.preferences
            }
        }
        settingRow(
            title: L10n.tr("Uygulama simgesi rengi"),
            subtitle: L10n.tr("Uyarılarda, karşılama turunda ve uygulama içi pencerelerde görünür. Uygulama Dock'ta görünmez; Finder'daki dosya simgesi değişmez.")
        ) {
            AppIconVariantPicker(
                selection: iconPreferences.appIcon,
                accent: dashboardButtonColor,
                primaryText: primaryTextColor,
                separator: separatorColor,
                image: { personalization.previewImage(for: $0) }
            ) { variant in
                personalization.update { $0.appIcon = variant }
                iconPreferences = personalization.preferences
            }
        }
    }

    /// Çentik bağlantısı için önizlemeli stil seçici; her kutu gerçek panel şekliyle çizilir.
    var notchConnectorStylePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Çentik bağlantısı stili"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(notchConnectorStyle.summary)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(DashboardNotchConnectorStyle.allCases, id: \.self) { style in
                    notchConnectorStyleTile(style)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    func notchConnectorStyleTile(_ style: DashboardNotchConnectorStyle) -> some View {
        let isSelected = notchConnectorStyle == style
        let accent = dashboardButtonColor
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                notchConnectorStyle = style
            }
        } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .top) {
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.42, blue: 0.62), Color(red: 0.2, green: 0.46, blue: 0.5)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    // Gerçek panel oranları küçük kutuya sığmaz; önizleme kendi ölçüsüyle
                    // çizilir ve genişlik ayarını aynı kuralla yansıtır.
                    let scale = Double(notchConnectorWidthPercentage) / 100
                    DashboardNotchPanelShape(
                        connectorMetrics: DashboardNotchConnectorMetrics(
                            height: 20,
                            bridgeWidth: max(44 * scale, 6),
                            shoulderWidth: 28 * scale
                        ),
                        cornerRadius: 12,
                        style: style
                    )
                    .fill(Color.black)
                    .frame(width: 200, height: 58)
                }
                .frame(height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 5) {
                    Text(style.title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accent)
                    }
                }
                .foregroundStyle(primaryTextColor)
            }
            .padding(6)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? accent : separatorColor, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.015)
        .accessibilityLabel(style.title)
        .accessibilityHint(style.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(style.summary)
    }

    var notchConnectorWidthControl: some View {
        let range = DashboardAppearance.notchConnectorWidthRange
        return HStack(spacing: 8) {
            Button {
                notchConnectorWidthPercentage = max(notchConnectorWidthPercentage - 5, range.lowerBound)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(notchConnectorWidthPercentage == range.lowerBound)
            .accessibilityLabel(L10n.tr("Çentik bağlantısını daralt"))

            Slider(
                value: Binding(
                    get: { Double(notchConnectorWidthPercentage) },
                    set: { notchConnectorWidthPercentage = Int(($0 / 5).rounded()) * 5 }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .frame(width: 150)
            .appInteractiveHover(scale: 1.006)

            Button {
                notchConnectorWidthPercentage = min(notchConnectorWidthPercentage + 5, range.upperBound)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(notchConnectorWidthPercentage == range.upperBound)
            .accessibilityLabel(L10n.tr("Çentik bağlantısını genişlet"))

            Text(verbatim: L10n.tr("%\(notchConnectorWidthPercentage)"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 40, alignment: .trailing)

            Button(L10n.tr("Sıfırla")) {
                notchConnectorWidthPercentage = 100
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .disabled(notchConnectorWidthPercentage == 100)
        }
    }

    func resetAppearanceColors() {
        let appearance = DashboardAppearance.default
        dashboardBackgroundColor = appearance.backgroundColor.swiftUIColor
        dashboardWidgetColor = appearance.widgetColor.swiftUIColor
        dashboardButtonColor = appearance.buttonColor.swiftUIColor
        dashboardBorderColor = appearance.borderColor.swiftUIColor
        dashboardUsesDarkOverlay = appearance.usesDarkOverlay
        liquidGlass = appearance.liquidGlass
        notchExtras = appearance.notchExtras
        AppIconPersonalization.shared.reset()
        iconPreferences = AppIconPersonalization.shared.preferences
    }
}
