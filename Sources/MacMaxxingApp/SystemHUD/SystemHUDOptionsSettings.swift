import MacMaxxingCore
import SwiftUI

/// Extra rows under the system HUD toggle: Caps Lock, Focus, keyboard backlight and the display style.
/// Backed by `SystemHUDPreferences`; the running service reads the values live.
struct SystemHUDOptionsSettings: View {
    let textColor: Color
    let hudEnabled: Bool

    private let preferences = SystemHUDPreferences()
    @State private var capsLock = SystemHUDPreferences().capsLock
    @State private var focus = SystemHUDPreferences().focus
    @State private var keyboardBacklight = SystemHUDPreferences().keyboardBacklight
    @State private var style = SystemHUDPreferences().style

    private let connectivity = ConnectivityPreferences()
    @State private var wifi = ConnectivityPreferences().wifi
    @State private var offline = ConnectivityPreferences().offline
    @State private var vpn = ConnectivityPreferences().vpn
    @State private var drives = ConnectivityPreferences().drives

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            hudToggles
            connectivityToggles
        }
    }

    private var hudToggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(L10n.tr("Caps Lock göstergesi"), isOn: Binding(
                get: { capsLock }, set: { capsLock = $0; preferences.capsLock = $0 }))
            VStack(alignment: .leading, spacing: 2) {
                Toggle(L10n.tr("Odak göstergesi"), isOn: Binding(
                    get: { focus && SystemHUDPreferences.isFocusReadable },
                    set: { focus = $0; preferences.focus = $0 }))
                    .disabled(!SystemHUDPreferences.isFocusReadable)
                if !SystemHUDPreferences.isFocusReadable {
                    Text(L10n.tr("Bu Mac'te Odak durumu okunamıyor; Tam Disk Erişimi gerekir"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Toggle(L10n.tr("Klavye aydınlatması göstergesi"), isOn: Binding(
                get: { keyboardBacklight }, set: { keyboardBacklight = $0; preferences.keyboardBacklight = $0 }))
            HStack {
                Text(L10n.tr("Gösterim"))
                Spacer()
                Picker(L10n.tr("Gösterim"), selection: Binding(get: { style }, set: { style = $0; preferences.style = $0 })) {
                    ForEach(SystemHUDStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: 160)
            }
        }
        .toggleStyle(.switch)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .foregroundStyle(textColor)
        .disabled(!hudEnabled)
        .opacity(hudEnabled ? 1 : 0.5)
        .padding(.leading, 18)
    }

    /// Bağlantı ve disk olayları canlı aktivite olarak çıkar; sistem göstergesi kapalıyken de çalışır.
    private var connectivityToggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("Bağlantı ve diskler"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(textColor.opacity(0.6))
            Toggle(L10n.tr("Wi-Fi göstergesi"), isOn: Binding(
                get: { wifi }, set: { wifi = $0; connectivity.wifi = $0 }))
            Toggle(L10n.tr("Çevrimdışı uyarısı"), isOn: Binding(
                get: { offline }, set: { offline = $0; connectivity.offline = $0 }))
            Toggle(L10n.tr("VPN göstergesi"), isOn: Binding(
                get: { vpn }, set: { vpn = $0; connectivity.vpn = $0 }))
            Toggle(L10n.tr("Harici disk göstergesi"), isOn: Binding(
                get: { drives }, set: { drives = $0; connectivity.drives = $0 }))
        }
        .toggleStyle(.switch)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .foregroundStyle(textColor)
        .padding(.leading, 18)
        .padding(.top, 6)
    }
}
