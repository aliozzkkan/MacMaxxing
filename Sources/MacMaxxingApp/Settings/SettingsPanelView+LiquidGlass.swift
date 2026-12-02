import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    /// Mevcut Liquid Glass seçimlerini yansıtan küçük, canlı ada maketi.
    var liquidGlassPreview: some View {
        let enabled = liquidGlass.isEnabled
        let isIsland = enabled && liquidGlass.usesIslandLayout
        let material = liquidGlass.material
        let caption: String = enabled
            ? (isIsland ? L10n.tr("Ada düzeni") : L10n.tr("Klasik düzen")) + " · " + liquidGlass.material.title
                + " · " + liquidGlass.panelTheme.title
            : L10n.tr("Liquid Glass kapalı")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.tr("Canlı önizleme"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Spacer(minLength: 8)
                Text(caption)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            ZStack(alignment: .top) {
                glassPreviewWallpaper
                VStack(spacing: 5) {
                    miniIsland(isIsland: isIsland, material: material, enabled: enabled)
                    if isIsland {
                        HStack(spacing: 8) {
                            ForEach(0..<3, id: \.self) { index in
                                Image(systemName: ["house.fill", "square.grid.2x2.fill", "tray.fill"][index])
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(.white.opacity(index == 0 ? 0.95 : 0.5))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 124)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(separatorColor, lineWidth: 1)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(L10n.tr("Canlı önizleme") + ": " + caption))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(rowSurfaceColor)
        )
    }

    /// Önizlemedeki ada açık temada mı çizilsin (Sistem temasında macOS görünümüne bakar).
    var previewUsesLightTheme: Bool {
        liquidGlass.material.isGlass && liquidGlass.panelTheme.isLight(systemIsDark: systemIsDark)
    }

    /// Önizlemede cam tonunun okunurluk için kısılmış hâli.
    func glassPreviewWash(light: Bool) -> (color: Color, opacity: Double)? {
        guard liquidGlass.material.isGlass,
              let tint = liquidGlass.glassTint.resolvedColor(accent: dashboardButtonColor.appColorValue) else { return nil }
        let opacity = LiquidGlassTintContrast.clampedOpacity(
            requested: liquidGlass.material == .clear ? 0.18 : 0.3, color: tint, isLight: light
        )
        return (tint.swiftUIColor, opacity)
    }

    /// Önizlemelerin ortak zemini: keskin şekiller camın neyi gösterdiğini belli eder.
    var glassPreviewWallpaper: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.98, green: 0.62, blue: 0.32), Color(red: 0.86, green: 0.3, blue: 0.56), Color(red: 0.3, green: 0.36, blue: 0.86)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            GeometryReader { proxy in
                Circle().fill(Color.white.opacity(0.92))
                    .frame(width: proxy.size.height * 0.6, height: proxy.size.height * 0.6)
                    .offset(x: proxy.size.width * 0.14, y: proxy.size.height * 0.2)
                Capsule().fill(Color(red: 0.08, green: 0.1, blue: 0.2).opacity(0.85))
                    .frame(width: proxy.size.width * 0.42, height: proxy.size.height * 0.14)
                    .offset(x: proxy.size.width * 0.5, y: proxy.size.height * 0.56)
            }
        }
    }

    /// Önizlemede cam türünün yoğunluğu; bulanıklık çizilmediği için Derin Cam biraz daha örtücüdür.
    func glassPreviewFill(_ material: LiquidGlassMaterial, light: Bool) -> Color {
        if material == .solid { return .black }
        let base: Color = light ? .white : .black
        return base.opacity(material == .deep ? 0.86 : 0.3)
    }

    func miniIsland(isIsland: Bool, material: LiquidGlassMaterial, enabled: Bool) -> some View {
        let isClear = material == .clear
        let light = enabled && previewUsesLightTheme
        let ink: Color = light ? Color(red: 0.06, green: 0.07, blue: 0.1) : .white
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16, style: .continuous)
        return VStack(spacing: 6) {
            if isIsland {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(colors: [dashboardButtonColor, dashboardButtonColor.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(ink.opacity(0.85)).frame(width: 70, height: 4)
                        Capsule().fill(ink.opacity(0.4)).frame(width: 46, height: 3)
                        Capsule().fill(ink.opacity(0.18)).frame(height: 2)
                            .overlay(alignment: .leading) { Capsule().fill(dashboardButtonColor).frame(width: 38, height: 2) }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ink.opacity(0.1))
                            .frame(height: 30)
                    }
                }
                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ink.opacity(0.1))
                            .frame(height: 22)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: isIsland ? 210 : 250)
        .background {
            if !enabled {
                shape.fill(Color(red: 0.12, green: 0.14, blue: 0.13))
            } else {
                shape.fill(glassPreviewFill(material, light: light))
                    .overlay {
                        if let wash = glassPreviewWash(light: light) {
                            shape.fill(wash.color.opacity(wash.opacity))
                        }
                    }
                    .overlay(shape.strokeBorder(
                        (light ? Color.black : Color.white).opacity(isClear ? 0.32 : (material == .solid ? 0.08 : 0.14)),
                        lineWidth: 0.5
                    ))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isIsland)
    }

    /// Liquid Glass ana anahtarı ve (açıkken) alt seçenekleri.
    @ViewBuilder
    var liquidGlassSettings: some View {
        settingRow(
            title: L10n.tr("Liquid Glass görünüm"),
            subtitle: L10n.tr("Çentikten büyüyen açılış, cam yüzey, sade kartlar ve kapak renkli medya. Kapalıyken klasik görünüm kullanılır.")
        ) {
            Toggle(L10n.tr("Liquid Glass görünüm"), isOn: liquidGlassBinding(.isEnabled))
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        if liquidGlass.isEnabled {
            liquidGlassMaterialPicker
            liquidGlassPanelThemePicker
            liquidGlassTintPicker

            settingRow(
                title: L10n.tr("Çentikten büyüyen açılış"),
                subtitle: L10n.tr("Seçili açılış animasyonunun yerine geçer")
            ) {
                Toggle(L10n.tr("Çentikten büyüyen açılış"), isOn: liquidGlassBinding(.morph))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(
                title: L10n.tr("Ada düzeni"),
                subtitle: L10n.tr("Panel, büyük oynatıcı ve bugünün takvimiyle tek bir ada olarak açılır; widget ızgarası Widgetlar sekmesine taşınır.")
            ) {
                Toggle(L10n.tr("Ada düzeni"), isOn: liquidGlassBinding(.island))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            if liquidGlass.islandLayoutActive {
                settingRow(
                    title: L10n.tr("Ana ekran"),
                    subtitle: L10n.tr("Oynatıcı, takvim ve paket widgetlarını en çok dört birimlik satırda sırala, boyutlandır. Adaya sağ tıklayıp da açabilirsin.")
                ) {
                    Button(L10n.tr("Düzenle")) { IslandModel.shared.requestHomeEditing() }
                        .appInteractiveHover(scale: 1.012)
                }
            }

            settingRow(
                title: L10n.tr("Sade kartlar"),
                subtitle: L10n.tr("Yarı saydam yüzey ve ince ışık kenarı; ağır kontur yok")
            ) {
                Toggle(L10n.tr("Sade kartlar"), isOn: liquidGlassBinding(.cards))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(
                title: L10n.tr("Medya kapak rengi ve dalga formu"),
                subtitle: L10n.tr("Kapaktan çıkan renk medya kontrollerinin vurgusunu boyar")
            ) {
                Toggle(L10n.tr("Medya kapak rengi ve dalga formu"), isOn: liquidGlassBinding(.tint))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(
                title: L10n.tr("Düşük Güç Modunda düz yüzey"),
                subtitle: L10n.tr("Düşük Güç Modu açıkken cam yerine düz siyah yüzey kullanır")
            ) {
                Toggle(L10n.tr("Düşük Güç Modunda düz yüzey"), isOn: liquidGlassBinding(.solid))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }
        }
    }

    enum LiquidGlassFlag {
        case isEnabled, morph, cards, tint, solid, island
    }

    func liquidGlassBinding(_ flag: LiquidGlassFlag) -> Binding<Bool> {
        Binding(
            get: {
                switch flag {
                case .isEnabled: return liquidGlass.isEnabled
                case .morph: return liquidGlass.usesMorphTransition
                case .cards: return liquidGlass.usesMinimalCards
                case .tint: return liquidGlass.usesMediaArtworkTint
                case .solid: return liquidGlass.usesSolidInLowPowerMode
                case .island: return liquidGlass.usesIslandLayout
                }
            },
            set: { newValue in
                let current = liquidGlass
                liquidGlass = LiquidGlassAppearance(
                    isEnabled: flag == .isEnabled ? newValue : current.isEnabled,
                    material: current.material,
                    usesMorphTransition: flag == .morph ? newValue : current.usesMorphTransition,
                    usesMinimalCards: flag == .cards ? newValue : current.usesMinimalCards,
                    usesMediaArtworkTint: flag == .tint ? newValue : current.usesMediaArtworkTint,
                    usesSolidInLowPowerMode: flag == .solid ? newValue : current.usesSolidInLowPowerMode,
                    usesIslandLayout: flag == .island ? newValue : current.usesIslandLayout,
                    panelTheme: current.panelTheme,
                    glassTint: current.glassTint
                )
            }
        )
    }

    var liquidGlassMaterialPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Cam türü"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(liquidGlass.material.summary)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                ForEach(LiquidGlassMaterial.allCases, id: \.self) { material in
                    liquidGlassMaterialTile(material)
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

    /// Panel teması: koyu (varsayılan), açık veya sistem.
    var liquidGlassPanelThemePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Panel teması"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(liquidGlass.material.isGlass
                     ? liquidGlass.panelTheme.summary
                     : L10n.tr("Düz Siyah seçiliyken cam olmadığı için panel teması uygulanmaz."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            Picker(L10n.tr("Panel teması"), selection: Binding(
                get: { liquidGlass.panelTheme },
                set: { liquidGlass = liquidGlass.withPanelTheme($0) }
            )) {
                ForEach(LiquidGlassPanelTheme.allCases, id: \.self) { theme in
                    Text(theme.title).tag(theme)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!liquidGlass.material.isGlass)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .opacity(liquidGlass.material.isGlass ? 1 : 0.55)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    enum GlassTintKind: Hashable { case neutral, accent, custom }

    /// Cam tonu: nötr, vurgu rengini izle veya özel renk.
    var liquidGlassTintPicker: some View {
        let isGlass = liquidGlass.material.isGlass
        let kind = Binding<GlassTintKind>(
            get: {
                switch liquidGlass.glassTint {
                case .neutral: return .neutral
                case .accent: return .accent
                case .custom: return .custom
                }
            },
            set: { newKind in
                switch newKind {
                case .neutral: liquidGlass = liquidGlass.withGlassTint(.neutral)
                case .accent: liquidGlass = liquidGlass.withGlassTint(.accent)
                case .custom:
                    if case .custom = liquidGlass.glassTint { return }
                    liquidGlass = liquidGlass.withGlassTint(.custom(dashboardButtonColor.appColorValue))
                }
            }
        )
        let customColor = Binding<Color>(
            get: {
                if case .custom(let color) = liquidGlass.glassTint { return color.swiftUIColor }
                return dashboardButtonColor
            },
            set: { liquidGlass = liquidGlass.withGlassTint(.custom($0.appColorValue)) }
        )
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Cam tonu"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(isGlass
                     ? L10n.tr("Camı hafifçe boyar; yazılar okunur kalsın diye ton otomatik kısılır. Medya kapak rengi yalnızca medya kontrollerini boyar.")
                     : L10n.tr("Düz Siyah seçiliyken cam olmadığı için cam tonu uygulanmaz."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                Picker(L10n.tr("Cam tonu"), selection: kind) {
                    Text(L10n.tr("Nötr")).tag(GlassTintKind.neutral)
                    Text(L10n.tr("Vurgu rengini izle")).tag(GlassTintKind.accent)
                    Text(L10n.tr("Özel renk")).tag(GlassTintKind.custom)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if case .custom = liquidGlass.glassTint {
                    ColorPicker(L10n.tr("Özel cam tonu"), selection: customColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }
            }
            .disabled(!isGlass)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .opacity(isGlass ? 1 : 0.55)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    func liquidGlassMaterialTile(_ material: LiquidGlassMaterial) -> some View {
        let isSelected = liquidGlass.material == material
        let accent = dashboardButtonColor
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                liquidGlass = liquidGlass.withMaterial(material)
            }
        } label: {
            VStack(spacing: 7) {
                let light = liquidGlass.isEnabled && previewUsesLightTheme
                let ink: Color = light ? Color(red: 0.06, green: 0.07, blue: 0.1) : .white
                ZStack {
                    glassPreviewWallpaper
                    glassPreviewFill(material, light: light)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(ink.opacity(0.9)).frame(width: 62, height: 5)
                        Capsule().fill(ink.opacity(0.5)).frame(width: 40, height: 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                }
                .frame(height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(material == .clear ? 0.55 : 0.18), lineWidth: 1)
                )

                HStack(spacing: 5) {
                    Text(material.title)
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
        .accessibilityLabel(material.title)
        .accessibilityHint(material.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(material.summary)
    }
}
