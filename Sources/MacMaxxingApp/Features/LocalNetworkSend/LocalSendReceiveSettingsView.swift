import MacMaxxingCore
import SwiftUI

/// Receive section of the "Yerel ağda gönder" settings. Receiving is off until the user turns it on.
struct LocalSendReceiveSettingsView: View {
    let settings: LocalSendReceiveSettings
    @ObservedObject private var status = LocalSendReceiveStatus.shared
    @State private var enabled: Bool
    @State private var pin: String
    @State private var autoAccept: Bool
    @State private var knownCount: Int

    init(settings: LocalSendReceiveSettings) {
        self.settings = settings
        _enabled = State(initialValue: settings.isEnabled)
        _pin = State(initialValue: settings.pin ?? "")
        _autoAccept = State(initialValue: settings.autoAcceptKnown)
        _knownCount = State(initialValue: settings.trustedFingerprints.count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L10n.tr("Bu Mac’e dosya alınmasına izin ver"), isOn: $enabled)
                .font(.system(size: 12, weight: .medium, design: .rounded))
            Text(L10n.tr("Açıkken bu Mac, aynı ağdaki LocalSend uygulamalarında görünür. Gelen her gönderim için çentikte onay istenir; kabul edilen dosyalar Dosya Rafı’na eklenir."))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            statusLine
            if enabled {
                HStack {
                    Text(L10n.tr("PIN")).font(.system(size: 12, weight: .medium, design: .rounded))
                    Spacer()
                    TextField(L10n.tr("İsteğe bağlı"), text: $pin)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 210)
                        .accessibilityLabel(L10n.tr("Alma PIN’i"))
                }
                Text(L10n.tr("PIN yazarsan göndericinin aynı PIN’i girmesi gerekir."))
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                Toggle(L10n.tr("Bilinen cihazlardan otomatik kabul"), isOn: $autoAccept)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    // Gönderenin bildirdiği kimlik taklit edilebilir: otomatik kabul yalnızca PIN varken geçerlidir.
                    .disabled(pin.trimmingCharacters(in: .whitespaces).isEmpty)
                HStack {
                    Text(knownCount == 0 ? L10n.tr("Henüz bilinen cihaz yok.") : L10n.tr("\(knownCount) bilinen cihaz"))
                        .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("Bilinen cihazları unut")) {
                        settings.forgetAll()
                        knownCount = 0
                    }
                    .controlSize(.small)
                    .disabled(knownCount == 0)
                }
                Text(L10n.tr("Bilinen cihaz, daha önce kabul ettiğin göndericidir. Cihazın kendi bildirdiği kimlikle eşleştirildiği için otomatik kabul yalnızca PIN ayarlıyken çalışır; güvenmediğin ağlarda bu seçeneği kapalı tut."))
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(L10n.tr("Dinlemeyi başlatınca macOS yerel ağ izni isteyebilir. İzin vermezsen diğer cihazlar bu Mac’i göremez."))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: enabled) { _, value in
            settings.isEnabled = value
            LocalNetworkSendCoordinator.shared.receiveSettingsChanged()
        }
        .onChange(of: pin) { _, value in settings.pin = value }
        .onChange(of: autoAccept) { _, value in settings.autoAcceptKnown = value }
    }

    @ViewBuilder
    private var statusLine: some View {
        switch status.state {
        case .off:
            EmptyView()
        case .starting:
            Label(L10n.tr("Başlatılıyor…"), systemImage: "hourglass")
                .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
        case .running(let port):
            Label(L10n.tr("Dinleniyor (kapı \(port))"), systemImage: "checkmark.circle")
                .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.green)
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
