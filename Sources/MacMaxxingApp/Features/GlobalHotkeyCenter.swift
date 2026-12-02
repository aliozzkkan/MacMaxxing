import AppKit
import Carbon
import MacMaxxingCore
import SwiftUI

/// A global shortcut. `modifiers` is a Carbon mask (`cmdKey | shiftKey | optionKey | controlKey`).
struct Hotkey: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Display order follows the macOS convention: ⌃ ⌥ ⇧ ⌘ then the key.
    var displayString: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + Self.keyName(for: keyCode)
    }

    /// At least one of ⌘ ⌃ ⌥ is required so plain typing is never captured.
    var hasRequiredModifier: Bool {
        modifiers & UInt32(cmdKey | controlKey | optionKey) != 0
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mask: UInt32 = 0
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        return mask
    }

    private static let keyNames: [Int: String] = [
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D", kVK_ANSI_E: "E",
        kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H", kVK_ANSI_I: "I", kVK_ANSI_J: "J",
        kVK_ANSI_K: "K", kVK_ANSI_L: "L", kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O",
        kVK_ANSI_P: "P", kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X", kVK_ANSI_Y: "Y",
        kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3", kVK_ANSI_4: "4",
        kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7", kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=", kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'", kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".",
        kVK_ANSI_Slash: "/", kVK_ANSI_Backslash: "\\", kVK_ANSI_Grave: "`"
    ]

    static func keyName(for keyCode: UInt32) -> String {
        keyNames[Int(keyCode)] ?? "#\(keyCode)"
    }
}

/// The OS-facing half of the hotkey center, replaceable in tests.
@MainActor
protocol HotkeyRegistrar: AnyObject {
    /// Called with the numeric id given to `register` and whether the key went down.
    var onEvent: (@MainActor (UInt32, Bool) -> Void)? { get set }
    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool
    func unregister(numericID: UInt32)
}

/// Used by `FeatureContext.testing`; accepts everything and never fires.
@MainActor
final class NoopHotkeyRegistrar: HotkeyRegistrar {
    var onEvent: (@MainActor (UInt32, Bool) -> Void)?
    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool { true }
    func unregister(numericID: UInt32) {}
}

@MainActor
final class GlobalHotkeyCenter {
    static let shared = GlobalHotkeyCenter()

    private struct Entry {
        var numericID: UInt32
        var hotkey: Hotkey
        var onPress: @MainActor () -> Void
        var onRelease: (@MainActor () -> Void)?
    }

    private let registrar: HotkeyRegistrar
    private var entries: [String: Entry] = [:]
    /// Kısayol sayfasında temizlenen ama sahibi çalışmaya devam eden kayıtların eylemleri; yeniden atanınca geri gelir.
    private var parked: [String: Entry] = [:]
    private var nextNumericID: UInt32 = 100

    init(registrar: HotkeyRegistrar = CarbonHotkeyRegistrar()) {
        self.registrar = registrar
        registrar.onEvent = { [weak self] numericID, pressed in
            self?.dispatch(numericID: numericID, pressed: pressed)
        }
    }

    /// Registers (or replaces) the shortcut owned by `id`. Returns false if the system refused it
    /// (for example because another app owns it); the previous shortcut of `id` is removed either way.
    @discardableResult
    func register(id: String, hotkey: Hotkey, onPress: @escaping @MainActor () -> Void,
                  onRelease: (@MainActor () -> Void)? = nil) -> Bool {
        unregister(id: id)
        let numericID = nextNumericID
        nextNumericID += 1
        guard registrar.register(hotkey, numericID: numericID) else { return false }
        entries[id] = Entry(numericID: numericID, hotkey: hotkey, onPress: onPress, onRelease: onRelease)
        return true
    }

    func unregister(id: String) {
        parked.removeValue(forKey: id)
        guard let entry = entries.removeValue(forKey: id) else { return }
        registrar.unregister(numericID: entry.numericID)
    }

    /// Şu an kayıtlı (sistemde etkin) kısayol kimlikleri.
    var registeredIDs: [String] { Array(entries.keys) }

    enum RebindResult: Equatable {
        /// Yeni kısayol etkin.
        case applied
        /// Kısayol kaldırıldı; sahibi çalışıyor ve eylemi saklandı.
        case cleared
        /// Sahibi şu an çalışmıyor (özellik kapalı); yalnızca kayıt değişir, bir sonraki açılışta uygulanır.
        case savedOnly
        /// Sistem yeni kombinasyonu reddetti (başka bir uygulama kullanıyor); eski kısayol geri yüklendi.
        case refused
    }

    /// Çalışan bir kısayolun tuş kombinasyonunu eylemini koruyarak değiştirir ya da (`nil`) kaldırır.
    func rebind(id: String, to hotkey: Hotkey?) -> RebindResult {
        guard let entry = entries[id] ?? parked[id] else { return .savedOnly }
        let previous = entries[id]
        unregister(id: id)
        guard let hotkey else {
            parked[id] = entry
            return .cleared
        }
        if register(id: id, hotkey: hotkey, onPress: entry.onPress, onRelease: entry.onRelease) { return .applied }
        if let previous { register(id: id, hotkey: previous.hotkey, onPress: previous.onPress, onRelease: previous.onRelease) }
        return .refused
    }

    func unregisterAll() {
        for id in Array(entries.keys) { unregister(id: id) }
    }

    func hotkey(for id: String) -> Hotkey? { entries[id]?.hotkey }

    private func dispatch(numericID: UInt32, pressed: Bool) {
        guard let entry = entries.values.first(where: { $0.numericID == numericID }) else { return }
        if pressed { entry.onPress() } else { entry.onRelease?() }
    }
}

/// Carbon implementation. One application-level handler serves every registered key.
@MainActor
final class CarbonHotkeyRegistrar: HotkeyRegistrar {
    var onEvent: (@MainActor (UInt32, Bool) -> Void)?
    private static let signature: OSType = 0x4D58_4748 // "MXGH"
    private var handler: EventHandlerRef?
    private var refs: [UInt32: EventHotKeyRef] = [:]

    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool {
        installHandlerIfNeeded()
        guard handler != nil else { return false }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(hotkey.keyCode, hotkey.modifiers,
            EventHotKeyID(signature: Self.signature, id: numericID), GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[numericID] = ref
        return true
    }

    func unregister(numericID: UInt32) {
        if let ref = refs.removeValue(forKey: numericID) { UnregisterEventHotKey(ref) }
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                identifier.signature == CarbonHotkeyRegistrar.signature else { return OSStatus(eventNotHandledErr) }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let registrar = Unmanaged<CarbonHotkeyRegistrar>.fromOpaque(context).takeUnretainedValue()
            let numericID = identifier.id
            Task { @MainActor in registrar.onEvent?(numericID, pressed) }
            return noErr
        }, types.count, &types, pointer, &handler)
    }
}

/// Click, then press the new combination. Esc cancels; the x button clears the shortcut.
struct HotkeyRecorderField: View {
    @Binding var hotkey: Hotkey?
    @State private var isRecording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                isRecording ? stopRecording() : startRecording()
            } label: {
                Text(label)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(minWidth: 110)
                    .padding(.vertical, 5).padding(.horizontal, 10)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.2), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.tr("Kısayol"))
            if hotkey != nil {
                Button {
                    hotkey = nil
                    stopRecording()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Kısayolu temizle"))
            }
        }
        .onDisappear { stopRecording() }
    }

    private var label: String {
        if isRecording { return L10n.tr("Tuşlara basın…") }
        return hotkey?.displayString ?? L10n.tr("Kısayol ata")
    }

    private func startRecording() {
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == UInt16(kVK_Escape) {
                stopRecording()
                return nil
            }
            let candidate = Hotkey(keyCode: UInt32(event.keyCode),
                modifiers: Hotkey.carbonModifiers(from: event.modifierFlags.intersection(.deviceIndependentFlagsMask)))
            if candidate.hasRequiredModifier {
                hotkey = candidate
                stopRecording()
            }
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
