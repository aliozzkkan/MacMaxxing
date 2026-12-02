import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func showMirror() {
        isPanelHovering = false
        notchPanelController.hide()
        if panelState.isPresented {
            panelState.toggle()
        }
        mirrorWindowController.showWindow(nil)
    }

    func showTeleprompter() {
        let targetScreen = notchPanelController.screen
        closePanel()
        let controller = preparedTeleprompterWindowController()
        controller.showEditor(on: targetScreen)
    }

    func preparedTeleprompterWindowController() -> TeleprompterWindowController {
        if let teleprompterWindowController {
            return teleprompterWindowController
        }

        let controller = TeleprompterWindowController()
        controller.onStateChanged = { [weak self] in
            self?.render()
            self?.teleprompterCapability?.notifyChanged()
        }
        controller.onOpenCameraStudio = { [weak self] in
            self?.showMirror()
        }
        controller.onStartCameraRecording = { [weak self] in
            guard let self else { return }
            self.showMirror()
            self.mirrorWindowController.startRecordingWhenReady()
        }
        teleprompterWindowController = controller
        return controller
    }

    func configureVideoDownloaderEvents() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(cancelVideoDownload),
            name: VideoDownloaderEvent.cancel,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(revealVideoDownload),
            name: VideoDownloaderEvent.reveal,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(startVideoDownloadFromClipboard),
            name: VideoDownloaderEvent.startFromClipboard,
            object: nil
        )
    }

    /// The package tile's "paste" menu entry: the capability starts from the clipboard with the
    /// format and quality set on the tile of the active page.
    @objc func startVideoDownloadFromClipboard() {
        let instance = WidgetInstanceID(
            pageID: settings.activeDashboardPageID,
            widget: .package(.videoDownloader)
        )
        let stored = settings.packageWidgetSettings[instance.storageKey] ?? [:]
        let options = VideoDownloadCapability.options(.object([
            "format": stored["videoFormat"] ?? .null,
            "maxHeight": stored["maximumVideoHeight"] ?? .null
        ]))
        do {
            try videoDownloadCapability?.startFromClipboard(format: options.format, maximumHeight: options.maximumHeight)
            logStore.record("Video indirme panodaki bağlantıdan başlatıldı")
        } catch {
            NSSound.beep()
        }
    }

    @objc func cancelVideoDownload() {
        videoDownloadService.cancel()
        logStore.record("Video indirme iptal edildi")
    }

    @objc func revealVideoDownload() {
        videoDownloadService.revealLastDownload()
    }

    /// Dropped `.mxwidget` files go to the widget installer; every other file keeps going to the shelf.
    func handleDroppedFiles(_ urls: [URL]) {
        let widgetFiles = urls.filter(WidgetFileInstaller.isWidgetFile)
        let others = urls.filter { !WidgetFileInstaller.isWidgetFile($0) }
        if !others.isEmpty { addToFileShelf(urls: others) }
        installWidgetFiles(widgetFiles)
    }

    /// Shows the Widget Library (it hosts the consent sheet) and queues the files one after another.
    func installWidgetFiles(_ urls: [URL]) {
        let files = urls.filter(WidgetFileInstaller.isWidgetFile)
        guard !files.isEmpty else { return }
        showWidgetLibrary()
        let installer = widgetFileInstaller
        Task { @MainActor in
            for file in files { await installer.prepare(fileURL: file) }
        }
    }

    /// Finder double-click or "Open With" on a `.mxwidget` file.
    func application(_ application: NSApplication, open urls: [URL]) {
        installWidgetFiles(urls)
    }

    /// Adds dropped files or pasted text to the normal file shelf (through the capability once it exists).
    func addToFileShelf(urls: [URL]) {
        if let files = familyTwoCapabilities?.files {
            files.hostAdd(urls: urls)
        } else {
            fileShelfStore.add(urls: urls)
            render()
        }
        IslandModel.shared.noteDroppedShelfFiles(urls)  // "Az önce eklendi" eylem şeridi
    }

    func addToFileShelf(text: String) {
        if let files = familyTwoCapabilities?.files {
            files.hostAdd(text: text)
        } else {
            fileShelfStore.add(text: text)
            render()
        }
    }
}
