import AppKit
import MacMaxxingCore
import SwiftUI

/// Ayarlar > Dinamik Ada içindeki "Ekranlar" ve "Yan bilgiler" kartları.
/// Bağlı ekran listesi ekranlar takılıp çıkarıldıkça canlı güncellenir.
struct IslandScreenSettingsCards: View {
    let textColor: Color
    private let screenPreferences: IslandScreenPreferences
    private let ambientPreferences: IslandAmbientPreferences

    @State private var displays: [IslandDisplayInfo]
    @State private var target: IslandTargetScreen
    @State private var settings: [String: IslandDisplaySettings]
    @State private var ambientEnabled: Bool
    @State private var ambientLeft: IslandAmbientSlot
    @State private var ambientRight: IslandAmbientSlot
    @State private var notchlessOnly: Bool

    init(
        textColor: Color,
        screenPreferences: IslandScreenPreferences = .shared,
        ambientPreferences: IslandAmbientPreferences = .shared,
        displays: [IslandDisplayInfo]? = nil
    ) {
        self.textColor = textColor
        self.screenPreferences = screenPreferences
        self.ambientPreferences = ambientPreferences
        _displays = State(initialValue: displays ?? MainActor.assumeIsolated { IslandScreenResolver.connectedDisplays() })
        _target = State(initialValue: screenPreferences.target)
        _settings = State(initialValue: screenPreferences.displaySettings)
        _ambientEnabled = State(initialValue: ambientPreferences.isEnabled)
        _ambientLeft = State(initialValue: ambientPreferences.left)
        _ambientRight = State(initialValue: ambientPreferences.right)
        _notchlessOnly = State(initialValue: ambientPreferences.notchlessOnly)
    }

    private var hiddenIDs: Set<String> { Set(settings.filter { $0.value.hidden }.keys) }

    var body: some View {
        VStack(spacing: 14) {
            screensCard
            ambientCard
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            displays = MainActor.assumeIsolated { IslandScreenResolver.connectedDisplays() }
            settings = screenPreferences.displaySettings
        }
    }

    // MARK: Ekranlar

    private var screensCard: some View {
        card(title: L10n.tr("Ekranlar"), systemImage: "display.2") {
            row(
                title: L10n.tr("Ada hangi ekranda açılsın"),
                subtitle: L10n.tr("Ada, kapsül ve göstergeler bu ekranı izler; bir ekranın kendi tutamacına tıklamak o ekranda açar")
            ) {
                Picker(L10n.tr("Ada hangi ekranda açılsın"), selection: Binding(
                    get: { target },
                    set: { target = $0; screenPreferences.target = $0 }
                )) {
                    Text(L10n.tr("Etkin pencerenin ekranı")).tag(IslandTargetScreen.activeWindow)
                    Text(L10n.tr("İmlecin olduğu ekran")).tag(IslandTargetScreen.pointer)
                    Text(L10n.tr("Yerleşik ekran")).tag(IslandTargetScreen.builtIn)
                    ForEach(displays) { display in
                        Text(display.name).tag(IslandTargetScreen.display(display.id))
                    }
                    if case .display(let id) = target, !displays.contains(where: { $0.id == id }) {
                        Text(L10n.tr("Bağlı olmayan ekran")).tag(target)
                    }
                }
                .labelsHidden()
                .frame(width: 220)
                .appInteractiveHover(scale: 1.008)
            }

            ForEach(displays) { display in
                displayRow(display)
            }
        }
    }

    private func displayRow(_ display: IslandDisplayInfo) -> some View {
        let hidden = hiddenIDs.contains(display.id)
        let canHide = IslandScreenResolver.canHide(display.id, among: displays, hidden: hiddenIDs)
        return row(title: display.name, subtitle: badges(for: display)) {
            VStack(alignment: .trailing, spacing: 8) {
                if !display.hasNotch {
                    Picker(L10n.tr("Görünüm"), selection: Binding(
                        get: { settings[display.id]?.style ?? .island },
                        set: { style in
                            screenPreferences.setStyle(style, for: display.id)
                            settings = screenPreferences.displaySettings
                        }
                    )) {
                        ForEach(IslandNotchlessStyle.allCases, id: \.self) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                    .disabled(hidden)
                    .help(L10n.tr("Çentiksiz ekranda Ada yüzen kapsüldür; Çentik ekranın üst ortasına yapışık sanal bir çentik çizer"))
                }
                Toggle(L10n.tr("Bu ekranda adayı gösterme"), isOn: Binding(
                    get: { hidden },
                    set: { value in
                        screenPreferences.setHidden(value, for: display.id)
                        settings = screenPreferences.displaySettings
                    }
                ))
                .toggleStyle(.switch)
                .islandFont(IslandTheme.Typography.labelMedium)
                .foregroundStyle(textColor)
                .disabled(!hidden && !canHide)
                .appInteractiveHover(scale: 1.006)
                if !hidden { appearanceOverrides(for: display) }
            }
        }
    }

    // MARK: Ekrana özel görünüm

    /// Kapsül boyutu ve cam türü; ayarlanmadıkça genel değerler geçerlidir.
    private func appearanceOverrides(for display: IslandDisplayInfo) -> some View {
        let current = settings[display.id] ?? IslandDisplaySettings()
        let range = IslandDisplaySettings.capsuleSizeRange
        return VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 8) {
                Text(L10n.tr("Kapsül boyutu"))
                    .islandFont(IslandTheme.Typography.detail)
                    .foregroundStyle(textColor.opacity(0.7))
                Slider(value: Binding(
                    get: { Double(current.capsuleSizePercentage ?? AppSettings.defaultTopCapsuleSizePercentage) },
                    set: { value in
                        screenPreferences.setCapsuleSize(Int(value.rounded()), for: display.id)
                        settings = screenPreferences.displaySettings
                    }
                ), in: Double(range.lowerBound)...Double(range.upperBound), step: 5)
                .frame(width: 110)
                Text(current.capsuleSizePercentage.map { "%\($0)" } ?? L10n.tr("Genel"))
                    .islandFont(IslandTheme.Typography.label)
                    .foregroundStyle(textColor.opacity(0.8))
                    .frame(width: 44, alignment: .trailing)
            }
            HStack(spacing: 8) {
                Text(L10n.tr("Cam"))
                    .islandFont(IslandTheme.Typography.detail)
                    .foregroundStyle(textColor.opacity(0.7))
                Picker(L10n.tr("Cam"), selection: Binding<LiquidGlassMaterial?>(
                    get: { current.glassMaterial },
                    set: { material in
                        screenPreferences.setGlassMaterial(material, for: display.id)
                        settings = screenPreferences.displaySettings
                    }
                )) {
                    Text(L10n.tr("Genel")).tag(LiquidGlassMaterial?.none)
                    ForEach(LiquidGlassMaterial.allCases, id: \.self) { material in
                        Text(material.title).tag(LiquidGlassMaterial?.some(material))
                    }
                }
                .labelsHidden()
                .frame(width: 150)
                if current.capsuleSizePercentage != nil || current.glassMaterial != nil {
                    Button(L10n.tr("Genele dön")) {
                        screenPreferences.setCapsuleSize(nil, for: display.id)
                        screenPreferences.setGlassMaterial(nil, for: display.id)
                        settings = screenPreferences.displaySettings
                    }
                    .controlSize(.small)
                    .appInteractiveHover()
                }
            }
        }
    }

    private func badges(for display: IslandDisplayInfo) -> String {
        var parts: [String] = []
        parts.append(display.isBuiltIn ? L10n.tr("Yerleşik") : L10n.tr("Harici"))
        parts.append(display.hasNotch ? L10n.tr("Çentikli") : L10n.tr("Çentiksiz"))
        return parts.joined(separator: " · ")
    }

    // MARK: Yan bilgiler

    private var ambientCard: some View {
        card(title: L10n.tr("Yan bilgiler"), systemImage: "rectangle.split.2x1") {
            row(
                title: L10n.tr("Yan bilgileri göster"),
                subtitle: L10n.tr("Kapalı adanın iki yanında saat, tarih, sonraki etkinlik veya pil sürekli görünür; açıkken üst tutamacın yerini alır")
            ) {
                Toggle(L10n.tr("Yan bilgileri göster"), isOn: Binding(
                    get: { ambientEnabled },
                    set: { ambientEnabled = $0; ambientPreferences.isEnabled = $0 }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
            }
            row(title: L10n.tr("Sol taraf"), subtitle: L10n.tr("Sol kulakçıkta görünen bilgi")) {
                slotPicker(selection: $ambientLeft) { ambientPreferences.left = $0 }
            }
            row(title: L10n.tr("Sağ taraf"), subtitle: L10n.tr("Sağ kulakçıkta görünen bilgi; iki aktiviteyi yan yana gösterme kapalıysa yalnızca sol taraf görünür")) {
                slotPicker(selection: $ambientRight) { ambientPreferences.right = $0 }
            }
            row(
                title: L10n.tr("Yalnızca çentiksiz ekranlarda göster"),
                subtitle: L10n.tr("Çentikli ekranlarda kapalı kalır; çentiğin yanı boş ve sade görünür")
            ) {
                Toggle(L10n.tr("Yalnızca çentiksiz ekranlarda göster"), isOn: Binding(
                    get: { notchlessOnly },
                    set: { notchlessOnly = $0; ambientPreferences.notchlessOnly = $0 }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(!ambientEnabled)
                .appInteractiveHover(scale: 1.012)
            }
        }
    }

    private func slotPicker(
        selection: Binding<IslandAmbientSlot>, store: @escaping (IslandAmbientSlot) -> Void
    ) -> some View {
        Picker("", selection: Binding(
            get: { selection.wrappedValue },
            set: { selection.wrappedValue = $0; store($0) }
        )) {
            ForEach(IslandAmbientSlot.allCases, id: \.self) { slot in
                Text(slot.title).tag(slot)
            }
        }
        .labelsHidden()
        .frame(width: 180)
        .disabled(!ambientEnabled)
        .appInteractiveHover(scale: 1.008)
    }

    // MARK: Ortak görünüm

    private func card<Content: View>(
        title: String, systemImage: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(textColor)
            VStack(spacing: 0) { content() }
                .clipShape(RoundedRectangle(cornerRadius: IslandTheme.Radius.card, style: .continuous))
        }
    }

    private func row<Accessory: View>(
        title: String, subtitle: String, @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .islandFont(IslandTheme.Typography.headlineRounded)
                    .foregroundStyle(textColor)
                Text(subtitle)
                    .islandFont(IslandTheme.Typography.detail)
                    .foregroundStyle(textColor.opacity(0.52))
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            accessory()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(textColor.opacity(0.070))
        .overlay(alignment: .bottom) {
            Rectangle().fill(textColor.opacity(0.12)).frame(height: 1)
        }
    }
}
