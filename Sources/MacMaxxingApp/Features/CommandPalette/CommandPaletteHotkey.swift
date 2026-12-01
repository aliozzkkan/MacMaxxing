import Carbon
import MacMaxxingCore
import SwiftUI

/// Persistence and presets for the Command Palette global shortcut.
/// "Never set" falls back to ⌃⌥Space; a stored `nil` means the user cleared it on purpose.
@MainActor
final class CommandPaletteHotkeyModel: ObservableObject {
    static let shared = CommandPaletteHotkeyModel()

    static let defaultHotkey = Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
    static let spotlightLikeHotkey = Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey))
    static let storageKey = "hotkey"

    @Published private(set) var hotkey: Hotkey?
    /// Set by the controller after each registration attempt; true when the system refused the combination.
    @Published var registrationFailed = false
    /// "Palet yoğunluğu": extra frosting over the palette's glass, 0...1.
    @Published private(set) var glassDensity: Double
    static let glassDensityKey = "glassDensity"
    static let defaultGlassDensity = 0.6
    /// Called after every user change so the controller can re-register immediately.
    var onChange: () -> Void = {}

    private let store: FeatureDefaults

    init(store: FeatureDefaults = FeatureDefaults(featureID: "command-palette")) {
        self.store = store
        hotkey = Self.resolve(store: store)
        glassDensity = store.value(Self.glassDensityKey, as: Double.self) ?? Self.defaultGlassDensity
    }

    func setGlassDensity(_ value: Double) {
        let clamped = min(max(value, 0), 1)
        store.setValue(clamped, for: Self.glassDensityKey)
        glassDensity = clamped
    }

    static func resolve(store: FeatureDefaults) -> Hotkey? {
        if let stored: StoredHotkey = store.value(storageKey) { return stored.hotkey }
        return defaultHotkey
    }

    func set(_ newValue: Hotkey?) {
        store.setValue(StoredHotkey(hotkey: newValue), for: Self.storageKey)
        hotkey = newValue
        onChange()
    }

    func reset() {
        store.remove(Self.storageKey)
        hotkey = Self.defaultHotkey
        onChange()
    }

    func matches(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> Bool {
        guard let hotkey else { return false }
        return hotkey.keyCode == UInt32(keyCode)
            && hotkey.modifiers == Hotkey.carbonModifiers(from: flags.intersection(.deviceIndependentFlagsMask))
    }
}

/// Settings card shown at the top of Ayarlar > Araçlar.
struct CommandPaletteHotkeyCard: View {
    let colorScheme: ColorScheme
    @ObservedObject var model: CommandPaletteHotkeyModel = .shared

    private var primary: Color { colorScheme == .dark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15) }
    private var secondary: Color { primary.opacity(0.52) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: "command").font(.system(size: 16, weight: .semibold)).foregroundStyle(primary).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.tr("Komut Paleti")).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(primary)
                    Text(L10n.tr("Komutlara, widgetlara ve pano geçmişine her yerden ulaşan arama penceresi."))
                        .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Text(L10n.tr("Komut Paleti kısayolu")).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(primary)
                Spacer(minLength: 8)
                HotkeyRecorderField(hotkey: Binding(get: { model.hotkey }, set: { model.set($0) }))
            }
            HStack(spacing: 8) {
                presetButton("⌃⌥Space", CommandPaletteHotkeyModel.defaultHotkey)
                presetButton("⌥Space", CommandPaletteHotkeyModel.spotlightLikeHotkey)
                Spacer(minLength: 8)
                Button(L10n.tr("Varsayılana dön")) { model.reset() }.controlSize(.small)
            }
            HStack(spacing: 8) {
                Text(L10n.tr("Palet yoğunluğu")).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(primary)
                Spacer(minLength: 8)
                Text(L10n.tr("Şeffaf")).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(secondary)
                Slider(value: Binding(get: { model.glassDensity }, set: { model.setGlassDensity($0) }), in: 0...1)
                    .controlSize(.small).frame(width: 140)
                Text(L10n.tr("Mat")).font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(secondary)
            }
            if model.hotkey == nil {
                Text(L10n.tr("Kısayol kapalı. Komut Paleti menü çubuğundan açılabilir."))
                    .font(.system(size: 10, weight: .medium, design: .rounded)).foregroundStyle(secondary)
            } else if model.registrationFailed {
                Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
                    .labelStyle(.titleAndIcon)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(primary.opacity(0.070))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func presetButton(_ title: String, _ value: Hotkey) -> some View {
        Button(title) { model.set(value) }
            .controlSize(.small)
            .disabled(model.hotkey == value)
    }
}
