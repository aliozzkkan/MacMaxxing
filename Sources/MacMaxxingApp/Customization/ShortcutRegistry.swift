import AppKit
import Carbon
import Combine
import MacMaxxingCore

/// Uygulamanın tüm genel kısayollarının tek listesi. Her giriş, `GlobalHotkeyCenter` kimliğini, kaydın
/// nerede ve hangi biçimde tutulduğunu ve varsayılan kombinasyonu bilir; Ayarlar > Kısayollar sayfası
/// ve çakışma denetimi bu listeyi kullanır.
struct ShortcutAction: Identifiable, Equatable {
    enum Storage: Equatable {
        /// `StoredHotkey` JSON'u (alan yoksa varsayılan, `hotkey: nil` = bilerek temizlenmiş).
        case stored(featureID: String, key: String)
        /// Doğrudan `Hotkey` JSON'u; temizleme varsa ayrı bir bayrakla tutulur.
        case plain(featureID: String, key: String, clearedKey: String?)
        /// Komut Paleti kendi modelini kullanır.
        case palette
    }

    let id: String
    let title: String
    let group: String
    let featureID: String?
    let storage: Storage
    let defaultHotkey: Hotkey?

    /// Temizlenebilir mi? Varsayılanı olan ve temizlemeyi saklayamayan kayıtlar yalnızca sıfırlanır.
    var canClear: Bool {
        if case .plain(_, _, nil) = storage { return defaultHotkey == nil }
        return true
    }
}

@MainActor
enum ShortcutRegistry {
    static let paletteID = CommandPaletteController.hotkeyID

    /// `set` ve `reset` bir kaydı değiştirdiğinde yayınlanır; `userInfo["id"]` eylem kimliğidir.
    /// Kısayol sayfası dışında kayıtlı özellikler ve ayar kartları bunu dinleyip depodan yeniden okur.
    static let didChangeNotification = Notification.Name("MacMaxxing.ShortcutRegistry.didChange")

    static var changes: NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: didChangeNotification)
    }

    static func changedID(_ notification: Notification) -> String? {
        notification.userInfo?["id"] as? String
    }

    private static func announce(_ id: String) {
        NotificationCenter.default.post(name: didChangeNotification, object: nil, userInfo: ["id": id])
    }

    static func actions() -> [ShortcutAction] {
        var list: [ShortcutAction] = [
            ShortcutAction(
                id: paletteID, title: L10n.tr("Komut Paleti"), group: L10n.tr("Genel"), featureID: nil,
                storage: .palette, defaultHotkey: CommandPaletteHotkeyModel.defaultHotkey),
            ShortcutAction(
                id: ActionRingFeature.hotkeyID, title: L10n.tr("Eylem halkası"), group: L10n.tr("Genel"),
                featureID: ActionRingFeature.featureID,
                storage: .stored(featureID: ActionRingFeature.featureID, key: "hotkey"),
                defaultHotkey: ActionRingStore.defaultHotkey),
            ShortcutAction(
                id: PaletteEmojiFeature.hotkeyID, title: L10n.tr("Emoji seçici"), group: L10n.tr("Genel"),
                featureID: "palette-emoji",
                storage: .stored(featureID: "palette-emoji", key: PaletteEmojiFeature.hotkeyKey),
                defaultHotkey: PaletteEmojiFeature.defaultHotkey),
            ShortcutAction(
                id: DictationFeature.featureID, title: L10n.tr("Dikte"), group: L10n.tr("Genel"),
                featureID: DictationFeature.featureID,
                storage: .stored(featureID: DictationFeature.featureID, key: DictationSettingsModel.hotkeyKey),
                defaultHotkey: DictationSettingsModel.defaultHotkey),
            ShortcutAction(
                id: CallControlsFeature.hotkeyID, title: L10n.tr("Arama sessize alma"), group: L10n.tr("Genel"),
                featureID: CallControlsFeature.featureID,
                storage: .stored(featureID: CallControlsFeature.featureID, key: CallControlsSettingsModel.hotkeyKey),
                defaultHotkey: nil),
            ShortcutAction(
                id: ScreenRecorderFeature.featureID, title: L10n.tr("Ekran kaydı"), group: L10n.tr("Ekran"),
                featureID: ScreenRecorderFeature.featureID,
                storage: .stored(featureID: ScreenRecorderFeature.featureID, key: ScreenRecorderSettingsModel.hotkeyKey),
                defaultHotkey: nil),
            ShortcutAction(
                id: ElementCaptureFeature.hotkeyID, title: L10n.tr("Öğe yakalama"), group: L10n.tr("Ekran"),
                featureID: "element-capture", storage: .stored(featureID: "element-capture", key: "hotkey"),
                defaultHotkey: nil),
            ShortcutAction(
                id: MenuBarCenterFeature.featureID, title: L10n.tr("Menü çubuğu kontrol merkezi"), group: L10n.tr("Ekran"),
                featureID: MenuBarCenterFeature.featureID,
                storage: .plain(featureID: MenuBarCenterFeature.featureID, key: MenuBarCenterSettings.hotkeyKey, clearedKey: nil),
                defaultHotkey: nil),
            ShortcutAction(
                id: MenuBarOrganizerFeature.featureID, title: L10n.tr("Menü çubuğu düzenleyici"), group: L10n.tr("Ekran"),
                featureID: MenuBarOrganizerFeature.featureID,
                storage: .plain(featureID: MenuBarOrganizerFeature.featureID, key: MenuBarOrganizerFeature.hotkeyKey, clearedKey: nil),
                defaultHotkey: nil),
            ShortcutAction(
                id: FloatingShelfFeature.featureID, title: L10n.tr("Kayan raf"), group: L10n.tr("Ekran"),
                featureID: FloatingShelfFeature.featureID,
                storage: .plain(featureID: FloatingShelfFeature.featureID, key: FloatingShelfFeature.hotkeyKey, clearedKey: nil),
                defaultHotkey: nil),
            ShortcutAction(
                id: QuickTerminalFeature.featureID, title: L10n.tr("Hızlı terminal"), group: L10n.tr("Geliştirici"),
                featureID: QuickTerminalFeature.featureID,
                storage: .plain(featureID: QuickTerminalFeature.featureID, key: QuickTerminalFeature.hotkeyKey,
                                clearedKey: QuickTerminalFeature.hotkeyClearedKey),
                defaultHotkey: QuickTerminalFeature.defaultHotkey)
        ]
        for action in WindowSnapAction.allCases {
            list.append(ShortcutAction(
                id: WindowSnapFeature.hotkeyID(action), title: action.title, group: L10n.tr("Pencere yerleşimi"),
                featureID: "window-snap", storage: .stored(featureID: "window-snap", key: "hotkey.\(action.rawValue)"),
                defaultHotkey: WindowSnapHotkeys.defaults[action]))
        }
        return list
    }

    // MARK: Okuma ve yazma

    static func current(_ action: ShortcutAction, defaults: UserDefaults = .standard) -> Hotkey? {
        switch action.storage {
        case .palette:
            return CommandPaletteHotkeyModel.shared.hotkey
        case .stored(let featureID, let key):
            let store = FeatureDefaults(featureID: featureID, defaults: defaults)
            if featureID == "window-snap" { WindowSnapHotkeys.migrateLegacyDefaults(store: store) }
            if let stored: StoredHotkey = store.value(key) { return stored.hotkey }
            return action.defaultHotkey
        case .plain(let featureID, let key, let clearedKey):
            let store = FeatureDefaults(featureID: featureID, defaults: defaults)
            if let clearedKey, store.bool(clearedKey) { return nil }
            return store.value(key, as: Hotkey.self) ?? action.defaultHotkey
        }
    }

    /// Kaydı yazar. Komut Paleti kendi modeliyle anında yeniden kaydolur; diğerleri `rebind` ile.
    @discardableResult
    static func set(
        _ hotkey: Hotkey?, for action: ShortcutAction, defaults: UserDefaults = .standard,
        center: GlobalHotkeyCenter = .shared
    ) -> GlobalHotkeyCenter.RebindResult {
        switch action.storage {
        case .palette:
            CommandPaletteHotkeyModel.shared.set(hotkey)
            announce(action.id)
            return hotkey == nil ? .cleared : .applied
        case .stored(let featureID, let key):
            FeatureDefaults(featureID: featureID, defaults: defaults).setValue(StoredHotkey(hotkey: hotkey), for: key)
        case .plain(let featureID, let key, let clearedKey):
            let store = FeatureDefaults(featureID: featureID, defaults: defaults)
            if let clearedKey { store.set(hotkey == nil, for: clearedKey) }
            store.setValue(hotkey, for: key)
        }
        let result = center.rebind(id: action.id, to: hotkey)
        announce(action.id)
        return result
    }

    static func reset(_ action: ShortcutAction, defaults: UserDefaults = .standard, center: GlobalHotkeyCenter = .shared) {
        switch action.storage {
        case .palette:
            CommandPaletteHotkeyModel.shared.reset()
            announce(action.id)
            return
        case .stored(let featureID, let key):
            FeatureDefaults(featureID: featureID, defaults: defaults).remove(key)
        case .plain(let featureID, let key, let clearedKey):
            let store = FeatureDefaults(featureID: featureID, defaults: defaults)
            store.remove(key)
            if let clearedKey { store.remove(clearedKey) }
        }
        _ = center.rebind(id: action.id, to: action.defaultHotkey)
        announce(action.id)
    }
}

/// Bir özelliğin kendi kısayol kimliklerindeki kayıt değişikliklerini dinler (tek doğruluk kaynağı depodur).
@MainActor
final class ShortcutChangeObserver {
    private var subscription: AnyCancellable?

    init(matching: @escaping @Sendable (String) -> Bool, handler: @escaping @MainActor () -> Void) {
        subscription = ShortcutRegistry.changes.sink { note in
            guard let id = note.userInfo?["id"] as? String, matching(id) else { return }
            MainActor.assumeIsolated { handler() }
        }
    }

    convenience init(ids: Set<String>, handler: @escaping @MainActor () -> Void) {
        self.init(matching: { ids.contains($0) }, handler: handler)
    }
}

// MARK: - Çakışma denetimi

/// Saf çakışma mantığı: uygulama içi tekrar ve bilinen sistem kısayolları.
enum ShortcutConflicts {
    /// `candidate`ı zaten kullanan başka eylemler (kimlik → kombinasyon eşlemesinden).
    static func duplicates(of candidate: Hotkey, excluding id: String, in assignments: [String: Hotkey]) -> [String] {
        assignments.filter { $0.key != id && $0.value == candidate }.map(\.key).sorted()
    }

    struct SystemShortcut {
        let hotkey: Hotkey
        let name: String
    }

    private static func key(_ code: Int, _ modifiers: Int, _ name: String) -> SystemShortcut {
        SystemShortcut(hotkey: Hotkey(keyCode: UInt32(code), modifiers: UInt32(modifiers)), name: name)
    }

    /// Bilinen macOS sistem kısayolları (varsayılan atamalar; kullanıcı değiştirmiş olabilir).
    static let knownSystem: [SystemShortcut] = [
        key(kVK_Space, cmdKey, L10n.tr("Spotlight")),
        key(kVK_Space, cmdKey | optionKey, L10n.tr("Finder araması")),
        key(kVK_Space, controlKey, L10n.tr("Giriş kaynağı değiştirme")),
        key(kVK_Space, controlKey | cmdKey, L10n.tr("Emoji ve semboller")),
        key(kVK_Tab, cmdKey, L10n.tr("Uygulama değiştirici")),
        key(kVK_ANSI_Grave, cmdKey, L10n.tr("Pencere değiştirme")),
        key(kVK_ANSI_Q, cmdKey, L10n.tr("Uygulamadan çık")),
        key(kVK_ANSI_W, cmdKey, L10n.tr("Pencereyi kapat")),
        key(kVK_ANSI_H, cmdKey, L10n.tr("Uygulamayı gizle")),
        key(kVK_ANSI_M, cmdKey, L10n.tr("Pencereyi Dock'a indir")),
        key(kVK_ANSI_C, cmdKey, L10n.tr("Kopyala")),
        key(kVK_ANSI_V, cmdKey, L10n.tr("Yapıştır")),
        key(kVK_ANSI_3, cmdKey | shiftKey, L10n.tr("Ekran görüntüsü (tüm ekran)")),
        key(kVK_ANSI_4, cmdKey | shiftKey, L10n.tr("Ekran görüntüsü (bölge)")),
        key(kVK_ANSI_5, cmdKey | shiftKey, L10n.tr("Ekran görüntüsü araçları")),
        key(kVK_ANSI_Q, controlKey | cmdKey, L10n.tr("Ekranı kilitle")),
        key(kVK_Escape, cmdKey | optionKey, L10n.tr("Uygulamalardan çıkmaya zorla")),
        key(kVK_ANSI_D, cmdKey | optionKey, L10n.tr("Dock'u gizle")),
        key(kVK_LeftArrow, controlKey, L10n.tr("Önceki masaüstü")),
        key(kVK_RightArrow, controlKey, L10n.tr("Sonraki masaüstü")),
        key(kVK_UpArrow, controlKey, L10n.tr("Mission Control")),
        key(kVK_DownArrow, controlKey, L10n.tr("Uygulama pencereleri"))
    ]

    static func systemShortcut(matching hotkey: Hotkey) -> String? {
        knownSystem.first { $0.hotkey == hotkey }?.name
    }
}
