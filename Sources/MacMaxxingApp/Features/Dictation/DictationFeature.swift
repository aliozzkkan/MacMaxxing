import AppKit
import MacMaxxingCore
import SwiftUI

/// Voice to text: hold or toggle a hotkey, speak, and the text lands where the cursor is.
/// Everything is recognized on this Mac; nothing is sent to a server.
@MainActor
final class DictationFeature: AppFeature {
    nonisolated static let featureID = "dictation"

    let id = DictationFeature.featureID
    var title: String { L10n.tr("Sesten yazıya") }
    var summary: String { L10n.tr("Kısayola basıp konuşun; metin imlecin olduğu yere yazılır. Konuşma yalnızca bu Mac'te işlenir.") }
    let symbol = "mic.badge.plus"
    let category: FeatureCategory = .productivity
    /// Opens the microphone, so it starts off.
    let defaultEnabled = false
    /// Accessibility is only needed to type into other apps; without it the text is copied instead.
    var requirements: [FeatureRequirement] { [.microphone, .speechRecognition] }

    private let engineFactory: @MainActor () -> DictationEngine
    private let presenter: DictationPresenting
    private let languageLoader: @Sendable () async -> [DictationLanguageOption]
    private let outputEnvironment: @MainActor (FeatureContext) -> DictationOutputEnvironment
    private let transcriber: DictationFileTranscribing
    private let now: () -> Date
    private let fileController = DictationFileTranscriptionController()

    private var context: FeatureContext?
    private var model: DictationSettingsModel?
    private var languageTask: Task<Void, Never>?

    private(set) var session: DictationSession?
    private(set) var routingTask: Task<Void, Never>?
    private(set) var lastOutcome: DictationOutcome?

    init(engineFactory: @escaping @MainActor () -> DictationEngine = { SpeechDictationEngine() },
         presenter: DictationPresenting? = nil,
         languageLoader: @escaping @Sendable () async -> [DictationLanguageOption] = {
             await Task.detached(priority: .userInitiated) { DictationLanguageCatalog.loadLive() }.value
         },
         outputEnvironment: @escaping @MainActor (FeatureContext) -> DictationOutputEnvironment = { .live(context: $0) },
         transcriber: DictationFileTranscribing = SpeechFileTranscriber(),
         now: @escaping () -> Date = Date.init) {
        self.engineFactory = engineFactory
        self.presenter = presenter ?? DictationPanelController()
        self.languageLoader = languageLoader
        self.outputEnvironment = outputEnvironment
        self.transcriber = transcriber
        self.now = now
    }

    var settings: DictationSettingsModel { ensureModel(defaults: context?.defaults ?? .standard) }

    /// A dictation that is still running (not yet finished, cancelled or failed).
    var isDictating: Bool { session.map { !$0.state.isTerminal } ?? false }

    private func ensureModel(defaults: UserDefaults) -> DictationSettingsModel {
        if let model { return model }
        let created = DictationSettingsModel(store: FeatureDefaults(featureID: id, defaults: defaults))
        created.onHotkeyChanged = { [weak self] in self?.registerHotkey() }
        model = created
        return created
    }

    // MARK: Lifecycle

    func start(context: FeatureContext) {
        self.context = context
        let model = ensureModel(defaults: context.defaults)
        languageTask?.cancel()
        languageTask = Task { [weak self, languageLoader] in
            let options = await languageLoader()
            guard !Task.isCancelled else { return }
            self?.model?.setLanguages(options)
        }
        _ = model
        registerHotkey()
    }

    func stop() {
        languageTask?.cancel()
        languageTask = nil
        context?.hotkeys.unregister(id: id)
        session?.cancel()
        session = nil
        routingTask?.cancel()
        presenter.dismiss()
        fileController.close()
        context = nil
    }

    // MARK: Hotkey

    private func registerHotkey() {
        guard let context, let model else { return }
        context.hotkeys.unregister(id: id)
        model.hotkeyFailed = false
        guard let hotkey = model.hotkey else { return }
        let ok = context.hotkeys.register(id: id, hotkey: hotkey,
                                          onPress: { [weak self] in self?.hotkeyPressed() },
                                          onRelease: { [weak self] in self?.hotkeyReleased() })
        model.hotkeyFailed = !ok
    }

    private func hotkeyPressed() {
        switch settings.mode {
        case .toggle:
            if isDictating { finishDictation() } else { beginDictation() }
        case .hold:
            if !isDictating { beginDictation() }
        }
    }

    private func hotkeyReleased() {
        guard settings.mode == .hold, isDictating else { return }
        finishDictation()
    }

    // MARK: Dictation

    func beginDictation() {
        guard let context, !isDictating else { return }
        let model = ensureModel(defaults: context.defaults)
        let language = model.resolvedLanguage() ?? Self.fallbackLanguage()
        let created = DictationSession(engine: engineFactory(), language: language, microphoneUID: model.microphoneUID,
                                       options: model.sessionOptions(locale: Locale(identifier: language.id)), now: now)
        created.onLanguageChanged = { [weak model] option in model?.languageID = option.id }
        created.onFinished = { [weak self] text in self?.route(text) }
        created.onCancelled = { [weak self] in self?.endSession() }
        created.onFailed = { [weak self] _ in self?.dismissFailureSoon() }
        session = created
        presenter.show(session: created, languages: model.languages)
        created.begin()
    }

    func finishDictation() { session?.finish() }

    private func endSession() {
        presenter.dismiss()
        session = nil
    }

    private func dismissFailureSoon() {
        guard let failing = session else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard let self, self.session === failing, failing.state.isTerminal else { return }
            self.endSession()
        }
    }

    private func route(_ text: String) {
        guard let context else { return }
        let target = settings.output
        let router = DictationOutputRouter(environment: outputEnvironment(context))
        presenter.dismiss()
        session = nil
        routingTask = Task { @MainActor [weak self] in
            // Let the capsule disappear and the hotkey modifiers come up before pasting.
            if target == .activeApp { try? await Task.sleep(for: .milliseconds(150)) }
            let outcome = await router.route(text, to: target)
            self?.lastOutcome = outcome
            if let message = outcome.toastMessage { self?.presenter.showToast(message, isWarning: outcome.isFallback || outcome == .empty) }
        }
    }

    /// Used until the on-device language list has been read: the app language as the recognizer sees it.
    static func fallbackLanguage() -> DictationLanguageOption {
        let id = DictationLanguageCatalog.normalized(DictationLanguageCatalog.preferredIdentifiers.first ?? "en_US")
        return DictationLanguageOption(id: id, name: L10n.currentLocale.localizedString(forIdentifier: id) ?? id)
    }

    // MARK: Palette and settings

    func paletteCommands() -> [PaletteCommand] {
        let subtitle = title
        return [
            PaletteCommand(id: "dictation.start", title: L10n.tr("Dikteyi başlat"), subtitle: subtitle,
                           symbol: "mic.fill", action: { [weak self] in self?.beginDictation() }),
            PaletteCommand(id: "dictation.finish", title: L10n.tr("Dikteyi bitir"), subtitle: subtitle,
                           symbol: "checkmark.circle", action: { [weak self] in self?.finishDictation() }),
            PaletteCommand(id: "dictation.file", title: L10n.tr("Ses dosyasını yazıya çevir…"), subtitle: subtitle,
                           symbol: "waveform.badge.mic", action: { [weak self] in self?.transcribeFile() })
        ]
    }

    private func transcribeFile() {
        guard let context else { return }
        let language = settings.resolvedLanguage() ?? Self.fallbackLanguage()
        fileController.chooseAndTranscribe(
            language: language, transcriber: transcriber,
            copy: { text in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            },
            addToShelf: context.addTextToShelf)
    }

    func settingsContent() -> AnyView? {
        AnyView(DictationSettingsView(model: settings,
                                      microphones: { TeleprompterAudioInputDevice.allInputDevices() },
                                      loadLanguages: languageLoader))
    }
}
