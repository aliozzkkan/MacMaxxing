import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SonyHeadphonesKit
import SwiftUI

/// Kulaklık denetimleri: her biri `sony.headphones` yeteneğinin bir yöntemine gider
/// (kullanıcı tıklaması). Mac ses çıkışı yetenekten bağımsızdır (sistem ses modeli).
struct SonyHeadphonesDetailActions {
    var setNoiseControl: (SonyNoiseControlMode) -> Void = { _ in }
    var setAmbientLevel: (Int) -> Void = { _ in }
    var setFocusOnVoice: (Bool) -> Void = { _ in }
    var setEqualizer: (SonyEqualizerPreset) -> Void = { _ in }
    var setSpeakToChat: (Bool) -> Void = { _ in }
    var setSpeakToChatConfig: (SonySpeakToChatConfig) -> Void = { _ in }
    var setPauseWhenTakenOff: (Bool) -> Void = { _ in }
    var setAutomaticPowerOff: (SonyAutomaticPowerOffMode) -> Void = { _ in }
    var switchPlayback: (String) -> Void = { _ in }
    var connect: () -> Void = {}
    var refresh: () -> Void = {}
    var setVolume: (Int) -> Void = { _ in }
}

/// Sony Kulaklık detayı: gürültü kontrolü, ortam sesi, ekolayzır, Speak-to-Chat, takma algılama,
/// multipoint ve Mac ses çıkışı. Veri `SonyHeadphonesSnapshot` olarak yetenekten gelir.
struct SonyHeadphonesDetailView: View {
    let snapshot: SonyHeadphonesSnapshot
    /// Mac çıkış sesi (yüzde); okunamadıysa nil.
    let volumePercent: Int?
    let actions: SonyHeadphonesDetailActions
    let onClose: () -> Void

    private let accent = Color.blue

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                detailHeader

                if snapshot.connection == .connected {
                    controlCard(title: L10n.tr("Gürültü kontrolü"), icon: "waveform") {
                        HStack(spacing: 8) {
                            detailModeButton(.noiseCancelling, L10n.tr("Gürültü Engelleme"), "waveform.badge.minus")
                            detailModeButton(.ambientSound, L10n.tr("Ortam Sesi"), "ear")
                            detailModeButton(.off, L10n.tr("Kapalı"), "power")
                        }
                    }

                    controlCard(title: L10n.tr("Ortam sesi"), icon: "ear") {
                        HStack {
                            Text(verbatim: L10n.tr("Seviye"))
                            Slider(value: ambientLevelBinding, in: 0...20, step: 1).tint(accent)
                            Text("\(snapshot.ambient?.level ?? 15)").frame(width: 24)
                            Toggle(L10n.tr("Sese odaklan"), isOn: focusBinding).toggleStyle(.switch)
                        }
                        .disabled(snapshot.ambient?.mode != .ambientSound)
                    }

                    controlCard(title: L10n.tr("Ekolayzır"), icon: "slider.horizontal.3") {
                        Picker(L10n.tr("Profil"), selection: equalizerBinding) {
                            ForEach(SonyEqualizerPreset.allCases) { preset in
                                Text(preset.title).tag(preset)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    controlCard(title: L10n.tr("Speak-to-Chat"), icon: "person.wave.2") {
                        Toggle(L10n.tr("Konuşunca ortam sesini aç"), isOn: speakToChatBinding)
                            .toggleStyle(.switch)
                        HStack(spacing: 12) {
                            Picker(L10n.tr("Hassasiyet"), selection: speakSensitivityBinding) {
                                ForEach(SonySpeakToChatSensitivity.allCases) { value in
                                    Text(value.title).tag(value)
                                }
                            }
                            Picker(L10n.tr("Bitiş süresi"), selection: speakTimeoutBinding) {
                                ForEach(SonySpeakToChatTimeout.allCases) { value in
                                    Text(value.title).tag(value)
                                }
                            }
                        }
                        .disabled(snapshot.speakToChat != true)
                    }

                    controlCard(title: L10n.tr("Takma algılama"), icon: "ear") {
                        Toggle(L10n.tr("Çıkarınca müziği duraklat"), isOn: pauseWhenTakenOffBinding)
                            .toggleStyle(.switch)
                        Picker(L10n.tr("Otomatik kapanma"), selection: automaticPowerOffBinding) {
                            ForEach(SonyAutomaticPowerOffMode.allCases) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    controlCard(title: L10n.tr("Multipoint"), icon: "point.3.connected.trianglepath.dotted") {
                        if snapshot.devices.isEmpty {
                            Text(verbatim: L10n.tr("Bağlı cihaz bilgisi henüz raporlanmadı"))
                                .foregroundStyle(WidgetInk.fg(0.45))
                        } else {
                            ForEach(snapshot.devices) { device in
                                Button { actions.switchPlayback(device.id) } label: {
                                    HStack {
                                        Image(systemName: device.isPlayback ? "play.circle.fill" : "laptopcomputer.and.iphone")
                                            .foregroundStyle(device.isPlayback ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.5)))
                                        Text(device.name).lineLimit(1)
                                        Spacer()
                                        Text(device.isPlayback ? L10n.tr("Aktif") : (device.isConnected ? L10n.tr("Bağlı") : L10n.tr("Eşlenmiş")))
                                            .foregroundStyle(WidgetInk.fg(0.45))
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(!device.isConnected || device.isPlayback)
                            }
                        }
                    }

                    controlCard(title: L10n.tr("Mac ses çıkışı"), icon: "speaker.wave.2.fill") {
                        HStack {
                            Image(systemName: "speaker.fill")
                            Slider(value: Binding(get: { Double(volumePercent ?? 50) },
                                                  set: { actions.setVolume(Int($0.rounded())) }), in: 0...100, step: 1)
                                .tint(accent)
                            Text(verbatim: L10n.tr("%\(volumePercent ?? 50)")).frame(width: 42)
                        }
                    }
                } else {
                    WidgetCardStatePanel(systemImage: "headphones", title: statusText, detail: L10n.tr("Kulaklığın açık ve Mac’e bağlı olduğundan emin olun."), accent: accent)
                    Button(L10n.tr("Yeniden bağlan")) { actions.connect() }
                        .buttonStyle(.borderedProminent)
                        .tint(accent)
                }
            }
            .padding(20)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(WidgetInk.fg(1))
    }

    private var detailHeader: some View {
        WidgetDetailHeader(
            icon: "headphones",
            title: L10n.tr("Sony WH-1000XM6"),
            subtitle: statusText,
            statusTitle: snapshot.battery.map { L10n.tr("%\($0.level)") },
            statusIcon: snapshot.battery.map { $0.isCharging ? "battery.100percent.bolt" : "battery.75percent" },
            tint: accent,
            onClose: onClose
        ) {
            Button { actions.refresh() } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: WidgetDetailStyle.closeButtonSize, height: WidgetDetailStyle.closeButtonSize)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .appInteractiveHover(cornerRadius: 999)
            .foregroundStyle(WidgetInk.fg(0.76))
            .background(Circle().fill(WidgetInk.fg(0.08)))
            .accessibilityLabel(L10n.tr("Yenile"))
            .help(L10n.tr("Yenile"))
        }
        // Kaydırma alanı içindeki başlık da pencereyi taşıyabilmeli.
        .background(AppWindowDragArea())
    }

    private var statusText: String {
        switch snapshot.connection {
        case .connected: return L10n.tr("Bağlı · Sony kontrol kanalı hazır")
        case .connecting: return L10n.tr("Bağlanıyor…")
        case .disconnected: return L10n.tr("Bağlı değil")
        case .failed(let message): return message
        }
    }

    private var ambientLevelBinding: Binding<Double> {
        Binding(get: { Double(snapshot.ambient?.level ?? 15) }, set: { actions.setAmbientLevel(Int($0.rounded())) })
    }

    private var focusBinding: Binding<Bool> {
        Binding(
            get: { snapshot.ambient?.focusOnVoice ?? false },
            set: { enabled in actions.setFocusOnVoice(enabled) }
        )
    }

    private var equalizerBinding: Binding<SonyEqualizerPreset> {
        Binding(
            get: { snapshot.equalizer?.preset ?? .off },
            set: { actions.setEqualizer($0) }
        )
    }

    private var speakToChatBinding: Binding<Bool> {
        Binding(
            get: { snapshot.speakToChat ?? false },
            set: { actions.setSpeakToChat($0) }
        )
    }

    private var speakSensitivityBinding: Binding<SonySpeakToChatSensitivity> {
        Binding(
            get: { snapshot.speakToChatConfig?.sensitivity ?? .automatic },
            set: { sensitivity in
                var config = snapshot.speakToChatConfig ?? SonySpeakToChatConfig()
                config.sensitivity = sensitivity
                actions.setSpeakToChatConfig(config)
            }
        )
    }

    private var speakTimeoutBinding: Binding<SonySpeakToChatTimeout> {
        Binding(
            get: { snapshot.speakToChatConfig?.timeout ?? .standard },
            set: { timeout in
                var config = snapshot.speakToChatConfig ?? SonySpeakToChatConfig()
                config.timeout = timeout
                actions.setSpeakToChatConfig(config)
            }
        )
    }

    private var pauseWhenTakenOffBinding: Binding<Bool> {
        Binding(
            get: { snapshot.pauseWhenTakenOff ?? false },
            set: { actions.setPauseWhenTakenOff($0) }
        )
    }

    private var automaticPowerOffBinding: Binding<SonyAutomaticPowerOffMode> {
        Binding(
            get: { snapshot.automaticPowerOff ?? .whenTakenOff },
            set: { actions.setAutomaticPowerOff($0) }
        )
    }

    private func detailModeButton(_ mode: SonyNoiseControlMode, _ title: String, _ icon: String) -> some View {
        let selected = snapshot.ambient?.mode == mode
        return Button { actions.setNoiseControl(mode) } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 12).fill(selected ? AnyShapeStyle(accent.opacity(0.26)) : AnyShapeStyle(WidgetInk.fg(0.055))))
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.72)))
    }

    private func controlCard<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .detailFont(size: 12, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.7))
            content()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16).fill(WidgetInk.fg(0.045)))
    }
}
