import AppKit
import MacMaxxingCore
import SwiftUI

/// Persisted recorder preferences (`feature.screen-recorder.*`).
@MainActor
final class ScreenRecorderSettingsModel: ObservableObject {
    static let hotkeyKey = "hotkey"
    /// The live model of the running feature; the Screen Recorder widget writes shared options through it.
    static weak var current: ScreenRecorderSettingsModel?

    @Published var options: ScreenRecordingOptions { didSet { store.setValue(options, for: "options") } }
    @Published var folder: URL {
        didSet {
            if folder.standardizedFileURL == ScreenRecordingFileNamer.defaultDirectory.standardizedFileURL {
                store.remove("folder")
            } else {
                store.set(folder.path, for: "folder")
            }
        }
    }
    @Published private(set) var hotkey: Hotkey?
    @Published var hotkeyFailed = false
    var onHotkeyChanged: () -> Void = {}
    private var shortcutObserver: ShortcutChangeObserver?

    let store: FeatureDefaults

    init(store: FeatureDefaults) {
        self.store = store
        var loaded = store.value("options", as: ScreenRecordingOptions.self) ?? ScreenRecordingOptions()
        if !ScreenRecordingOptions.supportedFrameRates.contains(loaded.framesPerSecond) { loaded.framesPerSecond = 30 }
        options = loaded
        folder = store.string("folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ScreenRecordingFileNamer.defaultDirectory
        hotkey = store.value(Self.hotkeyKey, as: StoredHotkey.self)?.hotkey
        shortcutObserver = ShortcutChangeObserver(ids: [ScreenRecorderFeature.featureID]) { [weak self] in
            guard let self else { return }
            self.hotkey = self.store.value(Self.hotkeyKey, as: StoredHotkey.self)?.hotkey
            self.onHotkeyChanged()
        }
    }

    func setHotkey(_ value: Hotkey?) {
        hotkey = value
        store.setValue(StoredHotkey(hotkey: value), for: Self.hotkeyKey)
        onHotkeyChanged()
    }
}

@MainActor
final class ScreenRecorderFeature: AppFeature {
    nonisolated static let featureID = "screen-recorder"

    let id = ScreenRecorderFeature.featureID
    var title: String { L10n.tr("Ekran kaydı") }
    var summary: String { L10n.tr("Ekranı, bir pencereyi veya seçtiğiniz alanı sesle birlikte kaydedin; süre çentikte görünür.") }
    let symbol = "record.circle"
    let category: FeatureCategory = .screen
    /// Does nothing and asks for no permission until the user starts a recording.
    let defaultEnabled = true
    var requirements: [FeatureRequirement] { [.screenRecording] }

    private let service: ScreenRecorderService
    private var context: FeatureContext?
    private var model: ScreenRecorderSettingsModel?
    private var resultController: RecordingResultController?

    init(service: ScreenRecorderService = .shared) { self.service = service }

    private func ensureModel(defaults: UserDefaults) -> ScreenRecorderSettingsModel {
        if let model { return model }
        let created = ScreenRecorderSettingsModel(store: FeatureDefaults(featureID: id, defaults: defaults))
        created.onHotkeyChanged = { [weak self] in self?.registerHotkey() }
        ScreenRecorderSettingsModel.current = created
        model = created
        return created
    }

    func start(context: FeatureContext) {
        self.context = context
        let model = ensureModel(defaults: context.defaults)
        service.liveActivities = context.liveActivities
        service.outputDirectory = model.folder
        let results = RecordingResultController(addToShelf: { context.addFilesToShelf($0) })
        resultController = results
        service.onFinished = { [weak results] url in results?.show(url: url) }
        registerHotkey()
    }

    func stop() {
        context?.hotkeys.unregister(id: id)
        service.onFinished = nil
        if service.state.isBusy {
            // Finish the file cleanly (feature disabled or app quitting): wait briefly for the movie to close.
            if service.isRecording { service.stop() } else { service.cancel() }
            let deadline = Date().addingTimeInterval(ScreenRecorderEngineFactory.finalizeTimeout + 2)
            while service.state.isBusy, Date() < deadline {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
            }
        }
        resultController?.dismiss()
        resultController = nil
        context = nil
    }

    // MARK: Actions

    private func begin(_ target: ScreenRecordingTarget) {
        guard Self.isSupported else {
            ScreenRecorderAlerts.presentFailure(ScreenRecorderEngineFactory.unsupportedNote)
            return
        }
        guard let model else { return }
        service.outputDirectory = model.folder
        service.start(target, options: model.options)
    }

    private static var isSupported: Bool { ScreenRecorderService.isSupported }

    private func toggle() {
        if service.state.isBusy { service.isRecording ? service.stop() : service.cancel() } else { begin(.display(nil)) }
    }

    private func registerHotkey() {
        guard let context, let model else { return }
        context.hotkeys.unregister(id: id)
        model.hotkeyFailed = false
        guard let hotkey = model.hotkey else { return }
        let ok = context.hotkeys.register(id: id, hotkey: hotkey) { [weak self] in self?.toggle() }
        model.hotkeyFailed = !ok
    }

    func paletteCommands() -> [PaletteCommand] {
        guard Self.isSupported else { return [] }
        let subtitle = L10n.tr("Ekran kaydı")
        // "kayıt" does not occur in "Ekran kaydı"; the keywords make the plain word find these commands.
        let keywords = L10n.tr("kayıt video çekim")
        let commands = [
            PaletteCommand(id: "screen-recorder.display", title: L10n.tr("Ekran kaydını başlat: Tüm ekran"),
                           subtitle: subtitle, symbol: "display", action: { [weak self] in self?.begin(.display(nil)) }),
            PaletteCommand(id: "screen-recorder.window", title: L10n.tr("Ekran kaydını başlat: Pencere"),
                           subtitle: subtitle, symbol: "macwindow", action: { [weak self] in self?.begin(.window) }),
            PaletteCommand(id: "screen-recorder.area", title: L10n.tr("Ekran kaydını başlat: Alan"),
                           subtitle: subtitle, symbol: "rectangle.dashed", action: { [weak self] in self?.begin(.area) }),
            PaletteCommand(id: "screen-recorder.stop", title: L10n.tr("Ekran kaydını durdur"),
                           subtitle: subtitle, symbol: "stop.circle", action: { [weak self] in self?.service.stop() })
        ]
        return commands.map { command in
            var command = command
            command.keywords = keywords
            return command
        }
    }

    func settingsContent() -> AnyView? {
        let model = ensureModel(defaults: context?.defaults ?? .standard)
        return AnyView(ScreenRecorderSettingsView(model: model, supported: Self.isSupported) { [weak self] in
            self?.service.outputDirectory = model.folder
        })
    }
}

private struct ScreenRecorderSettingsView: View {
    @ObservedObject var model: ScreenRecorderSettingsModel
    let supported: Bool
    let folderChanged: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !supported {
                Label(ScreenRecorderEngineFactory.unsupportedNote, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
            }
            Group {
                Toggle(L10n.tr("Sistem sesini kaydet"), isOn: $model.options.systemAudio)
                Toggle(L10n.tr("Mikrofonu kaydet"), isOn: $model.options.microphone)
                Toggle(L10n.tr("İmleci göster"), isOn: $model.options.showsCursor)
                Toggle(L10n.tr("Başlamadan önce 3 saniye geri say"), isOn: $model.options.countdown)
                Picker(L10n.tr("Kare hızı"), selection: $model.options.framesPerSecond) {
                    ForEach(ScreenRecordingOptions.supportedFrameRates, id: \.self) { Text(verbatim: "\($0) fps").tag($0) }
                }
                .pickerStyle(.segmented)
                Picker(L10n.tr("Kalite"), selection: $model.options.quality) {
                    ForEach(ScreenRecordingQuality.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))

            HStack(spacing: 8) {
                Text(L10n.tr("Kayıt klasörü")).font(.system(size: 12, weight: .medium, design: .rounded))
                Spacer(minLength: 8)
                Text(verbatim: model.folder.abbreviatingWithTildeInPath)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Button(L10n.tr("Seç…")) { chooseFolder() }.controlSize(.small)
            }
            HStack(spacing: 8) {
                Image(systemName: "keyboard").frame(width: 18).foregroundStyle(.secondary)
                Text(L10n.tr("Başlat / durdur kısayolu")).font(.system(size: 12, weight: .medium, design: .rounded))
                if model.hotkeyFailed {
                    Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                HotkeyRecorderField(hotkey: Binding(get: { model.hotkey }, set: { model.setHotkey($0) }))
            }
        }
        .disabled(!supported)
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = model.folder.deletingLastPathComponent()
        panel.prompt = L10n.tr("Seç")
        if AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url {
            model.folder = url
            folderChanged()
        }
    }
}

private extension URL {
    var abbreviatingWithTildeInPath: String { (path as NSString).abbreviatingWithTildeInPath }
}
