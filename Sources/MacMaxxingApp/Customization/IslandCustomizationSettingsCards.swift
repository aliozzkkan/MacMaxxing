import AppKit
import MacMaxxingCore
import SwiftUI

/// Ayarlar > Görünüm: Hareket, Renk, Şekil ve yoğunluk, Geri bildirim ve Liquid Glass ince ayarı kartları.
/// Her denetim `IslandCustomizationRuntime.update` ile yazılır; değer anında bütün yüzeylere yansır.
struct IslandCustomizationSettingsCards: View {
    let textColor: Color
    @ObservedObject private var model = IslandCustomizationModel.shared

    private var value: IslandCustomization { model.value }

    var body: some View {
        VStack(spacing: 14) {
            card(title: L10n.tr("Hareket"), systemImage: "wind") { motionRows }
            card(title: L10n.tr("Vurgu rengi"), systemImage: "paintpalette") { accentRows }
            card(title: L10n.tr("Şekil ve yoğunluk"), systemImage: "capsule.portrait") { shapeRows }
            card(title: L10n.tr("Dokunuş ve sesler"), systemImage: "hand.tap") { feedbackRows }
            card(title: L10n.tr("Liquid Glass ince ayarı"), systemImage: "slider.horizontal.3") { glassRows }
        }
    }

    // MARK: Hareket

    @ViewBuilder
    private var motionRows: some View {
        row(
            title: L10n.tr("Animasyon hızı"),
            subtitle: L10n.tr("Ada açılışı, sekme geçişleri ve düğme hareketleri; Hareketi Azalt açıksa o kazanır"),
            value: String(format: "%.2f×", value.animationSpeed)
        ) {
            slider(value.animationSpeed, IslandCustomization.animationSpeedRange, step: 0.05) { v in update { $0.animationSpeed = v } }
        }
        row(title: L10n.tr("Animasyon stili"), subtitle: L10n.tr("Yaylı, yumuşak geçiş ya da animasyonsuz (anında)")) {
            Picker(L10n.tr("Animasyon stili"), selection: Binding(
                get: { value.animationStyle }, set: { style in update { $0.animationStyle = style } }
            )) {
                ForEach(IslandAnimationStyle.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 220)
        }
    }

    // MARK: Renk

    @ViewBuilder
    private var accentRows: some View {
        row(
            title: L10n.tr("Ada vurgu rengi"),
            subtitle: L10n.tr("Ada, raf, odak halkası, canlı aktivite ve oynatıcı vurguları; kart yüzeyi renkleri ayrıdır")
        ) {
            Picker(L10n.tr("Ada vurgu rengi"), selection: Binding(
                get: { value.accentSource }, set: { source in update { $0.accentSource = source } }
            )) {
                ForEach(IslandAccentSource.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 260)
        }
        if value.accentSource == .custom {
            row(title: L10n.tr("Özel vurgu rengi"), subtitle: L10n.tr("Ada yüzeylerinde kullanılacak renk")) {
                ColorPicker(L10n.tr("Özel vurgu rengi"), selection: Binding(
                    get: { value.customAccent.swiftUIColor },
                    set: { color in update { $0.customAccentHex = color.appColorValue.rawValue } }
                ), supportsOpacity: false)
                .labelsHidden()
            }
        }
    }

    // MARK: Şekil ve yoğunluk

    @ViewBuilder
    private var shapeRows: some View {
        row(
            title: L10n.tr("Köşe yuvarlaklığı"),
            subtitle: L10n.tr("Açık adanın alt köşeleri"),
            value: "%\(Int((value.cornerScale * 100).rounded()))"
        ) {
            slider(value.cornerScale, IslandCustomization.cornerScaleRange, step: 0.05) { v in update { $0.cornerScale = v } }
        }
        row(
            title: L10n.tr("Üst kıvrım yarıçapı"),
            subtitle: L10n.tr("Ada çentikten çıkarken üst köşelerdeki ters kıvrım"),
            value: "\(Int(value.flareRadius.rounded())) pt"
        ) {
            slider(value.flareRadius, IslandCustomization.flareRadiusRange, step: 1) { v in update { $0.flareRadius = v } }
        }
        row(title: L10n.tr("Yoğunluk"), subtitle: L10n.tr("Ada içindeki boşlukları sıkılaştırır ya da genişletir")) {
            Picker(L10n.tr("Yoğunluk"), selection: Binding(
                get: { value.density }, set: { density in update { $0.density = density } }
            )) {
                ForEach(IslandDensity.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 240)
        }
        HStack {
            Spacer()
            Button(L10n.tr("Varsayılana dön")) {
                update { $0.cornerScale = 1; $0.flareRadius = IslandCustomization.defaultFlareRadius; $0.density = .normal }
            }
            .appInteractiveHover()
        }
        .padding(.top, 8)
    }

    // MARK: Geri bildirim

    @ViewBuilder
    private var feedbackRows: some View {
        row(title: L10n.tr("Sessiz kip"), subtitle: L10n.tr("Dokunsal geri bildirimi ve arayüz seslerini birlikte kapatır")) {
            toggle(value.silentMode) { v in update { $0.silentMode = v } }
        }
        row(title: L10n.tr("Dokunsal geri bildirim"), subtitle: L10n.tr("Hizalama, boyutlandırma ve hareket sırasında trackpad titreşimi")) {
            toggle(value.hapticsEnabled) { v in update { $0.hapticsEnabled = v } }.disabled(value.silentMode)
        }
        row(title: L10n.tr("Arayüz sesleri"), subtitle: L10n.tr("Ada açılışı, rafa bırakma ve zamanlayıcı bitişinde hafif sistem sesi")) {
            toggle(value.interfaceSoundsEnabled) { v in update { $0.interfaceSoundsEnabled = v } }.disabled(value.silentMode)
        }
    }

    // MARK: Cam ince ayarı

    @ViewBuilder
    private var glassRows: some View {
        row(
            title: L10n.tr("Bulanıklık yoğunluğu"),
            subtitle: L10n.tr("Camın arkasını ne kadar bulanıklaştırdığı; varsayılan değer bugünkü görünümdür"),
            value: "%\(Int((value.glassBlurIntensity * 100).rounded()))"
        ) {
            slider(value.glassBlurIntensity, IslandCustomization.glassIntensityRange, step: 0.05) { v in update { $0.glassBlurIntensity = v } }
        }
        row(
            title: L10n.tr("Renk tonu yoğunluğu"),
            subtitle: L10n.tr("Camın üstündeki koyu/açık perde ve seçilen ton; okunurluk için sınırlanır"),
            value: "%\(Int((value.glassTintIntensity * 100).rounded()))"
        ) {
            slider(value.glassTintIntensity, IslandCustomization.glassIntensityRange, step: 0.05) { v in update { $0.glassTintIntensity = v } }
        }
        if #available(macOS 26.0, *) {
            row(title: L10n.tr("Kırılma efekti"), subtitle: L10n.tr("Şeffaf Cam'ın kenarlarında ışığı büken kırılma ve renk sapması")) {
                toggle(value.glassRefractionEnabled) { v in update { $0.glassRefractionEnabled = v } }
            }
        }
        HStack {
            Spacer()
            Button(L10n.tr("Varsayılana dön")) {
                update { $0.glassBlurIntensity = 1; $0.glassTintIntensity = 1; $0.glassRefractionEnabled = true }
            }
            .appInteractiveHover()
        }
        .padding(.top, 8)
    }

    // MARK: Yardımcılar

    private func update(_ edit: @escaping (inout IslandCustomization) -> Void) {
        IslandCustomizationRuntime.update(edit)
    }

    private func slider(
        _ current: Double, _ range: ClosedRange<Double>, step: Double, onChange: @escaping (Double) -> Void
    ) -> some View {
        Slider(value: Binding(get: { current }, set: onChange), in: range, step: step)
            .frame(width: 180)
            .appInteractiveHover(scale: 1.006)
    }

    private func toggle(_ isOn: Bool, onChange: @escaping (Bool) -> Void) -> some View {
        Toggle("", isOn: Binding(get: { isOn }, set: onChange))
            .labelsHidden()
            .toggleStyle(.switch)
            .appInteractiveHover(scale: 1.012)
    }

    private func card<Content: View>(title: String, systemImage: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(textColor)
            VStack(spacing: 0) { content() }
                .clipShape(RoundedRectangle(cornerRadius: IslandTheme.Radius.card, style: .continuous))
        }
    }

    private func row<Control: View>(
        title: String, subtitle: String, value: String? = nil, @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).islandFont(IslandTheme.Typography.headlineRounded).foregroundStyle(textColor)
                Text(subtitle)
                    .islandFont(IslandTheme.Typography.detail)
                    .foregroundStyle(textColor.opacity(0.52))
                    .lineLimit(2)
            }
            Spacer(minLength: 12)
            control()
            if let value {
                Text(value)
                    .islandFont(IslandTheme.Typography.label)
                    .monospacedDigit()
                    .foregroundStyle(textColor.opacity(0.8))
                    .frame(width: 48, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(textColor.opacity(0.070))
        .overlay(alignment: .bottom) { Rectangle().fill(textColor.opacity(0.12)).frame(height: 1) }
    }
}
