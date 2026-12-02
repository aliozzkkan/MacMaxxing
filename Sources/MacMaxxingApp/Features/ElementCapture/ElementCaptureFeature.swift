import AppKit
import MacMaxxingCore
import SwiftUI

/// Persisted options of the feature. Reads happen on demand, so toggling takes effect at the next capture.
@MainActor
final class ElementCaptureSettingsModel: ObservableObject {
    @Published var copyToClipboard = true
    @Published var openMarkup = true
    @Published var includeWindowShadow = false
    @Published var hotkey: Hotkey?
    @Published var hotkeyFailed = false
    @Published var defaultDelay = 0

    let store: FeatureDefaults
    var onHotkeyChanged: () -> Void = {}
    private var shortcutObserver: ShortcutChangeObserver?

    init(store: FeatureDefaults) {
        self.store = store
        reload()
        shortcutObserver = ShortcutChangeObserver(ids: [ElementCaptureFeature.hotkeyID]) { [weak self] in
            guard let self else { return }
            self.hotkey = (self.store.value("hotkey") as StoredHotkey?)?.hotkey
            self.onHotkeyChanged()
        }
    }

    func reload() {
        copyToClipboard = store.bool("copyToClipboard", default: true)
        openMarkup = store.bool("openMarkup", default: true)
        includeWindowShadow = store.bool("includeWindowShadow", default: false)
        hotkey = (store.value("hotkey") as StoredHotkey?)?.hotkey
        defaultDelay = CaptureTimerOption.normalized(store.integer("defaultDelay", default: 0))
    }

    var options: ElementCaptureOptions {
        ElementCaptureOptions(copyToClipboard: copyToClipboard, openMarkup: openMarkup,
                              includeWindowShadow: includeWindowShadow)
    }

    var lastMode: ElementCaptureMode {
        get { store.string("lastMode").flatMap(ElementCaptureMode.init(rawValue:)) ?? .element }
        set { store.set(newValue.rawValue, for: "lastMode") }
    }

    func setCopyToClipboard(_ value: Bool) { copyToClipboard = value; store.set(value, for: "copyToClipboard") }
    func setOpenMarkup(_ value: Bool) { openMarkup = value; store.set(value, for: "openMarkup") }
    func setIncludeWindowShadow(_ value: Bool) { includeWindowShadow = value; store.set(value, for: "includeWindowShadow") }

    func setDefaultDelay(_ value: Int) {
        defaultDelay = CaptureTimerOption.normalized(value)
        store.set(defaultDelay, for: "defaultDelay")
    }

    func setHotkey(_ value: Hotkey?) {
        hotkey = value
        store.setValue(StoredHotkey(hotkey: value), for: "hotkey")
        onHotkeyChanged()
    }
}

@MainActor
final class ElementCaptureFeature: AppFeature {
    let id = "element-capture"
    var title: String { L10n.tr("Öğe yakalama") }
    var summary: String {
        L10n.tr("Bir arayüz öğesini, pencereyi, alanı veya ekranı seçip yakala; ardından ok, kutu, metin, bulanıklaştırma ve numaralarla işaretle.")
    }
    let symbol = "viewfinder"
    let category: FeatureCategory = .screen
    // Nothing runs and no permission is requested until the user starts a capture.
    let defaultEnabled = true

    private var context: FeatureContext?
    private var model: ElementCaptureSettingsModel?
    private var session: ElementCaptureSession?
    private var pipeline: ElementCapturePipeline?
    private let markup = ElementCaptureMarkupPresenter()
    private let engine: ElementCaptureEngine
    private var started = false
    private var countdownTask: Task<Void, Never>?
    static let timerActivityID = "element-capture.timer"

    static let hotkeyID = "element-capture.start"

    init(engine: ElementCaptureEngine = ScreenCaptureKitEngine()) { self.engine = engine }

    private func ensureModel(defaults: UserDefaults) -> ElementCaptureSettingsModel {
        if let model { return model }
        let created = ElementCaptureSettingsModel(store: FeatureDefaults(featureID: id, defaults: defaults))
        created.onHotkeyChanged = { [weak self] in self?.registerHotkey() }
        model = created
        return created
    }

    func start(context: FeatureContext) {
        stop()
        self.context = context
        let model = ensureModel(defaults: context.defaults)
        model.reload()
        started = true
        registerHotkey()
    }

    func stop() {
        started = false
        context?.hotkeys.unregister(id: Self.hotkeyID)
        session?.cancel()
        session = nil
        cancelCountdown()
    }

    private func registerHotkey() {
        guard started, let context, let model else { return }
        context.hotkeys.unregister(id: Self.hotkeyID)
        model.hotkeyFailed = false
        guard let hotkey = model.hotkey else { return }
        let ok = context.hotkeys.register(id: Self.hotkeyID, hotkey: hotkey) { [weak self] in
            guard let self else { return }
            self.begin(mode: self.model?.lastMode ?? .element)
        }
        model.hotkeyFailed = !ok
    }

    // MARK: Capture

    /// `delay` nil uses the default delay from the settings; the countdown runs after the target is chosen.
    func begin(mode: ElementCaptureMode, delay: Int? = nil) {
        guard let defaults = context?.defaults else { return }
        let model = ensureModel(defaults: defaults)
        session?.cancel()
        let newSession = ElementCaptureSession(
            mode: mode,
            includeWindowShadow: model.includeWindowShadow,
            onShadowChanged: { [weak model] in model?.setIncludeWindowShadow($0) },
            onModeChanged: { [weak model] in model?.lastMode = $0 },
            onFinish: { [weak self] target in
                self?.session = nil
                guard let target else { return }
                self?.perform(target, delay: delay ?? model.defaultDelay)
            })
        session = newSession
        newSession.start()
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        context?.liveActivities.end(id: Self.timerActivityID)
    }

    /// Shows the countdown pill in the notch; returns false when cancelled.
    private func runCountdown(_ seconds: Int) async -> Bool {
        guard seconds > 0, let center = context?.liveActivities else { return true }
        var remaining = seconds
        while remaining > 0 {
            center.post(LiveActivity(
                id: Self.timerActivityID, kind: .recording, priority: 54,
                leading: .symbol("timer"), trailing: .text("\(remaining)"), tint: .orange,
                accessibilityLabel: L10n.tr("Yakalama \(remaining) saniye sonra başlayacak. İptal etmek için dokunun."),
                expiresAt: nil, detailLines: [L10n.tr("Yakalama zamanlayıcısı")],
                tapAction: { [weak self] in self?.cancelCountdown() }))
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { center.end(id: Self.timerActivityID); return false }
            remaining -= 1
        }
        center.end(id: Self.timerActivityID)
        return true
    }

    private func perform(_ target: CaptureTarget, delay: Int) {
        guard let model else { return }
        let options = model.options
        let pipeline = makePipeline()
        countdownTask?.cancel()
        countdownTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard await self.runCountdown(delay) else { return }
            // Let the overlay windows leave the screen before pixels are read.
            try? await Task.sleep(for: .milliseconds(90))
            do {
                try await pipeline.run(target, options: options)
            } catch ElementCaptureError.permissionDenied {
                Self.presentScreenRecordingExplanation()
            } catch {
                self.presentFailure(error)
            }
        }
    }

    private func makePipeline() -> ElementCapturePipeline {
        if let pipeline { return pipeline }
        let created = ElementCapturePipeline(
            engine: engine,
            displays: { CaptureSystem.displays() },
            ensureScreenAccess: { [weak self] in self?.ensureScreenAccess() ?? false },
            copyPNG: { data in
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setData(data, forType: .png)
            },
            openMarkup: { [weak self] url, image in self?.markup.present(url: url, image: image) })
        pipeline = created
        return created
    }

    /// Asks the system only the first time; later denials fall through to the themed explanation.
    private func ensureScreenAccess() -> Bool {
        if CaptureSystem.hasScreenAccess { return true }
        let store = FeatureDefaults(featureID: id, defaults: context?.defaults ?? .standard)
        if !store.bool("screenAccessRequested") {
            store.set(true, for: "screenAccessRequested")
            return CGRequestScreenCaptureAccess()
        }
        return false
    }

    static func presentScreenRecordingExplanation() {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Yakalama için Ekran Kaydı izni gerekiyor")
        alert.informativeText = L10n.tr("Ekranın görüntüsünü alabilmek için Sistem Ayarları > Gizlilik ve Güvenlik > Ekran ve Sistem Ses Kaydı bölümünde MacMaxxing'e izin verin, ardından yeniden deneyin.")
        alert.addButton(withTitle: L10n.tr("Gizlilik ayarlarını aç"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        if alert.runModal() == .alertFirstButtonReturn,
           let url = PermissionCenter.settingsURL(for: .screenCapture) {
            NSWorkspace.shared.open(url)
        }
    }

    private func presentFailure(_ error: Error) {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Yakalama tamamlanamadı")
        alert.informativeText = (error as? ElementCaptureError) == .emptyRegion
            ? L10n.tr("Seçilen bölge ekranın dışında kaldı.")
            : error.localizedDescription
        alert.runModal()
    }

    // MARK: Palette and settings

    func paletteCommands() -> [PaletteCommand] {
        let hotkeyText = model?.hotkey?.displayString
        var commands = ElementCaptureMode.allCases.map { mode -> PaletteCommand in
            let title: String
            switch mode {
            case .element: title = L10n.tr("Öğe yakala")
            case .window: title = L10n.tr("Pencere yakala")
            case .area: title = L10n.tr("Alan yakala")
            case .display: title = L10n.tr("Ekranı yakala")
            }
            return PaletteCommand(id: "element-capture.\(mode.rawValue)", title: title,
                                  subtitle: hotkeyText ?? L10n.tr("Öğe yakalama"), symbol: mode.symbol,
                                  action: { [weak self] in self?.begin(mode: mode) })
        }
        for mode in [ElementCaptureMode.area, .window] {
            for seconds in CaptureTimerOption.paletteDelays {
                let name = mode == .area ? L10n.tr("Alan yakala") : L10n.tr("Pencere yakala")
                commands.append(PaletteCommand(
                    id: CaptureTimerOption.commandID(mode: mode, seconds: seconds),
                    title: L10n.tr("\(name): \(seconds) sn sonra"),
                    subtitle: L10n.tr("Seçimden sonra geri sayım"), symbol: "timer",
                    action: { [weak self] in self?.begin(mode: mode, delay: seconds) }))
            }
        }
        commands.append(PaletteCommand(
            id: CaptureTimerOption.closePinsCommandID, title: L10n.tr("Sabitlenenleri kapat"),
            subtitle: L10n.tr("Öğe yakalama"), symbol: "pin.slash",
            action: { CapturePinController.shared.closeAll() }))
        return commands
    }

    func settingsContent() -> AnyView? {
        let model = ensureModel(defaults: context?.defaults ?? .standard)
        return AnyView(ElementCaptureSettingsView(model: model))
    }
}

private struct ElementCaptureSettingsView: View {
    @ObservedObject var model: ElementCaptureSettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L10n.tr("Panoya da kopyala"), isOn: Binding(
                get: { model.copyToClipboard }, set: { model.setCopyToClipboard($0) }))
            Toggle(L10n.tr("Yakaladıktan sonra işaretlemeyi aç"), isOn: Binding(
                get: { model.openMarkup }, set: { model.setOpenMarkup($0) }))
            Toggle(L10n.tr("Pencere yakalarken gölgeyi dahil et"), isOn: Binding(
                get: { model.includeWindowShadow }, set: { model.setIncludeWindowShadow($0) }))
            HStack(spacing: 8) {
                Image(systemName: "timer").frame(width: 18).foregroundStyle(.secondary)
                Text(L10n.tr("Varsayılan gecikme")).font(.system(size: 12, weight: .medium, design: .rounded))
                Spacer(minLength: 8)
                Picker("", selection: Binding(get: { model.defaultDelay }, set: { model.setDefaultDelay($0) })) {
                    ForEach(CaptureTimerOption.delays, id: \.self) { seconds in
                        Text(seconds == 0 ? L10n.tr("Yok") : L10n.tr("\(seconds) sn")).tag(seconds)
                    }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
            HStack(spacing: 8) {
                Image(systemName: "keyboard").frame(width: 18).foregroundStyle(.secondary)
                Text(L10n.tr("Yakalamayı başlat")).font(.system(size: 12, weight: .medium, design: .rounded))
                if model.hotkeyFailed {
                    Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                HotkeyRecorderField(hotkey: Binding(get: { model.hotkey }, set: { model.setHotkey($0) }))
            }
            Text(L10n.tr("Yakalama sırasında: E öğe, W pencere, A alan, S ekran, Esc vazgeç. Öğe modunda ↑ üst öğeyi, ↓ alt öğeyi seçer."))
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .padding(.horizontal, 14).padding(.bottom, 12)
    }
}

/// Opens a fresh capture in the themed preview window with the markup toolbar already showing.
@MainActor
final class ElementCaptureMarkupPresenter {
    private var panel: ScreenshotPreviewPanel?
    private var session: ScreenshotAnnotationSession?

    func present(url: URL, image: CGImage) {
        session?.cancel()
        let annotationSession = ScreenshotAnnotationSession()
        session = annotationSession
        let panel = panel ?? makePanel()
        self.panel = panel
        let path = url.path
        panel.contentViewController = NSHostingController(rootView: ScreenshotShelfPreviewView(
            image: NSImage(cgImage: image, size: .zero),
            filename: url.lastPathComponent,
            fileURL: url,
            onClose: { [weak panel] in panel?.orderOut(nil) },
            onReveal: { ScreenshotHistoryActionService.reveal(path: path) },
            onCopy: { await ScreenshotHistoryActionService.copyImage(path: path) },
            onDelete: { [weak self, weak panel] in
                Task { @MainActor in
                    guard await self?.confirmAndTrash(path: path) == true else { return }
                    panel?.orderOut(nil)
                }
            },
            initiallyAnnotating: true,
            annotationSession: annotationSession,
            onPin: { CapturePinController.shared.pin(image) }))
        place(panel)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    private func confirmAndTrash(path: String) async -> Bool {
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("Yakalama Çöp Sepeti'ne taşınsın mı?")
        alert.informativeText = URL(fileURLWithPath: path).lastPathComponent
        alert.addButton(withTitle: L10n.tr("Çöp Sepeti'ne taşı"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        do {
            try await ScreenshotHistoryActionService.moveToTrash(path: path, report: { _ in })
            return true
        } catch {
            ScreenshotAnnotationService.reportSaveError(error)
            return false
        }
    }

    private func makePanel() -> ScreenshotPreviewPanel {
        let panel = ScreenshotPreviewPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
                                           styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = ScreenshotShelfLayout.previewWindowLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = true
        AppWindowChrome.configure(panel)
        panel.minSize = NSSize(width: 480, height: 420)
        return panel
    }

    private func place(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { panel.center(); return }
        let width = min(760, visible.width - 80), height = min(520, visible.height - 80)
        panel.setFrame(NSRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height),
                       display: true)
    }
}
