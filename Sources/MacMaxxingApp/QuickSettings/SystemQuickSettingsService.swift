import AppKit
import CoreWLAN
import Foundation
import IOBluetooth

/// Gerçek sistem çağrıları. Wi-Fi: CoreWLAN. Bluetooth: genel bir ayarlayıcı olmadığı için
/// IOBluetooth'taki özel `IOBluetoothPreference…ControllerPowerState` sembolleri dlsym ile bulunur;
/// bulunamazsa düğme devre dışı kalır. Karanlık Mod: System Events'e AppleScript.
@MainActor
final class SystemQuickSettingsService: QuickSettingsService {
    private typealias GetPower = @convention(c) () -> Int32
    private typealias SetPower = @convention(c) (Int32) -> Void

    private let getBluetooth: GetPower?
    private let setBluetooth: SetPower?

    init() {
        let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY)
        let get = handle.flatMap { dlsym($0, "IOBluetoothPreferenceGetControllerPowerState") }
        let set = handle.flatMap { dlsym($0, "IOBluetoothPreferenceSetControllerPowerState") }
        if let get, let set {
            getBluetooth = unsafeBitCast(get, to: GetPower.self)
            setBluetooth = unsafeBitCast(set, to: SetPower.self)
        } else {
            getBluetooth = nil
            setBluetooth = nil
        }
    }

    // MARK: Wi-Fi

    func wifiPower() -> Bool? { CWWiFiClient.shared().interface()?.powerOn() }

    func setWifiPower(_ on: Bool) -> Bool {
        guard let interface = CWWiFiClient.shared().interface() else { return false }
        do {
            try interface.setPower(on)
            return true
        } catch {
            return false
        }
    }

    // MARK: Bluetooth

    var bluetoothControllable: Bool { getBluetooth != nil && setBluetooth != nil }

    func bluetoothPower() -> Bool? { getBluetooth.map { $0() != 0 } }

    func setBluetoothPower(_ on: Bool) -> Bool {
        guard let setBluetooth else { return false }
        setBluetooth(on ? 1 : 0)
        return true
    }

    // MARK: Karanlık Mod

    func isDarkMode() -> Bool {
        let value = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String
        return value?.lowercased() == "dark"
    }

    func toggleDarkMode(completion: @escaping @MainActor (DarkModeToggleResult) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Self.runDarkModeScript()
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(result) } }
        }
    }

    private nonisolated static func runDarkModeScript() -> DarkModeToggleResult {
        let source = """
        tell application "System Events" to tell appearance preferences
            set dark mode to not dark mode
            return dark mode
        end tell
        """
        guard let script = NSAppleScript(source: source) else { return .failed }
        var error: NSDictionary?
        let output = script.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
            // -1743: Otomasyon izni yok / reddedildi.
            return code == -1743 ? .permissionDenied : .failed
        }
        return .changed(isDark: output.booleanValue)
    }

    func openAutomationSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
    }

    // MARK: Odak

    func focusStatus() -> FocusStatus? { FocusStatusReader.current() }

    func openFocusSettings() {
        open("x-apple.systempreferences:com.apple.Focus-Settings.extension")
    }

    private func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
