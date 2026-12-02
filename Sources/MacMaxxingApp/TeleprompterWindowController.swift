import AppKit
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct TeleprompterDocument: Codable, Equatable, Sendable {
    var pages: [String]
    var currentPageIndex: Int
    var speed: Double
    var fontSize: Double
    var opacity: Double
    var playbackMode: TeleprompterPlaybackMode
    var speechLocale: String
    var fontFamily: TeleprompterFontFamily
    var textColor: TeleprompterTextColor
}

actor TeleprompterDocumentIO {
    static let shared = TeleprompterDocumentIO()
    static let maximumDocumentBytes = 32 * 1_024 * 1_024
    enum Loaded: Sendable { case text(String), document(TeleprompterDocument) }

    func read(_ url: URL) async throws -> Loaded {
        try Task.checkCancellation()
        let data = try BoundedFileReader.read(url, maximumBytes: Self.maximumDocumentBytes)
        try Task.checkCancellation()
        if url.pathExtension.lowercased() == "txt" {
            guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
            return .text(text)
        }
        return .document(try JSONDecoder().decode(TeleprompterDocument.self, from: data))
    }

    func write(_ document: TeleprompterDocument, to url: URL) async throws {
        try Task.checkCancellation()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        guard data.count <= Self.maximumDocumentBytes else { throw CocoaError(.fileReadTooLarge) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }
}

private extension UTType {
    static let macMaxxingTeleprompter = UTType(exportedAs: "com.macmaxxing.teleprompter")
}

@MainActor
final class TeleprompterModel: ObservableObject {
    private enum Key {
        static let script = "teleprompter.script"
        static let speed = "teleprompter.speed"
        static let fontSize = "teleprompter.fontSize"
        static let opacity = "teleprompter.opacity"
        static let playbackMode = "teleprompter.playbackMode"
        static let speechLocale = "teleprompter.speechLocale"
        static let selectedMicUID = "teleprompter.selectedMicUID"
        static let hideFromScreenShare = "teleprompter.hideFromScreenShare"
        static let windowWidth = "teleprompter.windowWidth"
        static let windowHeight = "teleprompter.windowHeight"
        static let fontFamily = "teleprompter.fontFamily"
        static let textColor = "teleprompter.textColor"
        static let windowMode = "teleprompter.windowMode"
        static let selectedDisplayID = "teleprompter.selectedDisplayID"
        static let isMuted = "teleprompter.isMuted"
        static let pages = "teleprompter.pages"
        static let currentPageIndex = "teleprompter.currentPageIndex"
        static let autoDetectLanguage = "teleprompter.autoDetectLanguage"
        static let autoAdvancePages = "teleprompter.autoAdvancePages"
        static let pageCountdownSeconds = "teleprompter.pageCountdownSeconds"
        static let pageTransition = "teleprompter.pageTransition"
        static let externalDisplayMode = "teleprompter.externalDisplayMode"
        static let externalDisplayID = "teleprompter.externalDisplayID"
        static let autoStartCameraRecording = "teleprompter.autoStartCameraRecording"
    }

    @Published var script: String {
        didSet {
            defaults.set(script, forKey: Key.script)
            if pages.indices.contains(currentPageIndex) {
                pages[currentPageIndex] = script
                persistPages()
            }
        }
    }
    @Published var speed: Double {
        didSet {
            let sanitized = TeleprompterConfiguration.sanitizedSpeed(speed)
            if speed != sanitized { speed = sanitized }
            defaults.set(sanitized, forKey: Key.speed)
        }
    }
    @Published var fontSize: Double {
        didSet {
            let sanitized = TeleprompterConfiguration.sanitizedFontSize(fontSize)
            if fontSize != sanitized { fontSize = sanitized }
            defaults.set(sanitized, forKey: Key.fontSize)
        }
    }
    @Published var opacity: Double {
        didSet {
            let sanitized = TeleprompterConfiguration.sanitizedOpacity(opacity)
            if opacity != sanitized { opacity = sanitized }
            defaults.set(sanitized, forKey: Key.opacity)
        }
    }
    @Published var playbackMode: TeleprompterPlaybackMode {
        didSet { defaults.set(playbackMode.rawValue, forKey: Key.playbackMode) }
    }
    @Published var speechLocale: String {
        didSet { defaults.set(speechLocale, forKey: Key.speechLocale) }
    }
    @Published var selectedMicUID: String {
        didSet { defaults.set(selectedMicUID, forKey: Key.selectedMicUID) }
    }
    @Published var hideFromScreenShare: Bool {
        didSet { defaults.set(hideFromScreenShare, forKey: Key.hideFromScreenShare) }
    }
    @Published var windowWidth: Double {
        didSet {
            let value = TeleprompterConfiguration.sanitizedWindowWidth(windowWidth)
            if value != windowWidth { windowWidth = value }
            defaults.set(value, forKey: Key.windowWidth)
        }
    }
    @Published var windowHeight: Double {
        didSet {
            let value = TeleprompterConfiguration.sanitizedWindowHeight(windowHeight)
            if value != windowHeight { windowHeight = value }
            defaults.set(value, forKey: Key.windowHeight)
        }
    }
    @Published var fontFamily: TeleprompterFontFamily {
        didSet { defaults.set(fontFamily.rawValue, forKey: Key.fontFamily) }
    }
    @Published var textColor: TeleprompterTextColor {
        didSet { defaults.set(textColor.rawValue, forKey: Key.textColor) }
    }
    @Published var windowMode: TeleprompterWindowMode {
        didSet { defaults.set(windowMode.rawValue, forKey: Key.windowMode) }
    }
    @Published var selectedDisplayID: UInt32 {
        didSet { defaults.set(Int(selectedDisplayID), forKey: Key.selectedDisplayID) }
    }
    @Published var isMuted: Bool {
        didSet { defaults.set(isMuted, forKey: Key.isMuted) }
    }
    @Published var autoDetectLanguage: Bool {
        didSet { defaults.set(autoDetectLanguage, forKey: Key.autoDetectLanguage) }
    }
    @Published private(set) var detectedLanguageName: String?
    @Published var autoAdvancePages: Bool {
        didSet { defaults.set(autoAdvancePages, forKey: Key.autoAdvancePages) }
    }
    @Published var pageCountdownSeconds: Int {
        didSet { defaults.set(pageCountdownSeconds, forKey: Key.pageCountdownSeconds) }
    }
    @Published var pageTransition: TeleprompterPageTransition {
        didSet { defaults.set(pageTransition.rawValue, forKey: Key.pageTransition) }
    }
    @Published private(set) var pageCountdownRemaining: Int?
    @Published var externalDisplayMode: TeleprompterExternalDisplayMode {
        didSet { defaults.set(externalDisplayMode.rawValue, forKey: Key.externalDisplayMode) }
    }
    @Published var externalDisplayID: UInt32 {
        didSet { defaults.set(Int(externalDisplayID), forKey: Key.externalDisplayID) }
    }
    @Published var autoStartCameraRecording: Bool {
        didSet { defaults.set(autoStartCameraRecording, forKey: Key.autoStartCameraRecording) }
    }
    @Published private(set) var pages: [String] = [""]
    @Published private(set) var currentPageIndex = 0
    @Published var isRunning = false
    @Published var isFinished = false
    @Published private(set) var restartToken = 0
    @Published private(set) var readingProgress: Double = 0
    @Published private(set) var sessionStartedAt: Date?
    @Published private(set) var documentName = L10n.tr("Adsız metin")
    private var speechRecognizerStorage: TeleprompterSpeechRecognizer?

    var speechRecognizer: TeleprompterSpeechRecognizer {
        if let speechRecognizerStorage {
            return speechRecognizerStorage
        }

        let recognizer = TeleprompterSpeechRecognizer()
        speechRecognizerStorage = recognizer
        return recognizer
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
        script = defaults.string(forKey: Key.script) ?? ""
        speed = TeleprompterConfiguration.sanitizedSpeed(
            defaults.object(forKey: Key.speed) as? Double ?? TeleprompterConfiguration.defaultSpeed
        )
        fontSize = TeleprompterConfiguration.sanitizedFontSize(
            defaults.object(forKey: Key.fontSize) as? Double ?? TeleprompterConfiguration.defaultFontSize
        )
        opacity = TeleprompterConfiguration.sanitizedOpacity(
            defaults.object(forKey: Key.opacity) as? Double ?? TeleprompterConfiguration.defaultOpacity
        )
        playbackMode = TeleprompterPlaybackMode(
            rawValue: defaults.string(forKey: Key.playbackMode) ?? ""
        ) ?? .classic
        speechLocale = defaults.string(forKey: Key.speechLocale) ?? Locale.current.identifier
        selectedMicUID = defaults.string(forKey: Key.selectedMicUID) ?? ""
        hideFromScreenShare = defaults.bool(forKey: Key.hideFromScreenShare)
        windowWidth = TeleprompterConfiguration.sanitizedWindowWidth(
            defaults.object(forKey: Key.windowWidth) as? Double
                ?? TeleprompterConfiguration.defaultWindowWidth
        )
        windowHeight = TeleprompterConfiguration.sanitizedWindowHeight(
            defaults.object(forKey: Key.windowHeight) as? Double
                ?? TeleprompterConfiguration.defaultWindowHeight
        )
        fontFamily = TeleprompterFontFamily(
            rawValue: defaults.string(forKey: Key.fontFamily) ?? ""
        ) ?? .sans
        textColor = TeleprompterTextColor(
            rawValue: defaults.string(forKey: Key.textColor) ?? ""
        ) ?? .yellow
        windowMode = TeleprompterWindowMode(
            rawValue: defaults.string(forKey: Key.windowMode) ?? ""
        ) ?? .notch
        selectedDisplayID = UInt32(max(0, defaults.integer(forKey: Key.selectedDisplayID)))
        isMuted = defaults.bool(forKey: Key.isMuted)
        autoDetectLanguage = defaults.object(forKey: Key.autoDetectLanguage) as? Bool ?? true
        detectedLanguageName = nil
        autoAdvancePages = defaults.object(forKey: Key.autoAdvancePages) as? Bool ?? true
        pageCountdownSeconds = defaults.object(forKey: Key.pageCountdownSeconds) as? Int ?? 3
        pageTransition = TeleprompterPageTransition(
            rawValue: defaults.string(forKey: Key.pageTransition) ?? ""
        ) ?? .smooth
        pageCountdownRemaining = nil
        externalDisplayMode = TeleprompterExternalDisplayMode(
            rawValue: defaults.string(forKey: Key.externalDisplayMode) ?? ""
        ) ?? .off
        externalDisplayID = UInt32(max(0, defaults.integer(forKey: Key.externalDisplayID)))
        autoStartCameraRecording = defaults.bool(forKey: Key.autoStartCameraRecording)
        if let data = defaults.data(forKey: Key.pages),
           let savedPages = try? JSONDecoder().decode([String].self, from: data),
           !savedPages.isEmpty {
            pages = savedPages
            currentPageIndex = min(
                max(0, defaults.integer(forKey: Key.currentPageIndex)),
                savedPages.count - 1
            )
            script = savedPages[currentPageIndex]
        } else {
            pages = [script]
        }
    }

    var hasScript: Bool {
        !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasNextPage: Bool { currentPageIndex + 1 < pages.count }

    func addPage() {
        pages.append("")
        selectPage(pages.count - 1)
    }

    func deleteCurrentPage() {
        guard pages.count > 1 else {
            script = ""
            return
        }
        pages.remove(at: currentPageIndex)
        currentPageIndex = min(currentPageIndex, pages.count - 1)
        script = pages[currentPageIndex]
        persistPages()
    }

    func selectPage(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        currentPageIndex = index
        defaults.set(index, forKey: Key.currentPageIndex)
        script = pages[index]
    }

    fileprivate func replaceDocument(with document: TeleprompterDocument, name: String) {
        let loadedPages = document.pages.isEmpty ? [""] : document.pages
        pages = loadedPages
        currentPageIndex = min(max(0, document.currentPageIndex), loadedPages.count - 1)
        speed = document.speed
        fontSize = document.fontSize
        opacity = document.opacity
        playbackMode = document.playbackMode
        speechLocale = document.speechLocale
        fontFamily = document.fontFamily
        textColor = document.textColor
        script = loadedPages[currentPageIndex]
        documentName = name
        persistPages()
        detectLanguageIfNeeded()
    }

    func replaceWithPlainText(_ text: String, name: String) {
        pages = [text]
        currentPageIndex = 0
        script = text
        documentName = name
        persistPages()
        detectLanguageIfNeeded()
    }

    fileprivate func documentSnapshot() -> TeleprompterDocument {
        TeleprompterDocument(
            pages: pages,
            currentPageIndex: currentPageIndex,
            speed: speed,
            fontSize: fontSize,
            opacity: opacity,
            playbackMode: playbackMode,
            speechLocale: speechLocale,
            fontFamily: fontFamily,
            textColor: textColor
        )
    }

    func markDocumentSaved(as name: String) {
        documentName = name
    }

    func setPageCountdown(_ value: Int?) {
        pageCountdownRemaining = value
    }

    @discardableResult
    func advanceToNextPage() -> Bool {
        guard hasNextPage else { return false }
        selectPage(currentPageIndex + 1)
        return true
    }

    private func persistPages() {
        guard let data = try? JSONEncoder().encode(pages) else { return }
        defaults.set(data, forKey: Key.pages)
        defaults.set(currentPageIndex, forKey: Key.currentPageIndex)
    }

    func restart() {
        isFinished = false
        readingProgress = 0
        sessionStartedAt = Date()
        restartToken += 1
        isRunning = true
    }

    func startSpeechIfNeeded() {
        detectLanguageIfNeeded()
        guard playbackMode.requiresMicrophone, !isMuted else {
            speechRecognizerStorage?.stop()
            return
        }
        speechRecognizer.start(
            with: script,
            mode: playbackMode,
            speechLocale: speechLocale,
            selectedMicUID: selectedMicUID
        )
    }

    func stopSpeech() {
        speechRecognizerStorage?.stop()
    }

    func updateReadingProgress(_ progress: Double) {
        let value = min(1, max(0, progress))
        guard abs(value - readingProgress) >= 0.005 || value == 0 || value == 1 else { return }
        readingProgress = value
    }

    func detectLanguageIfNeeded() {
        guard autoDetectLanguage, let result = TeleprompterLanguageDetection.detect(in: script) else {
            detectedLanguageName = nil
            return
        }
        speechLocale = result.localeIdentifier
        detectedLanguageName = result.displayName
    }

    #if DEBUG
    var hasPreparedSpeechRecognizerForTesting: Bool {
        speechRecognizerStorage != nil
    }
    #endif
}

@MainActor
final class TeleprompterWindowController {
    private static let editorSize = NSSize(width: 1180, height: 885)
    static let editorSizing = AppWindowSizing(defaultSize: editorSize, minimumSize: NSSize(width: 960, height: 680))
    private let editorSizeGuard = AppWindowSizeGuard(sizing: TeleprompterWindowController.editorSizing)
    private static let prompterSize = NSSize(width: 560, height: 230)

    let model: TeleprompterModel
    var onStateChanged: (() -> Void)?
    var onOpenCameraStudio: (() -> Void)?
    var onStartCameraRecording: (() -> Void)?

    private var editorPanel: NSPanel?
    private var prompterPanel: NSPanel?
    private var externalDisplayPanel: NSPanel?
    private var hasPositionedEditor = false
    private var documentURL: URL?
    private var documentTask: Task<Void, Never>?
    private var documentTicket = UUID()
    private var pageAdvanceTask: Task<Void, Never>?
    private let shortcutMonitor = TeleprompterGlobalShortcutMonitor()

    init(defaults: UserDefaults = AppPreferences.shared) {
        model = TeleprompterModel(defaults: defaults)
        shortcutMonitor.onPlayPause = { [weak self] in self?.togglePlayback() }
        shortcutMonitor.onRestart = { [weak self] in self?.restartPlayback() }
        shortcutMonitor.onSpeedUp = { [weak self] in self?.adjustSpeed(by: 4) }
        shortcutMonitor.onSpeedDown = { [weak self] in self?.adjustSpeed(by: -4) }
        shortcutMonitor.isPrompterActive = { [weak self] in self?.prompterPanel?.isVisible == true }
        shortcutMonitor.start()
    }

    func showEditor(on preferredScreen: NSScreen? = nil) {
        let targetScreen = preferredScreen ?? prompterPanel?.screen ?? editorPanel?.screen ?? NSScreen.main
        model.isRunning = false
        model.isFinished = false
        model.stopSpeech()
        prompterPanel?.orderOut(nil)
        onStateChanged?()

        let panel = preparedEditorPanel()
        if !hasPositionedEditor {
            placeEditor(panel, on: targetScreen)
            hasPositionedEditor = true
        }
        panel.orderFrontRegardless()
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    func start(on preferredScreen: NSScreen? = nil) {
        guard model.hasScript else { return }
        let configuredScreen = NSScreen.screens.first { $0.teleprompterDisplayID == model.selectedDisplayID }
        let targetScreen = configuredScreen ?? preferredScreen ?? editorPanel?.screen ?? prompterPanel?.screen ?? NSScreen.main
        pageAdvanceTask?.cancel()
        model.setPageCountdown(nil)
        model.restart()
        model.startSpeechIfNeeded()
        editorPanel?.orderOut(nil)

        if model.autoStartCameraRecording {
            onStartCameraRecording?()
        }

        let panel = preparedPrompterPanel()
        panel.sharingType = model.hideFromScreenShare ? .none : .readOnly
        panel.isMovableByWindowBackground = model.windowMode == .floating
        if model.windowMode == .fullscreen, let targetScreen {
            panel.setFrame(targetScreen.frame, display: true)
        } else {
            panel.setContentSize(NSSize(width: model.windowWidth, height: model.windowHeight))
            placePrompter(panel, on: targetScreen)
        }
        panel.makeKeyAndOrderFront(nil)
        showExternalDisplayIfNeeded(excluding: targetScreen)
        onStateChanged?()
    }

    func stop() {
        pageAdvanceTask?.cancel()
        pageAdvanceTask = nil
        model.setPageCountdown(nil)
        model.isRunning = false
        model.stopSpeech()
        prompterPanel?.orderOut(nil)
        externalDisplayPanel?.orderOut(nil)
        onStateChanged?()
    }

    private func togglePlayback() {
        guard prompterPanel?.isVisible == true else { return }
        model.isRunning.toggle()
        if model.isRunning {
            if model.playbackMode.requiresMicrophone { model.speechRecognizer.resume() }
        } else {
            model.stopSpeech()
        }
    }

    private func restartPlayback() {
        guard prompterPanel?.isVisible == true else { return }
        model.restart()
        model.startSpeechIfNeeded()
    }

    private func adjustSpeed(by amount: Double) {
        guard prompterPanel?.isVisible == true else { return }
        model.speed += amount
    }

    private func openDocument() {
        let panel = NSOpenPanel()
        panel.title = L10n.tr("Teleprompter Metni Aç")
        panel.allowedContentTypes = [.macMaxxingTeleprompter, .plainText, .json]
        panel.allowsMultipleSelection = false
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
        documentTask?.cancel()
        documentTask = Task { [weak self] in await self?.loadDocument(from: url) }
    }

    func loadDocument(
        from url: URL,
        read: @Sendable (URL) async throws -> TeleprompterDocumentIO.Loaded = { try await TeleprompterDocumentIO.shared.read($0) },
        reportError: ((Error) -> Void)? = nil
    ) async {
        let ticket = UUID()
        documentTicket = ticket
        let original = model.documentSnapshot()
        do {
            let loaded = try await read(url)
            try Task.checkCancellation()
            guard documentTicket == ticket else { return }
            // Preserve edits made while an external disk or file is loading.
            guard model.documentSnapshot() == original else { throw CocoaError(.userCancelled) }
            switch loaded {
            case .text(let text):
                model.replaceWithPlainText(text, name: url.deletingPathExtension().lastPathComponent)
            case .document(let document):
                model.replaceDocument(with: document, name: url.deletingPathExtension().lastPathComponent)
            }
            documentURL = url.pathExtension.lowercased() == "txt" ? nil : url
        } catch {
            guard documentTicket == ticket, !Task.isCancelled else { return }
            if let reportError { reportError(error) }
            else { presentDocumentError(L10n.tr("Dosya açılamadı"), error: error) }
        }
    }

    private func saveDocument() {
        let destination: URL
        if let documentURL {
            destination = documentURL
        } else {
            let panel = NSSavePanel()
            panel.title = L10n.tr("Teleprompter Metnini Kaydet")
            panel.allowedContentTypes = [.macMaxxingTeleprompter]
            panel.nameFieldStringValue = "\(model.documentName).macprompter"
            guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
            destination = url
        }
        documentTask?.cancel()
        let ticket = UUID()
        documentTicket = ticket
        let document = model.documentSnapshot()
        documentTask = Task { [weak self] in
            do {
                try await TeleprompterDocumentIO.shared.write(document, to: destination)
                try Task.checkCancellation()
                guard let self, documentTicket == ticket else { return }
                documentURL = destination
                model.markDocumentSaved(as: destination.deletingPathExtension().lastPathComponent)
            } catch {
                guard let self, documentTicket == ticket, !Task.isCancelled else { return }
                presentDocumentError(L10n.tr("Dosya kaydedilemedi"), error: error)
            }
        }
    }

    private func presentDocumentError(_ title: String, error: Error) {
        let alert = AppThemedAlert()
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.runModal()
    }

    func reposition() {
        repositionExternalDisplayPanel()
        guard let panel = prompterPanel, panel.isVisible else { return }
        guard model.windowMode != .floating else { return }
        if model.windowMode == .fullscreen, let screen = panel.screen ?? NSScreen.main {
            panel.setFrame(screen.frame, display: true)
        } else {
            placePrompter(panel, on: panel.screen ?? NSScreen.main)
        }
    }

    /// What the `teleprompter` capability reports about the script.
    var scriptSummary: (wordCount: Int, preview: String, isRunning: Bool) {
        let normalizedScript = model.script
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        let preview = normalizedScript.isEmpty
            ? L10n.tr("Metni ekleyip kaydırmayı başlat")
            : String(normalizedScript.prefix(72)) + (normalizedScript.count > 72 ? "…" : "")
        return (normalizedScript.split(separator: " ").count, preview, model.isRunning)
    }

    #if DEBUG
    func panelSizesForTesting() -> (editor: NSSize, prompter: NSSize) {
        let editor = preparedEditorPanel()
        let prompter = preparedPrompterPanel()
        editor.contentView?.layoutSubtreeIfNeeded()
        prompter.contentView?.layoutSubtreeIfNeeded()
        return (editor.frame.size, prompter.frame.size)
    }

    func scrollingLayoutForTesting() -> (viewport: NSSize, document: NSSize)? {
        guard let rootView = preparedPrompterPanel().contentView else { return nil }
        rootView.layoutSubtreeIfNeeded()
        var pendingViews = [rootView]
        while let view = pendingViews.popLast() {
            if let scrollView = view as? TeleprompterLayoutScrollView,
               let documentView = scrollView.documentView {
                return (scrollView.contentSize, documentView.frame.size)
            }
            pendingViews.append(contentsOf: view.subviews)
        }
        return nil
    }

    func editorScreenshotForTesting() -> NSImage? {
        let panel = preparedEditorPanel()
        panel.setContentSize(Self.editorSize)
        guard let view = panel.contentView else { return nil }
        view.frame = NSRect(origin: .zero, size: Self.editorSize)
        view.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(bitmap)
        return image
    }
    #endif

    private func makeEditorPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.editorSize),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("Teleprompter")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.delegate = editorSizeGuard
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        AppWindowChrome.configure(panel)
        panel.level = .floating
        panel.collectionBehavior = [.fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

    private func makePrompterPanel() -> NSPanel {
        let panel = TeleprompterOverlayPanel(
            contentRect: NSRect(origin: .zero, size: Self.prompterSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

    private func showExternalDisplayIfNeeded(excluding primaryScreen: NSScreen?) {
        guard model.externalDisplayMode != .off else {
            externalDisplayPanel?.orderOut(nil)
            return
        }
        let screens = NSScreen.screens
        let selected = screens.first { $0.teleprompterDisplayID == model.externalDisplayID }
        let fallback = screens.first { $0.teleprompterDisplayID != primaryScreen?.teleprompterDisplayID }
        guard let screen = selected ?? fallback else {
            externalDisplayPanel?.orderOut(nil)
            return
        }
        let panel = externalDisplayPanel ?? makeExternalDisplayPanel()
        panel.contentViewController = NSHostingController(rootView: TeleprompterExternalDisplayView(
            model: model,
            speechRecognizer: model.speechRecognizer
        ))
        panel.sharingType = model.hideFromScreenShare ? .none : .readOnly
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        externalDisplayPanel = panel
    }

    /// Screen topology changed: re-resolve the external screen. If it is gone, hide the opaque
    /// black panel so it cannot cover another display; if it moved, follow it.
    private func repositionExternalDisplayPanel() {
        guard let panel = externalDisplayPanel, panel.isVisible else { return }
        guard model.externalDisplayMode != .off else {
            panel.orderOut(nil)
            return
        }
        let screens = NSScreen.screens
        let primaryID = prompterPanel?.screen?.teleprompterDisplayID
        let selected = screens.first { $0.teleprompterDisplayID == model.externalDisplayID }
        let fallback = screens.first { $0.teleprompterDisplayID != primaryID }
        guard let screen = selected ?? fallback else {
            panel.orderOut(nil)
            return
        }
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: true) }
    }

    private func makeExternalDisplayPanel() -> NSPanel {
        let panel = TeleprompterOverlayPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .black
        panel.isOpaque = true
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

    private func preparedEditorPanel() -> NSPanel {
        if let editorPanel { return editorPanel }
        let panel = makeEditorPanel()
        renderEditor(in: panel)
        panel.setContentSize(Self.editorSize)
        editorPanel = panel
        return panel
    }

    private func preparedPrompterPanel() -> NSPanel {
        if let prompterPanel { return prompterPanel }
        let panel = makePrompterPanel()
        renderPrompter(in: panel)
        panel.setContentSize(Self.prompterSize)
        prompterPanel = panel
        return panel
    }

    private func renderEditor(in panel: NSPanel) {
        panel.setSwiftUIContent(
            TeleprompterEditorView(
                model: model,
                onStart: { [weak self] in self?.start() },
                onOpenCameraStudio: { [weak self] in self?.onOpenCameraStudio?() },
                onOpenDocument: { [weak self] in self?.openDocument() },
                onSaveDocument: { [weak self] in self?.saveDocument() },
                onClose: { [weak self, weak panel] in
                    panel?.orderOut(nil)
                    self?.onStateChanged?()
                }
            )
        )
    }

    private func renderPrompter(in panel: NSPanel) {
        panel.contentViewController = NSHostingController(
            rootView: TeleprompterOverlayView(
                model: model,
                speechRecognizer: model.speechRecognizer,
                onEdit: { [weak self] in self?.showEditor() },
                onClose: { [weak self] in self?.stop() },
                onReachedEnd: { [weak self] in self?.didReachEnd() }
            )
            .frame(minWidth: TeleprompterConfiguration.windowWidthRange.lowerBound,
                   minHeight: TeleprompterConfiguration.windowHeightRange.lowerBound)
        )
    }

    private func placePrompter(_ panel: NSPanel, on screen: NSScreen?) {
        guard let screen else { return }
        let visibleFrame = screen.visibleFrame
        let size = panel.frame.size
        let proposedX = visibleFrame.midX - size.width / 2
        let proposedY = model.windowMode == .notch
            ? visibleFrame.maxY - size.height - 8
            : visibleFrame.midY - size.height / 2
        panel.setFrameOrigin(NSPoint(
            x: min(max(proposedX, visibleFrame.minX + 8), visibleFrame.maxX - size.width - 8),
            y: min(max(proposedY, visibleFrame.minY + 8), visibleFrame.maxY - size.height - 8)
        ))
    }

    private func placeEditor(_ panel: NSPanel, on screen: NSScreen?) {
        panel.place(Self.editorSizing, on: screen)
    }

    private func didReachEnd() {
        guard model.hasNextPage, model.autoAdvancePages else {
            finishPresentation()
            return
        }
        pageAdvanceTask?.cancel()
        pageAdvanceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let countdown = max(0, model.pageCountdownSeconds)
            if countdown > 0 {
                for remaining in stride(from: countdown, through: 1, by: -1) {
                    guard !Task.isCancelled else { return }
                    model.setPageCountdown(remaining)
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            guard !Task.isCancelled, model.advanceToNextPage(), model.hasScript else {
                model.setPageCountdown(nil)
                finishPresentation()
                return
            }
            model.setPageCountdown(nil)
            model.restart()
            model.startSpeechIfNeeded()
            onStateChanged?()
        }
    }

    private func finishPresentation() {
        pageAdvanceTask?.cancel()
        pageAdvanceTask = nil
        model.setPageCountdown(nil)
        model.isRunning = false
        model.stopSpeech()
        model.isFinished = true
        onStateChanged?()
    }
}

private final class TeleprompterOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private extension NSScreen {
    var teleprompterDisplayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

struct TeleprompterEditorView: View {
    @ObservedObject var model: TeleprompterModel
    @State private var availableMics: [TeleprompterAudioInputDevice] = []
    @State private var showsShortcuts = false
    let onStart: () -> Void
    let onOpenCameraStudio: () -> Void
    let onOpenDocument: () -> Void
    let onSaveDocument: () -> Void
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 1_060

            VStack(spacing: 12) {
                header

                HStack(spacing: 10) {
                    pageRail(compact: compact)
                        .frame(width: compact ? 108 : 116)
                    editorCanvas
                    settingsInspector
                        .frame(width: compact ? 292 : 326)
                }

                commandBar(compact: compact)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .background(AppWindowDragArea())
        .background(AppDetailGlassBackground(accent: .clear))
        .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
        .ignoresSafeArea()
        .onAppear {
            availableMics = TeleprompterAudioInputDevice.allInputDevices()
            model.detectLanguageIfNeeded()
        }
        .onChange(of: model.script) { _, _ in model.detectLanguageIfNeeded() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 24, weight: .bold))
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L10n.tr("Teleprompter"))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text(verbatim: L10n.tr("Okuyacağın metni yaz veya buraya yapıştır."))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.48))
            }

            Spacer()

            HStack(spacing: 5) {
                Text(model.documentName)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .padding(.trailing, 8)

            glassIconButton(L10n.tr("folder"), help: L10n.tr("Dosya aç"), action: onOpenDocument)
            glassIconButton(L10n.tr("square.and.arrow.down"), help: L10n.tr("Dosyayı kaydet"), action: onSaveDocument)

            Menu {
                Button(L10n.tr("Sayfa ekle"), systemImage: "plus", action: model.addPage)
                Button(L10n.tr("Sayfayı sil"), systemImage: "trash", action: model.deleteCurrentPage)
                    .disabled(model.pages.count == 1 && model.script.isEmpty)
                Divider()
                Button(L10n.tr("Teleprompter'ı kapat"), systemImage: "xmark", action: onClose)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34)
                    .teleprompterGlassSurface(cornerRadius: 11, fillOpacity: 0.09)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 34)
            .appInteractiveHover(scale: 1.02, cornerRadius: 11)

            glassIconButton(L10n.tr("xmark"), help: L10n.tr("Teleprompter'ı kapat"), action: onClose)
        }
        .frame(height: 46)
    }

    private func pageRail(compact: Bool) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(verbatim: L10n.tr("Sayfalar"))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                Spacer()
                Button(action: model.addPage) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .appInteractiveHover(scale: 1.04, cornerRadius: 8)
                .help(L10n.tr("Sayfa ekle"))
            }

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(Array(model.pages.indices), id: \.self) { index in
                        pageThumbnail(index: index, compact: compact)
                    }
                }
            }
            .scrollIndicators(.hidden)

            Button(action: model.deleteCurrentPage) {
                Label(L10n.tr("Sil"), systemImage: "trash")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.58))
            .disabled(model.pages.count == 1 && model.script.isEmpty)
            .appInteractiveHover(scale: 1.01, cornerRadius: 9)
        }
        .padding(10)
        .teleprompterGlassSurface(cornerRadius: 14, fillOpacity: 0.055)
    }

    private func pageThumbnail(index: Int, compact: Bool) -> some View {
        let isSelected = index == model.currentPageIndex
        return Button {
            model.selectPage(index)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(index + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
                Text(model.pages[index].isEmpty ? L10n.tr("Boş sayfa") : model.pages[index])
                    .font(.system(size: compact ? 7.5 : 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(model.pages[index].isEmpty ? 0.28 : 0.54))
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: compact ? 62 : 72, alignment: .topLeading)
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(isSelected ? 0.07 : 0.025))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? Color.blue.opacity(0.95) : Color.white.opacity(0.13), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.012, cornerRadius: 9)
    }

    private var editorCanvas: some View {
        VStack(spacing: 0) {
            TextEditor(text: $model.script)
                .font(.system(size: editorFontSize, weight: .regular, design: .rounded))
                .lineSpacing(editorFontSize * 0.22)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 42)
                .padding(.vertical, 34)
                .overlay(alignment: .topLeading) {
                    if model.script.isEmpty {
                        Text(verbatim: L10n.tr("Okuyacağın metni yaz veya buraya yapıştır…"))
                            .font(.system(size: editorFontSize, weight: .regular, design: .rounded))
                            .foregroundStyle(.white.opacity(0.20))
                            .padding(.horizontal, 48)
                            .padding(.vertical, 40)
                            .allowsHitTesting(false)
                    }
                }

            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 10) {
                Button {
                    model.selectPage(model.currentPageIndex - 1)
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 26, height: 26)
                }
                .disabled(model.currentPageIndex == 0)

                Text(verbatim: L10n.tr("Sayfa \(model.currentPageIndex + 1) / \(model.pages.count)"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()

                Button {
                    model.selectPage(model.currentPageIndex + 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 26, height: 26)
                }
                .disabled(!model.hasNextPage)

                Spacer()

                Button(L10n.tr("Sayfa ekle"), systemImage: "plus", action: model.addPage)
                Button(L10n.tr("Sayfayı sil"), systemImage: "trash", action: model.deleteCurrentPage)
                    .disabled(model.pages.count == 1 && model.script.isEmpty)
            }
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.72))
            .padding(.horizontal, 14)
            .frame(height: 42)
        }
        .teleprompterGlassSurface(cornerRadius: 14, fillOpacity: 0.025)
    }

    private var settingsInspector: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 8) {
                    modeSection
                    appearanceSection
                    screenAndSoundSection
                    automationSection
                }
            }
            .scrollIndicators(.hidden)

            Button(action: resetSettings) {
                Label(L10n.tr("Ayarları sıfırla"), systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .teleprompterGlassSurface(cornerRadius: 9, fillOpacity: 0.055)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.008, cornerRadius: 9)
        }
        .padding(10)
        .teleprompterGlassSurface(cornerRadius: 14, fillOpacity: 0.06)
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: L10n.tr("Çalışma modu"))
                .font(.system(size: 13, weight: .bold, design: .rounded))
            Picker(L10n.tr("Çalışma modu"), selection: $model.playbackMode) {
                ForEach(TeleprompterPlaybackMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            .labelsHidden()
            Text(modeDescription)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(2)
        }
        .padding(.bottom, 2)
    }

    private var appearanceSection: some View {
        inspectorGroup(L10n.tr("Görünüm")) {
            settingRowPicker(L10n.tr("Pencere"), selection: $model.windowMode) {
                ForEach(TeleprompterWindowMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            settingRowPicker(L10n.tr("Yazı tipi"), selection: $model.fontFamily) {
                ForEach(TeleprompterFontFamily.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            settingRowPicker(L10n.tr("Vurgu rengi"), selection: $model.textColor) {
                ForEach(TeleprompterTextColor.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
    }

    private var screenAndSoundSection: some View {
        inspectorGroup(L10n.tr("Ekran ve Ses")) {
            settingRowPicker(L10n.tr("Ekran"), selection: $model.selectedDisplayID) {
                Text(verbatim: L10n.tr("Otomatik")).tag(UInt32(0))
                ForEach(NSScreen.screens, id: \.teleprompterDisplayID) { screen in
                    Text(screen.localizedName).tag(screen.teleprompterDisplayID)
                }
            }
            settingRowPicker(L10n.tr("Harici ekran"), selection: $model.externalDisplayMode) {
                ForEach(TeleprompterExternalDisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if model.externalDisplayMode != .off {
                settingRowPicker(L10n.tr("Ekran seçimi"), selection: $model.externalDisplayID) {
                    Text(verbatim: L10n.tr("Otomatik")).tag(UInt32(0))
                    ForEach(NSScreen.screens, id: \.teleprompterDisplayID) { screen in
                        Text(screen.localizedName).tag(screen.teleprompterDisplayID)
                    }
                }
            }
            if model.playbackMode.requiresMicrophone {
                settingRowPicker(L10n.tr("Mikrofon"), selection: $model.selectedMicUID) {
                    Text(verbatim: L10n.tr("Sistem varsayılanı")).tag("")
                    ForEach(availableMics) { mic in Text(mic.name).tag(mic.uid) }
                }
            }
            settingSlider(
                title: L10n.tr("Pencere genişliği"),
                value: $model.windowWidth,
                range: TeleprompterConfiguration.windowWidthRange,
                valueText: "\(Int(model.windowWidth)) px"
            )
            settingSlider(
                title: L10n.tr("Pencere yüksekliği"),
                value: $model.windowHeight,
                range: TeleprompterConfiguration.windowHeightRange,
                valueText: "\(Int(model.windowHeight)) px"
            )
            toggleRow(L10n.tr("Ekran paylaşımında gizle"), isOn: $model.hideFromScreenShare)
            toggleRow(L10n.tr("Dili otomatik algıla"), isOn: $model.autoDetectLanguage)
            if model.playbackMode.requiresMicrophone {
                toggleRow(L10n.tr("Mikrofonu sessize al"), isOn: $model.isMuted)
            }
            Toggle(L10n.tr("Başlatınca kamera kaydı al"), isOn: $model.autoStartCameraRecording)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .help(L10n.tr("Teleprompter başladığında Kamera Stüdyosu'nu açar ve kaydı otomatik başlatır"))
        }
    }

    private var automationSection: some View {
        inspectorGroup(L10n.tr("Otomasyon")) {
            settingSlider(
                title: L10n.tr("Kaydırma hızı"),
                value: $model.speed,
                range: TeleprompterConfiguration.speedRange,
                valueText: L10n.tr("\(Int(model.speed)) px/sn")
            )
            settingSlider(
                title: L10n.tr("Yazı boyutu"),
                value: $model.fontSize,
                range: TeleprompterConfiguration.fontSizeRange,
                valueText: "\(Int(model.fontSize)) pt"
            )
            settingSlider(
                title: L10n.tr("Arka plan"),
                value: $model.opacity,
                range: TeleprompterConfiguration.opacityRange,
                valueText: L10n.tr("%\(Int(model.opacity * 100))")
            )
            toggleRow(L10n.tr("Sayfaları otomatik geçir"), isOn: $model.autoAdvancePages)
            if model.autoAdvancePages {
                HStack(spacing: 8) {
                    settingRowPicker(L10n.tr("Geçiş"), selection: $model.pageTransition) {
                        ForEach(TeleprompterPageTransition.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    settingRowPicker(L10n.tr("Geri sayım"), selection: $model.pageCountdownSeconds) {
                        Text(verbatim: L10n.tr("Yok")).tag(0)
                        Text(verbatim: L10n.tr("3 sn")).tag(3)
                        Text(verbatim: L10n.tr("5 sn")).tag(5)
                        Text(verbatim: L10n.tr("10 sn")).tag(10)
                    }
                }
            }
            if let detectedLanguageName = model.detectedLanguageName {
                Label(L10n.tr("Algılanan dil: \(detectedLanguageName)"), systemImage: "character.bubble.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.green.opacity(0.88))
            }
        }
    }

    private func commandBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                showsShortcuts.toggle()
            } label: {
                Label(compact ? L10n.tr("Kısayol") : L10n.tr("Kısayollar"), systemImage: "keyboard")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .teleprompterGlassSurface(cornerRadius: 12, fillOpacity: 0.08)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 12)
            .popover(isPresented: $showsShortcuts) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: L10n.tr("Global kısayollar"))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                    Text(verbatim: L10n.tr("⌘⇧Boşluk  Oynat / durdur"))
                    Text(verbatim: L10n.tr("⌘⇧←  Başa dön"))
                    Text(verbatim: L10n.tr("⌘⇧↑ / ↓  Hızı değiştir"))
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(16)
            }

            Button(action: onOpenCameraStudio) {
                Label(compact ? L10n.tr("Kamera") : L10n.tr("Kamera Stüdyosu"), systemImage: "camera.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .teleprompterGlassSurface(cornerRadius: 12, fillOpacity: 0.08)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 12)
            .help(L10n.tr("Dahili veya harici kamerayla video kaydı aç"))

            Spacer()

            Text(verbatim: L10n.tr("Metin ve ayarlar otomatik kaydedilir."))
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.32))
                .lineLimit(1)

            Spacer()

            Button(action: onStart) {
                Label(L10n.tr("Önizleme"), systemImage: "play.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 15)
                    .frame(height: 38)
                    .teleprompterGlassSurface(cornerRadius: 12, fillOpacity: 0.08)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 12)
            .disabled(!model.hasScript)

            Button(action: onStart) {
                Label(L10n.tr("Teleprompter'ı Başlat"), systemImage: "play.fill")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .padding(.horizontal, 20)
                    .frame(height: 42)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.16, green: 0.52, blue: 1), Color(red: 0.04, green: 0.38, blue: 0.94)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                    )
                    .shadow(color: Color.blue.opacity(0.28), radius: 14, y: 5)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 13)
            .disabled(!model.hasScript)
            .opacity(model.hasScript ? 1 : 0.42)
            .keyboardShortcut(.return, modifiers: [.command])
        }
        .padding(.horizontal, 14)
        .frame(width: 900, height: 62)
        .teleprompterGlassSurface(cornerRadius: 19, fillOpacity: 0.085)
    }

    private func glassIconButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 34, height: 34)
                .teleprompterGlassSurface(cornerRadius: 11, fillOpacity: 0.09)
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.02, cornerRadius: 11)
        .help(help)
    }

    private func inspectorGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
            content()
        }
        .padding(10)
        .teleprompterGlassSurface(cornerRadius: 10, fillOpacity: 0.045)
    }

    private func settingSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        valueText: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(valueText).monospacedDigit().foregroundStyle(.white.opacity(0.5))
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            Slider(value: value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
                .controlSize(.mini)
        }
        .frame(maxWidth: .infinity)
    }

    private func settingRowPicker<Selection: Hashable, Content: View>(
        _ title: String,
        selection: Binding<Selection>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
            Spacer(minLength: 2)
            Picker(title, selection: selection, content: content)
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 158, alignment: .trailing)
        }
        .frame(maxWidth: .infinity)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.checkbox)
            .font(.system(size: 11, weight: .medium, design: .rounded))
    }

    private var editorFontSize: CGFloat {
        CGFloat(max(27, min(model.fontSize * 1.45, 48)))
    }

    private func resetSettings() {
        model.speed = TeleprompterConfiguration.defaultSpeed
        model.fontSize = TeleprompterConfiguration.defaultFontSize
        model.opacity = TeleprompterConfiguration.defaultOpacity
        model.playbackMode = .classic
        model.windowMode = .notch
        model.fontFamily = .sans
        model.textColor = .yellow
        model.selectedDisplayID = 0
        model.externalDisplayMode = .off
        model.externalDisplayID = 0
        model.autoStartCameraRecording = false
        model.selectedMicUID = ""
        model.windowWidth = TeleprompterConfiguration.defaultWindowWidth
        model.windowHeight = TeleprompterConfiguration.defaultWindowHeight
        model.hideFromScreenShare = false
        model.autoDetectLanguage = true
        model.isMuted = false
        model.autoAdvancePages = true
        model.pageTransition = .smooth
        model.pageCountdownSeconds = 3
    }

    private var modeDescription: String {
        switch model.playbackMode {
        case .wordTracking:
            L10n.tr("Söylediğin kelimeleri dinler, okunan bölümü renklendirir.")
        case .classic:
            L10n.tr("Mikrofon kullanmadan seçtiğin hızda otomatik kaydırır.")
        case .voiceActivated:
            L10n.tr("Konuşurken kaydırır, sustuğunda otomatik duraklar.")
        }
    }
}

private extension View {
    func teleprompterGlassSurface(
        cornerRadius: CGFloat,
        fillOpacity: Double
    ) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(red: 0.028, green: 0.043, blue: 0.058).opacity(0.84))
                .background(
                    GlassBackdropView(role: .thin)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.white.opacity(fillOpacity))
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.20), Color.white.opacity(0.055)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
        }
        .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
    }
}

private struct TeleprompterOverlayView: View {
    @ObservedObject var model: TeleprompterModel
    @ObservedObject var speechRecognizer: TeleprompterSpeechRecognizer
    let onEdit: () -> Void
    let onClose: () -> Void
    let onReachedEnd: () -> Void

    private var trackingText: String {
        SpeechTextAlignment.trackingText(from: model.script)
    }

    var body: some View {
        VStack(spacing: 0) {
            TeleprompterScrollingTextView(
                text: trackingText,
                fontSize: model.fontSize,
                speed: model.speed,
                isRunning: model.isRunning,
                restartToken: model.restartToken,
                playbackMode: model.playbackMode,
                fontFamily: model.fontFamily,
                textColor: model.textColor,
                recognizedCharCount: speechRecognizer.recognizedCharCount,
                isSpeaking: speechRecognizer.isSpeaking,
                onJumpTo: { speechRecognizer.jumpTo(charOffset: $0) },
                onProgress: { model.updateReadingProgress($0) },
                onReachedEnd: onReachedEnd
            )
            .id(model.currentPageIndex)
            .transition(model.pageTransition == .smooth ? .opacity : .identity)
            .animation(.easeInOut(duration: 0.35), value: model.currentPageIndex)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .overlay {
                if let remaining = model.pageCountdownRemaining {
                    VStack(spacing: 6) {
                        Text(verbatim: L10n.tr("Sonraki sayfa"))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Text("\(remaining)")
                            .font(.system(size: 52, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                    }
                    .padding(24)
                    .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 20))
                }
            }

            HStack(spacing: 10) {
                Button {
                    if model.isFinished {
                        model.restart()
                        model.startSpeechIfNeeded()
                    } else {
                        model.isRunning.toggle()
                        if model.isRunning {
                            if model.playbackMode.requiresMicrophone {
                                speechRecognizer.resume()
                            }
                        } else {
                            speechRecognizer.stop()
                        }
                    }
                } label: {
                    Label(playbackButtonTitle, systemImage: model.isRunning ? "pause.fill" : "play.fill")
                        .padding(.horizontal, 10)
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                }
                .keyboardShortcut(.space, modifiers: [])
                .fixedSize(horizontal: true, vertical: false)
                .help(model.isRunning ? L10n.tr("Kaydırmayı duraklat") : L10n.tr("Kaydırmayı sürdür"))
                Button {
                    model.restart()
                    model.startSpeechIfNeeded()
                } label: {
                    Label(L10n.tr("Başa dön"), systemImage: "backward.end.fill")
                        .padding(.horizontal, 10)
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                }
                .fixedSize(horizontal: true, vertical: false)
                .help(L10n.tr("Metni baştan oynat"))
                Spacer(minLength: 4)
                Button {
                    model.isMuted.toggle()
                    if model.isMuted {
                        speechRecognizer.stop()
                    } else if model.isRunning {
                        model.startSpeechIfNeeded()
                    }
                } label: {
                    Image(systemName: model.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(
                            model.playbackMode.requiresMicrophone
                                ? (speechRecognizer.isListening ? Color.green : Color.white)
                                : Color.white.opacity(0.45)
                        )
                        .frame(width: 36, height: 36)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(0.10))
                                .overlay(
                                    Circle().stroke(Color.white.opacity(0.20), lineWidth: 1)
                                )
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .layoutPriority(10)
                .disabled(!model.playbackMode.requiresMicrophone)
                .accessibilityLabel(microphoneAccessibilityLabel)
                .help(microphoneHelp)
                if model.playbackMode.requiresMicrophone {
                    HStack(spacing: 2) {
                        ForEach(Array(speechRecognizer.audioLevels.suffix(6).enumerated()), id: \.offset) { _, level in
                            Capsule()
                                .fill(speechRecognizer.isListening ? Color.green : Color.white.opacity(0.3))
                                .frame(width: 3, height: max(4, level * 24))
                        }
                    }
                    .frame(height: 26)
                    .layoutPriority(2)
                    .accessibilityLabel(speechRecognizer.isListening ? L10n.tr("Mikrofon dinliyor") : L10n.tr("Mikrofon kapalı"))
                }
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(readingStatus(at: context.date))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .monospacedDigit()
                }
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .fixedSize()
                .accessibilityLabel(L10n.tr("Metni düzenle"))
                .help(L10n.tr("Metni ve ayarları düzenle"))
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .fixedSize()
                .accessibilityLabel(L10n.tr("Teleprompter'ı kapat"))
                .help(L10n.tr("Teleprompter'ı kapat"))
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 54)
        }
        .foregroundStyle(.white.opacity(0.80))
        .background {
            ZStack {
                AppGlassMaterialView()
                Color.black.opacity(model.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .onExitCommand(perform: onClose)
        .onChange(of: speechRecognizer.recognizedCharCount) { _, count in
            guard model.playbackMode == .wordTracking else { return }
            let total = trackingText.count
            if total > 0, count >= total {
                onReachedEnd()
            }
        }
    }

    private var playbackButtonTitle: String {
        if model.isRunning { return L10n.tr("Duraklat") }
        if model.isFinished { return L10n.tr("Yeniden başlat") }
        return L10n.tr("Devam")
    }

    private var microphoneAccessibilityLabel: String {
        guard model.playbackMode.requiresMicrophone else { return L10n.tr("Bu mod mikrofon kullanmıyor") }
        return model.isMuted ? L10n.tr("Mikrofonu aç") : L10n.tr("Mikrofonu sessize al")
    }

    private var microphoneHelp: String {
        guard model.playbackMode.requiresMicrophone else { return L10n.tr("Klasik mod mikrofon kullanmaz") }
        return model.isMuted ? L10n.tr("Mikrofonu aç") : L10n.tr("Mikrofonu sessize al")
    }

    private func readingStatus(at date: Date) -> String {
        let progress = model.playbackMode == .wordTracking && !trackingText.isEmpty
            ? min(1, Double(speechRecognizer.recognizedCharCount) / Double(trackingText.count))
            : model.readingProgress
        let totalWords = trackingText.split(whereSeparator: \.isWhitespace).count
        let readWords = Int(Double(totalWords) * progress)
        let elapsed = max(1, date.timeIntervalSince(model.sessionStartedAt ?? date))
        let wordsPerMinute = Int(Double(readWords) / elapsed * 60)
        let remainingSeconds = wordsPerMinute > 0
            ? Int(Double(max(0, totalWords - readWords)) / Double(wordsPerMinute) * 60)
            : 0
        let eta = remainingSeconds > 0 ? " · ~\(remainingSeconds / 60):\(String(format: "%02d", remainingSeconds % 60))" : ""
        return L10n.tr("%\(Int(progress * 100)) · \(wordsPerMinute) k/d\(eta)")
    }
}

private struct TeleprompterExternalDisplayView: View {
    @ObservedObject var model: TeleprompterModel
    @ObservedObject var speechRecognizer: TeleprompterSpeechRecognizer

    var body: some View {
        TeleprompterScrollingTextView(
            text: SpeechTextAlignment.trackingText(from: model.script),
            fontSize: max(model.fontSize, 30),
            speed: model.speed,
            isRunning: model.isRunning,
            restartToken: model.restartToken,
            playbackMode: model.playbackMode,
            fontFamily: model.fontFamily,
            textColor: model.textColor,
            recognizedCharCount: speechRecognizer.recognizedCharCount,
            isSpeaking: speechRecognizer.isSpeaking,
            onJumpTo: { speechRecognizer.jumpTo(charOffset: $0) },
            onProgress: { _ in },
            onReachedEnd: {}
        )
        .scaleEffect(
            x: model.externalDisplayMode.horizontalScale,
            y: model.externalDisplayMode.verticalScale
        )
        .padding(.horizontal, 60)
        .padding(.vertical, 40)
        .foregroundStyle(.white)
        .background(Color.black)
        .ignoresSafeArea()
    }
}

private struct TeleprompterScrollingTextView: NSViewRepresentable {
    let text: String
    let fontSize: Double
    let speed: Double
    let isRunning: Bool
    let restartToken: Int
    let playbackMode: TeleprompterPlaybackMode
    let fontFamily: TeleprompterFontFamily
    let textColor: TeleprompterTextColor
    let recognizedCharCount: Int
    let isSpeaking: Bool
    let onJumpTo: (Int) -> Void
    let onProgress: (Double) -> Void
    let onReachedEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> TeleprompterLayoutScrollView {
        let scrollView = TeleprompterLayoutScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none

        let textView = TeleprompterClickableTextView()
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isRichText = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainerInset = NSSize(width: 2, height: 56)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        scrollView.documentView = textView
        context.coordinator.attach(scrollView: scrollView, textView: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: TeleprompterLayoutScrollView, context: Context) {
        context.coordinator.update(
            text: text,
            fontSize: fontSize,
            speed: speed,
            isRunning: isRunning,
            restartToken: restartToken,
            playbackMode: playbackMode,
            fontFamily: fontFamily,
            textColor: textColor,
            recognizedCharCount: recognizedCharCount,
            isSpeaking: isSpeaking,
            onJumpTo: onJumpTo,
            onProgress: onProgress,
            onReachedEnd: onReachedEnd
        )
    }

    static func dismantleNSView(_ nsView: TeleprompterLayoutScrollView, coordinator: Coordinator) {
        coordinator.shutdown()
    }

    @MainActor
    final class Coordinator {
        private weak var scrollView: TeleprompterLayoutScrollView?
        private weak var textView: TeleprompterClickableTextView?
        private var timer: Timer?
        private var speed = TeleprompterConfiguration.defaultSpeed
        private var previousText = ""
        private var previousFontSize: Double = 0
        private var previousRestartToken = -1
        private var playbackMode: TeleprompterPlaybackMode = .classic
        private var fontFamily: TeleprompterFontFamily = .sans
        private var textColor: TeleprompterTextColor = .yellow
        private var recognizedCharCount = 0
        private var renderedRecognizedCharCount = 0
        private var scrollState = TeleprompterScrollState()
        private var lastTickTime: TimeInterval?
        private var didSignalEnd = false
        private var onReachedEnd: () -> Void = {}
        private var onProgress: (Double) -> Void = { _ in }
        private var isLayingOutText = false
        private var isLayoutReady = false
        private var lastRecognitionProgressAt: TimeInterval?
        private var smoothedRecognitionInterval: TimeInterval = 0.16
        private var wordTrackingTargetOffset: Double = 0

        func attach(scrollView: TeleprompterLayoutScrollView, textView: TeleprompterClickableTextView) {
            self.scrollView = scrollView
            self.textView = textView
            scrollView.onContentSizeChanged = { [weak self] in
                self?.layoutText(preservingVisibleOffset: true)
            }
            scrollView.onManualScroll = { [weak self] in
                self?.synchronizeToVisibleScrollPosition()
            }
        }

        func update(
            text: String,
            fontSize: Double,
            speed: Double,
            isRunning: Bool,
            restartToken: Int,
            playbackMode: TeleprompterPlaybackMode,
            fontFamily: TeleprompterFontFamily,
            textColor: TeleprompterTextColor,
            recognizedCharCount: Int,
            isSpeaking: Bool,
            onJumpTo: @escaping (Int) -> Void,
            onProgress: @escaping (Double) -> Void,
            onReachedEnd: @escaping () -> Void
        ) {
            self.speed = TeleprompterConfiguration.sanitizedSpeed(speed)
            self.onReachedEnd = onReachedEnd
            self.onProgress = onProgress
            textView?.onCharacterClicked = onJumpTo
            let previousRecognizedCharCount = self.recognizedCharCount
            let recognitionProgressChanged = previousRecognizedCharCount != recognizedCharCount
            let needsFullTextUpdate = text != previousText
                || fontSize != previousFontSize
                || self.playbackMode != playbackMode
                || self.fontFamily != fontFamily
                || self.textColor != textColor
            self.playbackMode = playbackMode
            self.fontFamily = fontFamily
            self.textColor = textColor
            self.recognizedCharCount = recognizedCharCount
            if recognitionProgressChanged {
                updateRecognitionCadence()
            }
            if needsFullTextUpdate {
                previousText = text
                previousFontSize = fontSize
                updateText(text, fontSize: fontSize, recognizedCharCount: recognizedCharCount)
            } else if recognitionProgressChanged {
                updateHighlight(in: text, recognizedCharCount: recognizedCharCount)
            }
            if restartToken != previousRestartToken {
                previousRestartToken = restartToken
                scrollToTop()
            }
            let shouldUseTimer = playbackMode == .classic
                || (playbackMode == .voiceActivated && isSpeaking)
            if playbackMode == .wordTracking {
                if needsFullTextUpdate || recognitionProgressChanged {
                    updateWordTrackingTarget()
                }
                if isRunning {
                    startTimer()
                } else {
                    stopTimer()
                }
            } else if isRunning && shouldUseTimer {
                startTimer()
            } else {
                stopTimer()
            }
        }

        private func updateText(_ text: String, fontSize: Double, recognizedCharCount: Int) {
            guard let textView else { return }
            isLayoutReady = false
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = max(5, fontSize * 0.28)
            paragraph.alignment = .center
            let attributed = NSMutableAttributedString(
                string: text,
                attributes: [
                    .font: resolvedFont(size: fontSize),
                    .foregroundColor: playbackMode == .wordTracking
                        ? NSColor.white.withAlphaComponent(0.34)
                        : NSColor.white,
                    .paragraphStyle: paragraph
                ]
            )
            if playbackMode == .wordTracking, !text.isEmpty {
                let safeCount = SpeechTextAlignment.utf16Offset(
                    in: text,
                    characterOffset: recognizedCharCount
                )
                if safeCount > 0 {
                    attributed.addAttribute(
                        .foregroundColor,
                        value: resolvedTextColor,
                        range: NSRange(location: 0, length: safeCount)
                    )
                }
            }
            textView.textStorage?.setAttributedString(attributed)
            renderedRecognizedCharCount = recognizedCharCount
            layoutText(preservingVisibleOffset: false)
        }

        /// A recognition update only changes colors. Replacing and laying out
        /// the entire attributed script for every partial speech result made
        /// long scripts visibly trail the speaker. Updating the changed color
        /// range keeps layout cached and lets the UI consume results promptly.
        private func updateHighlight(in text: String, recognizedCharCount: Int) {
            guard playbackMode == .wordTracking,
                  let textStorage = textView?.textStorage,
                  !text.isEmpty else {
                renderedRecognizedCharCount = recognizedCharCount
                return
            }

            let oldOffset = SpeechTextAlignment.utf16Offset(
                in: text,
                characterOffset: renderedRecognizedCharCount
            )
            let newOffset = SpeechTextAlignment.utf16Offset(
                in: text,
                characterOffset: recognizedCharCount
            )
            guard oldOffset != newOffset else {
                renderedRecognizedCharCount = recognizedCharCount
                return
            }

            let changedRange = NSRange(
                location: min(oldOffset, newOffset),
                length: abs(newOffset - oldOffset)
            )
            let color = newOffset > oldOffset
                ? resolvedTextColor
                : NSColor.white.withAlphaComponent(0.34)
            textStorage.addAttribute(.foregroundColor, value: color, range: changedRange)
            renderedRecognizedCharCount = recognizedCharCount
        }

        private func resolvedFont(size: Double) -> NSFont {
            switch fontFamily {
            case .sans:
                NSFont.systemFont(ofSize: size, weight: .semibold)
            case .serif:
                if let descriptor = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif),
                   let font = NSFont(descriptor: descriptor, size: size) {
                    font
                } else {
                    NSFont.systemFont(ofSize: size, weight: .semibold)
                }
            case .mono:
                NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
            case .dyslexia:
                if let descriptor = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.rounded),
                   let font = NSFont(descriptor: descriptor, size: size) {
                    font
                } else {
                    NSFont.systemFont(ofSize: size, weight: .semibold)
                }
            }
        }

        private var resolvedTextColor: NSColor {
            switch textColor {
            case .white: .white
            case .yellow: .systemYellow
            case .green: .systemGreen
            case .blue: .systemBlue
            case .pink: .systemPink
            case .orange: .systemOrange
            }
        }

        private func updateWordTrackingTarget() {
            guard playbackMode == .wordTracking,
                  recognizedCharCount > 0,
                  let scrollView,
                  let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer,
                  let documentView = scrollView.documentView else { return }
            let utf16Progress = SpeechTextAlignment.utf16Offset(
                in: textView.string,
                characterOffset: recognizedCharCount
            )
            let characterIndex = min(utf16Progress - 1, max(0, textView.string.utf16.count - 1))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
            var rect = layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyphIndex, length: 1),
                in: textContainer
            )
            rect.origin.y += textView.textContainerInset.height

            // Keep the active line around the middle of the viewport instead
            // of waiting until it touches the bottom edge. This exposes the
            // upcoming text early and makes scrolling follow reading progress.
            let viewportHeight = scrollView.contentSize.height
            let activeLineAnchor = viewportHeight * 0.52
            let maximumY = max(0, documentView.frame.height - viewportHeight)
            let targetY = min(maximumY, max(0, rect.midY - activeLineAnchor))
            wordTrackingTargetOffset = Double(targetY)
        }

        private func updateRecognitionCadence() {
            let now = ProcessInfo.processInfo.systemUptime
            if let lastRecognitionProgressAt {
                let interval = min(0.6, max(0.05, now - lastRecognitionProgressAt))
                smoothedRecognitionInterval = smoothedRecognitionInterval * 0.7 + interval * 0.3
            }
            lastRecognitionProgressAt = now
        }

        private func startTimer() {
            guard timer == nil else { return }
            didSignalEnd = false
            lastTickTime = ProcessInfo.processInfo.systemUptime
            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.tick()
                }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func stopTimer() {
            timer?.invalidate()
            timer = nil
            lastTickTime = nil
        }

        func shutdown() {
            stopTimer()
            textView?.onCharacterClicked = nil
            scrollView?.onContentSizeChanged = nil
            scrollView?.onManualScroll = nil
        }

        private func scrollToTop() {
            guard let scrollView else { return }
            didSignalEnd = false
            scrollState.restart()
            lastRecognitionProgressAt = nil
            smoothedRecognitionInterval = 0.16
            wordTrackingTargetOffset = 0
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            lastTickTime = ProcessInfo.processInfo.systemUptime
        }

        private func tick() {
            guard isLayoutReady,
                  let scrollView,
                  let documentView = scrollView.documentView else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = min(max(0, now - (lastTickTime ?? now)), 0.25)
            lastTickTime = now
            let maximumY = max(0, Double(documentView.frame.height - scrollView.contentSize.height))
            if playbackMode == .wordTracking {
                tickWordTracking(
                    elapsedSeconds: elapsed,
                    maximumOffset: maximumY,
                    scrollView: scrollView
                )
                onProgress(maximumY > 0 ? targetProgress(maximumOffset: maximumY, scrollView: scrollView) : 1)
                return
            }
            let reachedEnd = scrollState.advance(
                elapsedSeconds: elapsed,
                pointsPerSecond: speed,
                maximumOffset: maximumY
            )
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollState.offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            onProgress(maximumY > 0 ? scrollState.offset / maximumY : 1)
            if reachedEnd {
                finishScrolling()
            }
        }

        private func targetProgress(maximumOffset: Double, scrollView: NSScrollView) -> Double {
            guard maximumOffset > 0 else { return 1 }
            return min(1, max(0, Double(scrollView.contentView.bounds.origin.y) / maximumOffset))
        }

        private func tickWordTracking(
            elapsedSeconds: TimeInterval,
            maximumOffset: Double,
            scrollView: NSScrollView
        ) {
            let currentOffset = Double(scrollView.contentView.bounds.origin.y)
            let targetOffset = min(maximumOffset, max(0, wordTrackingTargetOffset))
            let distance = targetOffset - currentOffset
            guard abs(distance) > 0.1 else {
                if currentOffset != targetOffset {
                    scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetOffset))
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                }
                return
            }

            // Move at 60 FPS like Classic mode. The response time follows the
            // cadence of recognized words: faster reading catches the target
            // more quickly, while slower reading stays calm and fluid.
            let responseTime = min(0.22, max(0.10, smoothedRecognitionInterval * 0.7))
            let progress = 1 - exp(-elapsedSeconds / responseTime)
            let nextOffset = currentOffset + distance * progress
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: nextOffset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        private func finishScrolling() {
            stopTimer()
            guard !didSignalEnd else { return }
            didSignalEnd = true
            onReachedEnd()
        }

        private func synchronizeToVisibleScrollPosition() {
            guard let scrollView, let documentView = scrollView.documentView else { return }
            let maximumY = max(0, Double(documentView.frame.height - scrollView.contentSize.height))
            scrollState.synchronize(
                to: Double(scrollView.contentView.bounds.origin.y),
                maximumOffset: maximumY
            )
            didSignalEnd = scrollState.offset >= maximumY && maximumY > 0
            if playbackMode == .wordTracking {
                wordTrackingTargetOffset = Double(scrollView.contentView.bounds.origin.y)
            }
            lastTickTime = ProcessInfo.processInfo.systemUptime
        }

        private func layoutText(preservingVisibleOffset: Bool) {
            guard !isLayingOutText,
                  let scrollView,
                  let textView,
                  let textContainer = textView.textContainer,
                  let layoutManager = textView.layoutManager else { return }

            let width = scrollView.contentSize.width
            guard width > 1 else { return }

            isLayingOutText = true
            defer { isLayingOutText = false }

            let previousOffset = preservingVisibleOffset
                ? scrollView.contentView.bounds.origin.y
                : 0
            textContainer.containerSize = NSSize(
                width: max(1, width - textView.textContainerInset.width * 2),
                height: CGFloat.greatestFiniteMagnitude
            )
            layoutManager.ensureLayout(for: textContainer)
            let usedHeight = ceil(layoutManager.usedRect(for: textContainer).height)
            let verticalInsets = textView.textContainerInset.height * 2
            let documentHeight = max(scrollView.contentSize.height, usedHeight + verticalInsets)
            textView.frame = NSRect(x: 0, y: 0, width: width, height: documentHeight)
            textView.autoresizingMask = [.width]

            let maximumY = max(0, Double(documentHeight - scrollView.contentSize.height))
            scrollState.synchronize(to: Double(previousOffset), maximumOffset: maximumY)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollState.offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            isLayoutReady = true
            if playbackMode == .wordTracking, recognizedCharCount > 0 {
                updateWordTrackingTarget()
            }
        }
    }
}

private final class TeleprompterClickableTextView: NSTextView {
    var onCharacterClicked: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let layoutManager, let textContainer, !string.isEmpty else {
            super.mouseDown(with: event)
            return
        }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyphIndex = layoutManager.glyphIndex(
            for: point,
            in: textContainer,
            fractionOfDistanceThroughGlyph: nil
        )
        guard glyphIndex < layoutManager.numberOfGlyphs else { return }
        let utf16Offset = layoutManager.characterIndexForGlyph(at: glyphIndex)
        let index = String.Index(utf16Offset: min(utf16Offset, string.utf16.count), in: string)
        onCharacterClicked?(string.distance(from: string.startIndex, to: index))
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .pointingHand)
    }
}

@MainActor
private final class TeleprompterLayoutScrollView: NSScrollView {
    var onContentSizeChanged: (() -> Void)?
    var onManualScroll: (() -> Void)?

    private var previousContentSize = NSSize.zero

    override func layout() {
        super.layout()
        let newSize = contentSize
        guard abs(newSize.width - previousContentSize.width) > 0.5
                || abs(newSize.height - previousContentSize.height) > 0.5 else {
            return
        }
        previousContentSize = newSize
        onContentSizeChanged?()
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        onManualScroll?()
    }
}
