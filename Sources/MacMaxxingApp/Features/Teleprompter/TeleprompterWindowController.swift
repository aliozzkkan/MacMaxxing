import AppKit
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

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

final class TeleprompterOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

extension NSScreen {
    var teleprompterDisplayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}
