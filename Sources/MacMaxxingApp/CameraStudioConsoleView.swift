import MacMaxxingCore
@preconcurrency import AVFoundation
import AppKit
import SwiftUI

struct CameraStudioConsoleView: View {
    @ObservedObject var model: CameraStudioModel

    private let blue = Color(red: 0.16, green: 0.49, blue: 1)
    private let panel = Color(red: 0.065, green: 0.075, blue: 0.085)

    var body: some View {
        GeometryReader { proxy in
            let consoleHeight = max(270, proxy.size.height * 0.32)
            VStack(spacing: 12) {

                ZStack(alignment: .topTrailing) {
                    CameraCapturePreview(
                        session: model.session,
                        cameraEnabled: model.cameraEnabled,
                        microphoneEnabled: model.microphoneEnabled,
                        isMirrored: model.isMirrored,
                        aspectRatio: model.aspectRatio,
                        zoom: model.zoom,
                        rotationDegrees: model.rotationDegrees,
                        brightness: model.brightness,
                        contrast: model.contrast,
                        saturation: model.saturation,
                        warmth: model.warmth,
                        backgroundBlur: model.backgroundBlur
                    )

                    HStack(spacing: 8) {
                        studioActionButton(L10n.tr("Tam Ekran"), systemImage: "arrow.up.left.and.arrow.down.right") {
                            model.toggleFullScreen()
                        }
                        studioActionButton(
                            L10n.tr("Her Zaman Üstte"),
                            systemImage: "pin.fill",
                            isActive: model.alwaysOnTop
                        ) {
                            model.toggleAlwaysOnTop()
                        }
                    }
                    .padding(14)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )

                console
                    .frame(height: consoleHeight)
            }
            .padding(14)
        }

        .preferredColorScheme(.dark)
    }

    private var studioHeader: some View {
        VStack(spacing: 3) {
            Text(verbatim: L10n.tr("Kontrol Konsolu"))
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
            Text(verbatim: L10n.tr("Kamera Stüdyosu"))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.48))
        }
        .frame(maxWidth: .infinity)
    }

    private var console: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                deviceControls
                    .frame(width: proxy.size.width * 0.36)
                consoleDivider
                recordingControl
                    .frame(width: proxy.size.width * 0.14)
                consoleDivider
                adjustmentControls
                    .frame(width: proxy.size.width * 0.33)
                consoleDivider
                latestRecording
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 16)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(panel.opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    private var deviceControls: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    studioSectionTitle(L10n.tr("Kamera"), systemImage: "camera.fill")
                    devicePicker(
                        selection: Binding(get: { model.selectedCameraID }, set: { model.selectCamera($0) }),
                        devices: model.cameras,
                        fallback: L10n.tr("Kamera bulunamadı")
                    )
                    enabledButtons(
                        isEnabled: Binding(get: { model.cameraEnabled }, set: { model.setCameraEnabled($0) }),
                        enabledTitle: L10n.tr("Açık"),
                        disabledTitle: L10n.tr("Kapat")
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    studioToggleRow(L10n.tr("Ayna"), isOn: Binding(
                        get: { model.isMirrored },
                        set: { model.isMirrored = $0; model.saveAdjustments() }
                    ))
                    compactMenu(L10n.tr("En Boy Oranı"), value: model.aspectRatio, choices: ["16:9", "1:1", "9:16"]) {
                        model.aspectRatio = $0
                        model.saveAdjustments()
                    }
                    compactMenu(L10n.tr("Yakınlaştırma"), value: "\(Int(model.zoom * 100))%", choices: ["100%", "125%", "150%", "200%"] ) {
                        model.zoom = (Double($0.replacingOccurrences(of: "%", with: "")) ?? 100) / 100
                        model.saveAdjustments()
                    }
                    compactMenu(L10n.tr("Döndür"), value: "\(Int(model.rotationDegrees))°", choices: ["0°", "90°", "180°", "270°"]) {
                        model.rotationDegrees = Double($0.replacingOccurrences(of: "°", with: "")) ?? 0
                        model.saveAdjustments()
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack(alignment: .bottom, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    studioSectionTitle(L10n.tr("Mikrofon"), systemImage: "mic.fill")
                    devicePicker(
                        selection: Binding(get: { model.selectedMicrophoneID }, set: { model.selectMicrophone($0) }),
                        devices: model.microphones,
                        fallback: L10n.tr("Mikrofon bulunamadı")
                    )
                    enabledButtons(
                        isEnabled: Binding(get: { model.microphoneEnabled }, set: { model.setMicrophoneEnabled($0) }),
                        enabledTitle: L10n.tr("Açık"),
                        disabledTitle: L10n.tr("Sessiz")
                    )
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: L10n.tr("Ses Seviyesi"))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.76))
                    StudioAudioMeter(level: model.microphoneEnabled ? model.audioLevel : 0)
                        .frame(height: 17)
                    Text(model.microphoneEnabled ? L10n.tr("\(Int(-54 + model.audioLevel * 54)) dB") : L10n.tr("Sessiz"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 18)
    }

    private var recordingControl: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            Button(action: { model.toggleRecording() }) {
                Circle()
                    .fill(model.isRecording ? Color.red.opacity(0.75) : Color(red: 0.96, green: 0.18, blue: 0.18))
                    .frame(width: 74, height: 74)
                    .overlay(Circle().stroke(Color.white.opacity(0.92), lineWidth: 3).padding(-7))
                    .shadow(color: Color.red.opacity(model.isRecording ? 0.48 : 0.18), radius: 18)
            }
            .buttonStyle(.plain)
            .help(model.isRecording ? L10n.tr("Kaydı durdur") : L10n.tr("Kaydı başlat"))

            Text(Self.durationText(model.recordingDuration))
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.94))
            Text(model.isRecording ? L10n.tr("Kaydediliyor") : L10n.tr("Kayıt süresi"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))

            Text(verbatim: L10n.tr("●  1080p · 30 fps"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.58))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.055)))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    private var adjustmentControls: some View {
        VStack(spacing: 8) {
            adjustmentRow(L10n.tr("Parlaklık"), systemImage: "sun.max", value: Binding(
                get: { model.brightness },
                set: { model.brightness = $0; model.saveAdjustments() }
            ), range: -0.5...0.5, display: Int(model.brightness * 100))
            adjustmentRow(L10n.tr("Kontrast"), systemImage: "circle.lefthalf.filled", value: Binding(
                get: { model.contrast },
                set: { model.contrast = $0; model.saveAdjustments() }
            ), range: 0.5...1.5, display: Int((model.contrast - 1) * 100))
            adjustmentRow(L10n.tr("Doygunluk"), systemImage: "drop", value: Binding(
                get: { model.saturation },
                set: { model.saturation = $0; model.saveAdjustments() }
            ), range: 0.5...1.5, display: Int((model.saturation - 1) * 100))
            adjustmentRow(L10n.tr("Sıcaklık"), systemImage: "thermometer.medium", value: Binding(
                get: { model.warmth },
                set: { model.warmth = $0; model.saveAdjustments() }
            ), range: -0.5...0.5, display: Int(model.warmth * 100), warm: true)
            adjustmentRow(L10n.tr("Arka plan bulanıklığı"), systemImage: "camera.aperture", value: Binding(
                get: { model.backgroundBlur },
                set: { model.backgroundBlur = $0; model.saveAdjustments() }
            ), range: 0...12, display: Int(model.backgroundBlur * 5))

            Button(action: { model.resetAdjustments() }) {
                Label(L10n.tr("Varsayılana dön"), systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioControlButtonStyle())
        }
        .padding(.horizontal, 18)
    }

    private var latestRecording: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: L10n.tr("Son Kayıt"))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))

            Button(action: { model.openLatestRecording() }) {
                ZStack {
                    if let image = model.latestRecordingThumbnail {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.white.opacity(0.035)
                        Image(systemName: "video")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white.opacity(0.32))
                    }
                    Circle()
                        .fill(Color.black.opacity(0.62))
                        .frame(width: 48, height: 48)
                    Image(systemName: "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.13), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(model.latestRecordingURL == nil)

            HStack {
                Text(model.latestRecordingURL == nil ? L10n.tr("Henüz kayıt yok") : L10n.tr("Bugün"))
                Spacer()
                Text(model.latestRecordingURL == nil ? "--:--" : Self.durationText(model.recordingDuration))
            }
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.48))
        }
        .padding(.horizontal, 16)
    }

    private var consoleDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(width: 1)
            .padding(.vertical, 4)
    }

    private func studioSectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(blue)
    }

    private func devicePicker(
        selection: Binding<String>,
        devices: [CameraStudioDevice],
        fallback: String
    ) -> some View {
        Picker("", selection: selection) {
            if devices.isEmpty {
                Text(fallback).tag("")
            }
            ForEach(devices) { device in
                Text(device.name).tag(device.id)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity)
        .disabled(devices.isEmpty || model.isRecording)
    }

    private func enabledButtons(
        isEnabled: Binding<Bool>,
        enabledTitle: String,
        disabledTitle: String
    ) -> some View {
        HStack(spacing: 8) {
            Button(action: { isEnabled.wrappedValue = true }) {
                Label(enabledTitle, systemImage: "power")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioControlButtonStyle(isActive: isEnabled.wrappedValue))
            Button(action: { isEnabled.wrappedValue = false }) {
                Label(disabledTitle, systemImage: "speaker.slash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioControlButtonStyle(isActive: !isEnabled.wrappedValue))
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private func studioToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(.white.opacity(0.78))
    }

    private func compactMenu(
        _ title: String,
        value: String,
        choices: [String],
        onSelect: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            Menu(value) {
                ForEach(choices, id: \.self) { choice in
                    Button(choice) { onSelect(choice) }
                }
            }
            .menuStyle(.borderlessButton)
            .frame(width: 78)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(.white.opacity(0.72))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.045)))
    }

    private func adjustmentRow(
        _ title: String,
        systemImage: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        display: Int,
        warm: Bool = false
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 19)
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
                .frame(width: 116, alignment: .leading)
                .lineLimit(1)
            Slider(value: value, in: range)
                .tint(warm ? .orange : blue)
            Text("\(display)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.74))
                .frame(width: 38)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.045)))
        }
    }

    private func studioActionButton(
        _ title: String,
        systemImage: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .padding(.horizontal, 10)
                .frame(height: 32)
        }
        .buttonStyle(StudioControlButtonStyle(isActive: isActive))
    }

    private static func durationText(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration))
        return String(format: "%02d:%02d:%02d", total / 3_600, (total / 60) % 60, total % 60)
    }
}

struct StudioControlButtonStyle: ButtonStyle {
    var isActive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? Color(red: 0.34, green: 0.67, blue: 1) : .white.opacity(0.72))
            .padding(.horizontal, 9)
            .frame(minHeight: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? Color.blue.opacity(0.20) : Color.white.opacity(configuration.isPressed ? 0.10 : 0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isActive ? Color.blue.opacity(0.35) : Color.white.opacity(0.06), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

struct StudioAudioMeter: View {
    let level: Double

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<18, id: \.self) { index in
                Capsule()
                    .fill(color(for: index).opacity(Double(index) / 18 < level ? 1 : 0.13))
            }
        }
    }

    private func color(for index: Int) -> Color {
        if index >= 15 { return .red }
        if index >= 11 { return .yellow }
        return Color(red: 0.30, green: 0.92, blue: 0.38)
    }
}
