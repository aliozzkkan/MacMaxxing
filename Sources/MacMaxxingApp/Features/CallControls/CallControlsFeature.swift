import AppKit
import ApplicationServices
import MacMaxxingCore
import SwiftUI

@MainActor
final class CallControlsFeature: AppFeature {
    nonisolated static let featureID = "call-controls"
    static let hotkeyID = "call-controls.mute"

    let id = CallControlsFeature.featureID
    var title: String { L10n.tr("Görüşme kontrolleri") }
    var summary: String {
        L10n.tr("Görüşme sürerken çentikte süreyi gösterir; mikrofonu sessize alma ve kamera ya da paylaşım düğmelerini kart olarak sunar.")
    }
    let symbol = "phone.bubble"
    let category: FeatureCategory = .island
    /// Passive: only listens for device-in-use flags; Accessibility is optional and unlocks the per-app buttons.
    let defaultEnabled = true

    private var context: FeatureContext?
    private var model: CallControlsSettingsModel?
    private var service: CallControlsService?
    private var card: CallControlCardController?

    private func ensureModel(defaults: UserDefaults) -> CallControlsSettingsModel {
        if let model { return model }
        let created = CallControlsSettingsModel(store: FeatureDefaults(featureID: id, defaults: defaults))
        created.onHotkeyChanged = { [weak self] in self?.registerHotkey() }
        model = created
        return created
    }

    func start(context: FeatureContext) {
        self.context = context
        let model = ensureModel(defaults: context.defaults)
        let service = CallControlsService(
            settings: model, mic: MicMuteController(deviceProvider: { SystemInputDevice.current() }),
            audio: CoreAudioInputMonitor(), video: CoreMediaCameraMonitor(), apps: WorkspaceCallAppMonitor(),
            controller: SystemCallAppController(), liveActivities: context.liveActivities,
            ownMicrophoneInUse: Self.ownMicrophoneInUse(defaults: context.defaults),
            windowTitle: { CallWindowTitleReader.title(forPid: $0) })
        let card = CallControlCardController(
            service: service, accessibilityGranted: { AXIsProcessTrusted() }, grantAccess: { FeatureRequirement.accessibility.request() })
        service.onToggleCard = { [weak card] in card?.toggle() }
        service.onCallEnded = { [weak card] in card?.dismiss() }
        self.service = service
        self.card = card
        registerHotkey()
        service.start()
    }

    func stop() {
        context?.hotkeys.unregister(id: Self.hotkeyID)
        card?.dismiss()
        service?.stop()
        service = nil
        card = nil
        context = nil
    }

    /// MacMaxxing's own microphone user that can be told cheaply: a screen recording that includes the microphone.
    static func ownMicrophoneInUse(defaults: UserDefaults, recorder: ScreenRecorderService = .shared) -> () -> Bool {
        let store = FeatureDefaults(featureID: ScreenRecorderFeature.featureID, defaults: defaults)
        return {
            guard recorder.state.isBusy else { return false }
            return (store.value("options", as: ScreenRecordingOptions.self) ?? ScreenRecordingOptions()).microphone
        }
    }

    private func registerHotkey() {
        guard let context, let model else { return }
        context.hotkeys.unregister(id: Self.hotkeyID)
        model.hotkeyFailed = false
        guard let hotkey = model.hotkey else { return }
        model.hotkeyFailed = !context.hotkeys.register(id: Self.hotkeyID, hotkey: hotkey) { [weak self] in
            self?.service?.toggleMute()
        }
    }

    func settingsContent() -> AnyView? {
        AnyView(CallControlsSettingsView(model: ensureModel(defaults: context?.defaults ?? .standard)))
    }
}

struct CallControlsSettingsView: View {
    @ObservedObject var model: CallControlsSettingsModel

    private func supportRow(name: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(verbatim: name).font(.system(size: 11, weight: .semibold, design: .rounded))
            Text(detail).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                Toggle(L10n.tr("Çentikte görüşmeyi göster"), isOn: $model.showActivity)
                Toggle(L10n.tr("Görüşme bitince mikrofonu kendiliğinden aç"), isOn: $model.autoUnmute)
                Toggle(L10n.tr("Sessizken çentikte hatırlat"), isOn: $model.remindWhenMuted)
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))

            Text(L10n.tr("Görüşme uygulamaları"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            ForEach(CallCatalog.all) { app in
                Toggle(isOn: Binding(get: { model.isEnabled(app.id) }, set: { model.setEnabled($0, appID: app.id) })) {
                    if app.isBrowser { Text(L10n.tr("Tarayıcı görüşmeleri")) } else { Text(verbatim: app.title) }
                }
                .font(.system(size: 12, weight: .medium, design: .rounded))
            }

            Text(L10n.tr("Desteklenen uygulamalar"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                supportRow(name: "Zoom", detail: L10n.tr("Kamera ve ekran paylaşımı düğmeleri (Erişilebilirlik gerekir)"))  // l10n:neutral (brand name)
                supportRow(name: "Microsoft Teams", detail: L10n.tr("Kamera, paylaşım ve ayrılma düğmeleri (Erişilebilirlik gerekir)"))  // l10n:neutral (brand name)
                supportRow(name: "Google Meet", detail: L10n.tr("Tarayıcı sekmesi başlığından tanınır; mikrofon ve kamera düğmeleri (Erişilebilirlik gerekir)"))  // l10n:neutral (brand name)
                supportRow(name: "Webex", detail: L10n.tr("Mikrofon, kamera ve ekran paylaşımı düğmeleri (Erişilebilirlik gerekir)"))  // l10n:neutral (brand name)
                supportRow(name: "Slack", detail: L10n.tr("Huddle sessize alma düğmesi (Erişilebilirlik gerekir)"))  // l10n:neutral (brand name)
                supportRow(name: "FaceTime, Discord, WhatsApp", detail: L10n.tr("Görüşme algılanır ve mikrofon sessize alınır; uygulama düğmesi yok"))  // l10n:neutral (brand names)
            }

            HStack(spacing: 8) {
                Image(systemName: "keyboard").frame(width: 18).foregroundStyle(.secondary)
                Text(L10n.tr("Mikrofonu sessize al kısayolu")).font(.system(size: 12, weight: .medium, design: .rounded))
                if model.hotkeyFailed {
                    Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                HotkeyRecorderField(hotkey: Binding(get: { model.hotkey }, set: { model.setHotkey($0) }))
            }
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }
}
