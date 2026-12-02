import Carbon
import MacMaxxingCore
import SwiftUI

/// Persisted dictation preferences (`feature.dictation.*`).
@MainActor
final class DictationSettingsModel: ObservableObject {
    static let hotkeyKey = "hotkey"
    static let defaultHotkey = Hotkey(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(controlKey | optionKey))

    let store: FeatureDefaults

    /// Empty = the app/system language when supported.
    @Published var languageID: String { didSet { store.set(languageID.isEmpty ? nil : languageID, for: "language") } }
    /// Empty = system default microphone.
    @Published var microphoneUID: String { didSet { store.set(microphoneUID.isEmpty ? nil : microphoneUID, for: "microphone") } }
    @Published var mode: DictationTriggerMode { didSet { store.set(mode.rawValue, for: "mode") } }
    @Published var output: DictationOutputTarget { didSet { store.set(output.rawValue, for: "output") } }
    @Published var silenceTimeout: DictationSilenceTimeout { didSet { store.set(silenceTimeout.rawValue, for: "silence") } }
    @Published var spokenCommands: Bool { didSet { store.set(spokenCommands, for: "commands") } }
    @Published private(set) var hotkey: Hotkey?
    @Published var hotkeyFailed = false
    @Published private(set) var languages: [DictationLanguageOption] = []
    var onHotkeyChanged: () -> Void = {}
    private var shortcutObserver: ShortcutChangeObserver?

    init(store: FeatureDefaults) {
        self.store = store
        languageID = store.string("language") ?? ""
        microphoneUID = store.string("microphone") ?? ""
        mode = store.string("mode").flatMap(DictationTriggerMode.init(rawValue:)) ?? .toggle
        output = store.string("output").flatMap(DictationOutputTarget.init(rawValue:)) ?? .activeApp
        silenceTimeout = store.string("silence").flatMap(DictationSilenceTimeout.init(rawValue:)) ?? .off
        spokenCommands = store.bool("commands", default: true)
        hotkey = store.contains(Self.hotkeyKey)
            ? store.value(Self.hotkeyKey, as: StoredHotkey.self)?.hotkey
            : Self.defaultHotkey
        shortcutObserver = ShortcutChangeObserver(ids: [DictationFeature.featureID]) { [weak self] in
            self?.reloadHotkeyFromStore()
        }
    }

    /// Kısayollar sayfasında değiştirilen değeri depodan okur (tek doğruluk kaynağı).
    func reloadHotkeyFromStore() {
        hotkey = store.contains(Self.hotkeyKey)
            ? store.value(Self.hotkeyKey, as: StoredHotkey.self)?.hotkey
            : Self.defaultHotkey
        onHotkeyChanged()
    }

    func setHotkey(_ value: Hotkey?) {
        hotkey = value
        store.setValue(StoredHotkey(hotkey: value), for: Self.hotkeyKey)
        onHotkeyChanged()
    }

    func setLanguages(_ options: [DictationLanguageOption]) { languages = options }

    /// The language a new dictation uses.
    func resolvedLanguage(preferred: [String] = DictationLanguageCatalog.preferredIdentifiers) -> DictationLanguageOption? {
        DictationLanguageCatalog.resolve(storedID: languageID.isEmpty ? nil : languageID, preferred: preferred, options: languages)
    }

    func sessionOptions(locale: Locale = .current) -> DictationSession.Options {
        DictationSession.Options(spokenCommands: spokenCommands, silenceTimeout: silenceTimeout, locale: locale)
    }
}

struct DictationSettingsView: View {
    @ObservedObject var model: DictationSettingsModel
    let microphones: () -> [TeleprompterAudioInputDevice]
    let loadLanguages: @Sendable () async -> [DictationLanguageOption]
    @State private var devices: [TeleprompterAudioInputDevice] = []
    @State private var loadingLanguages = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                row(L10n.tr("Dil")) {
                    if loadingLanguages && model.languages.isEmpty {
                        ProgressView().controlSize(.small)
                    } else {
                        Picker("", selection: $model.languageID) {
                            Text(autoLanguageTitle).tag("")
                            ForEach(model.languages) { Text(verbatim: $0.name).tag($0.id) }
                        }
                        .labelsHidden().fixedSize()
                    }
                }
                row(L10n.tr("Mikrofon")) {
                    Picker("", selection: $model.microphoneUID) {
                        Text(L10n.tr("Sistem varsayılanı")).tag("")
                        ForEach(devices) { Text(verbatim: $0.name).tag($0.uid) }
                    }
                    .labelsHidden().fixedSize()
                }
                row(L10n.tr("Kısayol davranışı")) {
                    Picker("", selection: $model.mode) {
                        ForEach(DictationTriggerMode.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                row(L10n.tr("Metin nereye gitsin")) {
                    Picker("", selection: $model.output) {
                        ForEach(DictationOutputTarget.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                row(L10n.tr("Sessizlikten sonra otomatik bitir")) {
                    Picker("", selection: $model.silenceTimeout) {
                        ForEach(DictationSilenceTimeout.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                Toggle(L10n.tr("Sesli komutlar (yeni satır, nokta, virgül…)"), isOn: $model.spokenCommands)
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))

            HStack(spacing: 8) {
                Image(systemName: "keyboard").frame(width: 18).foregroundStyle(.secondary)
                Text(L10n.tr("Dikte kısayolu")).font(.system(size: 12, weight: .medium, design: .rounded))
                if model.hotkeyFailed {
                    Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                HotkeyRecorderField(hotkey: Binding(get: { model.hotkey }, set: { model.setHotkey($0) }))
            }
            if model.output == .activeApp {
                Text(L10n.tr("Etkin uygulamaya yazmak için Erişilebilirlik izni gerekir; yoksa metin panoya kopyalanır."))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Label(L10n.tr("Konuşma yalnızca bu Mac'te işlenir."), systemImage: "lock.fill")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
        .task {
            devices = microphones()
            guard model.languages.isEmpty else { return }
            loadingLanguages = true
            let options = await loadLanguages()
            model.setLanguages(options)
            loadingLanguages = false
        }
    }

    private var autoLanguageTitle: String {
        if let resolved = model.resolvedLanguage(), model.languageID.isEmpty {
            return L10n.tr("Otomatik (\(resolved.name))")
        }
        return L10n.tr("Otomatik")
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            content()
        }
    }
}
