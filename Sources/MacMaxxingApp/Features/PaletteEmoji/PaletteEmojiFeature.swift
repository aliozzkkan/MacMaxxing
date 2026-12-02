import AppKit
import ApplicationServices
import Carbon
import MacMaxxingCore
import SwiftUI

/// ":kalp" / ":heart" in the command palette lists matching emoji; ↩ copies and (with Accessibility) pastes.
@MainActor
final class PaletteEmojiFeature: AppFeature, PaletteQueryProvider {
    let id = "palette-emoji"
    var title: String { L10n.tr("Emoji arama") }
    var summary: String { L10n.tr("Komut paletinde : ile başlayıp emoji ara; seçileni kopyalar ve yapıştırır.") }
    let symbol = "face.smiling"
    let category = FeatureCategory.productivity
    let defaultEnabled = true

    private var store: FeatureDefaults
    private var canPaste: () -> Bool
    private var previousApplication: () -> NSRunningApplication?
    private var paste: (NSRunningApplication?) -> Void
    private var context: FeatureContext?
    static let hotkeyKey = "picker-hotkey"
    static let hotkeyID = "emoji-picker"
    /// ⌃⌥E unless the user picked another shortcut or cleared it.
    static let defaultHotkey = Hotkey(keyCode: UInt32(kVK_ANSI_E), modifiers: UInt32(controlKey | optionKey))
    /// The floating emoji grid; picks go through `pick`, which pastes into the app that was frontmost before it opened.
    private(set) lazy var picker = EmojiPickerController(recents: { [weak self] in self?.recents ?? [] },
                                                        onPick: { [weak self] in self?.pick($0) })
    /// The running instance, so static palette commands can open the picker.
    static weak var shared: PaletteEmojiFeature?

    init(defaults: UserDefaults = .standard,
         canPaste: @escaping () -> Bool = { AXIsProcessTrusted() },
         previousApplication: @escaping () -> NSRunningApplication? = { PaletteContext.previousApplication },
         paste: @escaping (NSRunningApplication?) -> Void = { PlainTextPasteService.paste(into: $0) }) {
        store = FeatureDefaults(featureID: "palette-emoji", defaults: defaults)
        self.canPaste = canPaste
        self.previousApplication = previousApplication
        self.paste = paste
    }

    var paletteProvider: (any PaletteQueryProvider)? { self }
    var resultLimit: Int { EmojiSearch.recentsLimit }

    func start(context: FeatureContext) {
        self.context = context
        store = FeatureDefaults(featureID: id, defaults: context.defaults)
        Self.shared = self
        applyHotkey()
    }

    func stop() {
        context?.hotkeys.unregister(id: Self.hotkeyID)
        picker.stop()
        context = nil
        if Self.shared === self { Self.shared = nil }
    }

    func showPicker() { picker.show() }

    var pickerHotkey: Hotkey? {
        if let stored: StoredHotkey = store.value(Self.hotkeyKey) { return stored.hotkey }
        return Self.defaultHotkey
    }

    @discardableResult
    func setPickerHotkey(_ hotkey: Hotkey?) -> Bool {
        store.setValue(StoredHotkey(hotkey: hotkey), for: Self.hotkeyKey)
        return applyHotkey()
    }

    /// Re-registers the stored shortcut; returns false when the system refused it.
    @discardableResult
    func applyHotkey() -> Bool {
        guard let context else { return true }
        context.hotkeys.unregister(id: Self.hotkeyID)
        guard let hotkey = pickerHotkey else { return true }
        return context.hotkeys.register(id: Self.hotkeyID, hotkey: hotkey) { [weak self] in self?.picker.toggle() }
    }

    var recents: [String] {
        get { store.value("recents", as: [String].self) ?? [] }
        set { store.setValue(Array(newValue.prefix(EmojiSearch.recentsLimit)), for: "recents") }
    }

    /// The query after the leading ":"; `nil` when the palette text is not an emoji query.
    static func term(from query: String) -> String? {
        guard query.hasPrefix(":") else { return nil }
        return String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
    }

    func results(for query: String) async -> [PaletteCommand] {
        guard let term = Self.term(from: query) else { return [] }
        let openRow = PaletteCommand(id: "emoji-open-picker", title: L10n.tr("Emoji seçiciyi aç"),
                                     subtitle: L10n.tr("Emoji'leri tablodan seç"), symbol: "face.smiling",
                                     section: L10n.tr("Emoji")) { [weak self] in self?.showPicker() }
        let pastes = canPaste()
        let hint = pastes ? L10n.tr("Kopyala ve yapıştır") : L10n.tr("Panoya kopyala • Yapıştırmak için Erişilebilirlik izni gerekir")
        let rows = EmojiSearch.search(term, recents: recents).map { glyph in
            let candidate = EmojiSearch.candidate(for: glyph)
            let title = candidate?.label.isEmpty == false ? candidate!.label : glyph
            let english = candidate?.unicodeName ?? ""
            return PaletteCommand(id: "emoji-" + glyph, title: title.prefix(1).uppercased() + title.dropFirst(),
                                  subtitle: english.isEmpty ? hint : "\(english) • \(hint)", symbol: "face.smiling",
                                  section: L10n.tr("Emoji"), glyph: glyph) { [weak self] in self?.pick(glyph) }
        }
        return term.isEmpty ? [openRow] + rows : rows
    }

    func pick(_ glyph: String) {
        recents = EmojiSearch.updatedRecents(recents, adding: glyph)
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(glyph, forType: .string)
        if canPaste() { paste(previousApplication()) }
    }

    func settingsContent() -> AnyView? {
        AnyView(EmojiSettingsView(feature: self))
    }
}

private struct EmojiSettingsView: View {
    let feature: PaletteEmojiFeature
    @State private var recentCount = 0
    @State private var hotkey: Hotkey?
    @State private var hotkeyFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("Tetikleyici: komut paletinde : yazın (örnek :kalp, :heart). Yalnızca : yazınca son kullanılanlar listelenir."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Text(L10n.tr("Emoji seçici: kısayola basın ya da komut paletinde “emoji” yazın. ⌥↩ seçiciyi kapatmadan ekler."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            HStack {
                Text(L10n.tr("Emoji seçici kısayolu"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                HotkeyRecorderField(hotkey: Binding(get: { hotkey }, set: { value in
                    hotkey = value
                    hotkeyFailed = !feature.setPickerHotkey(value)
                }))
            }
            if hotkeyFailed {
                Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
            }
            HStack {
                Text(L10n.tr("Son kullanılan emoji: \(recentCount)"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.tr("Temizle")) { feature.recents = []; recentCount = 0 }
                    .controlSize(.small).disabled(recentCount == 0)
            }
        }
        .onAppear { recentCount = feature.recents.count; hotkey = feature.pickerHotkey }
        .onReceive(ShortcutRegistry.changes) { note in
            if ShortcutRegistry.changedID(note) == PaletteEmojiFeature.hotkeyID { hotkey = feature.pickerHotkey }
        }
    }
}
