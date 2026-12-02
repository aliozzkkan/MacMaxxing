import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func scheduleScreenshotRefresh() {
        guard !isTerminating, screenshotRetryTask == nil else { return }
        screenshotRetryTask = Task { [weak self] in
            await self?.refreshScreenshots()
            self?.screenshotRetryTask = nil
        }
    }

    func configureClipboardPolling() {
        // Capture runs inside the `clipboard.history` capability. The command palette holds it as
        // host feature "commandPalette" (acquireFamilyTwoHostHolds), so it keeps capturing after the
        // widget is removed.
        clipboardTimer?.invalidate()
        clipboardTimer = nil
    }

    func configureScreenshotShelf() {
        systemScreenshotThumbnailService.setReplacementEnabled(
            settings.screenshotShelfEnabled && settings.screenshotShelfReplacesSystemThumbnail
        )
        screenshotHistoryPoller.stop()
        screenshotShelfController.onDeleteFile = { [weak self] path in
            await self?.deleteScreenshot(path: path) ?? false
        }
        guard settings.screenshotShelfEnabled else {
            screenshotShelfController.configure(enabled: false, initialSnapshot: screenshots)
            return
        }
        screenshotHistoryPoller.start { [weak self] snapshot, isInitial in
            guard let self else { return }
            let previous = self.screenshots
            self.mergeScreenshots(snapshot, persistUnchanged: false)
            if previous != self.screenshots { self.render() }
            if isInitial {
                self.screenshotShelfController.configure(enabled: true, initialSnapshot: snapshot)
            } else {
                self.screenshotShelfController.ingest(snapshot)
            }
        }
    }

    /// The floating shelf and the system thumbnail replacement keep `screenshots.history` running
    /// while `screenshotShelfEnabled`, with or without a Screenshot Shelf widget.
    func syncScreenshotShelfHold() async {
        if settings.screenshotShelfEnabled {
            try? await widgetCapabilityRegistry.acquire(
                ScreenshotsHistoryCapability.name, forHostFeature: FamilyTwoCapabilities.screenshotShelfFeature
            )
        } else {
            await widgetCapabilityRegistry.release(
                ScreenshotsHistoryCapability.name, forHostFeature: FamilyTwoCapabilities.screenshotShelfFeature
            )
        }
    }

    func copyLatestClipboardItem() {
        if clipboardHistoryStore.copyFirstItem() {
            logStore.record("Son pano öğesi tekrar kopyalandı")
            render()
        } else {
            NSSound.beep()
            logStore.record("Pano boş: kopyalanacak öğe yok")
        }
    }

    func copyClipboardItem(id: String) -> Bool {
        guard clipboardHistoryStore.copyItem(id: id) else {
            NSSound.beep()
            logStore.record("Pano öğesi kopyalanamadı")
            return false
        }

        logStore.record("Pano geçmişinden öğe kopyalandı")
        scheduleClipboardPromotion(id: id, copiedAt: Date())
        return true
    }

    func scheduleClipboardPromotion(id: String, copiedAt: Date) {
        pendingClipboardPromotionTasks[id]?.cancel()
        pendingClipboardPromotionTasks[id] = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(7))
            } catch {
                return
            }

            guard let self else { return }
            pendingClipboardPromotionTasks[id] = nil
            guard !isTerminating else { return }
            guard clipboardHistoryStore.promoteItem(id: id, copiedAt: copiedAt) else {
                return
            }
            render()
        }
    }

    func deleteScreenshot(path: String) async -> Bool {
        guard pendingScreenshotDeletions.insert(path).inserted else { return false }
        defer { pendingScreenshotDeletions.remove(path) }
        let reservation: UUID
        do { reservation = try historyPersistenceCoordinator.reserveScreenshotDeletion(path: path) }
        catch { showScreenshotDeletionError(error, path: path); return false }
        defer { historyPersistenceCoordinator.cancelScreenshotDeletion(reservation) }
        do {
            do {
                try await ScreenshotHistoryActionService.moveToTrash(path: path, report: { self.logStore.record($0) })
            } catch {
                guard ScreenshotFolderAccess.isPermissionError(error) else { throw error }
                let alert = AppThemedAlert()
                alert.alertStyle = .warning
                alert.messageText = L10n.tr("Ekran görüntüsü taşınamadı")
                alert.informativeText = L10n.tr("macOS bu dosyanın taşınmasına izin vermedi. Dosyanın bulunduğu klasöre erişim vererek yeniden deneyebilirsiniz.")
                    + "\n\n" + (error as NSError).localizedDescription
                alert.addButton(withTitle: L10n.tr("Klasörü Seç ve Yeniden Dene"))
                alert.addButton(withTitle: L10n.tr("Finder'da Göster"))
                alert.addButton(withTitle: L10n.tr("Vazgeç"))
                let response = alert.runModal()
                if response == .alertSecondButtonReturn {
                    ScreenshotHistoryActionService.reveal(path: path)
                    return false
                }
                guard response == .alertFirstButtonReturn else { return false }
                let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
                guard try ScreenshotFolderAccess.requestAccess(to: folder) else { return false }
                // Retry once after the picker grants access. Never loop on failure.
                try await ScreenshotHistoryActionService.moveToTrash(path: path, report: { self.logStore.record($0) })
            }
        } catch {
            let cocoaError = error as NSError
            logStore.record(
                L10n.tr("Ekran görüntüsü Çöp Sepeti'ne taşınamadı: ")
                    + "\(cocoaError.domain) \(cocoaError.code) - \(cocoaError.localizedDescription)"
            )
            showScreenshotDeletionError(error, path: path)
            return false
        }

        if let item = screenshotHistoryState.items.first(where: { $0.path == path }) {
            screenshotHistoryState.delete(id: item.id)
        }
        screenshotHistoryState.discardScansStarted(before: ProcessInfo.processInfo.systemUptime)
        screenshots = screenshotHistoryState.snapshot()
        screenshotDeletionGeneration &+= 1
        if let revision = historyPersistenceCoordinator.commitScreenshotDeletion(reservation) {
            screenshotHistoryRevision = revision
        }
        if deferredScreenshotPersistence != nil { deferredScreenshotPersistence = screenshots }
        logStore.record("Ekran görüntüsü Çöp Sepeti'ne taşındı")
        render()
        return true
    }

    func showScreenshotDeletionError(_ error: Error, path: String) {
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("Ekran görüntüsü taşınamadı")
        // A write failure may concern Trash, a locked file, or another volume.
        // It is not evidence that Desktop privacy permission is disabled.
        alert.informativeText = (error as NSError).localizedDescription
        alert.addButton(withTitle: L10n.tr("Finder'da Göster"))
        alert.addButton(withTitle: L10n.tr("Tamam"))
        if alert.runModal() == .alertFirstButtonReturn {
            ScreenshotHistoryActionService.reveal(path: path)
        }
    }

    func refreshScreenshots() async {
        let deletionGeneration = screenshotDeletionGeneration
        let snapshot = await Task.detached(priority: .utility) { ScreenshotHistoryReader.read() }.value
        guard !Task.isCancelled, !isTerminating,
              screenshotDeletionGeneration == deletionGeneration else { return }
        mergeScreenshots(snapshot)
        render()
    }

    func reportHistoryIssue(_ issue: HistoryPersistenceStore.Issue) {
        historyIssueTask?.cancel()
        // Coalesce load + recovery notifications during startup into one alert.
        historyIssueTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let self, !self.isTerminating else { return }
            let alert = AppThemedAlert()
            alert.alertStyle = .warning
            let reveal: URL?
            switch issue {
            case .damaged(let url):
                alert.messageText = L10n.tr("Bazı geçmiş kayıtları okunamadı")
                alert.informativeText = L10n.tr("Okunabilen kayıtlar korunuyor. Özgün geçmiş dosyası silinmedi; yeni kayıt yazılırken kurtarma kopyası oluşturulacak.")
                reveal = url
            case .recovered(let url):
                alert.messageText = L10n.tr("Geçmiş için kurtarma kopyası oluşturuldu")
                alert.informativeText = L10n.tr("Okunabilen kayıtlar korundu. Bozuk özgün dosya, geri alınabilmesi için ayrı bir kopyada saklandı.")
                reveal = url
            case .failure(let description):
                alert.messageText = L10n.tr("Geçmiş kaydı tamamlanamadı")
                alert.informativeText = L10n.tr("Geçmiş dosyası okunamadı veya kaydedilemedi. Mevcut dosya korunuyor; bu oturumdaki yeni öğeler uygulama kapatılırsa kaybolabilir.")
                    + "\n\n" + description
                reveal = nil
            }
            if reveal != nil { alert.addButton(withTitle: L10n.tr("Finder'da Göster")) }
            alert.addButton(withTitle: L10n.tr("Tamam"))
            self.logStore.record(alert.messageText)
            if alert.runModal() == .alertFirstButtonReturn, let reveal {
                NSWorkspace.shared.activateFileViewerSelecting([reveal])
            }
        }
    }

    func loadPersistedScreenshots() {
        historyPersistenceCoordinator.observe { [weak self] update in
            Task { @MainActor [weak self] in
                guard let self, update.isLoaded else { return }
                if let deferred = self.deferredScreenshotPersistence {
                    if let revision = self.historyPersistenceCoordinator.submit(.mergeScreenshots(deferred)) {
                        self.screenshotHistoryRevision = revision
                        self.deferredScreenshotPersistence = nil
                    }
                    return
                }
                guard update.revision >= self.screenshotHistoryRevision else { return }
                self.screenshotHistoryRevision = update.revision
                self.screenshotHistoryState = ScreenshotHistoryState(items: update.data.screenshots,
                                                                     scanStatus: self.screenshots.scanStatus,
                                                                     scanStartedAtUptime: self.screenshots.scanStartedAtUptime)
                let next = self.screenshotHistoryState.snapshot()
                guard next != self.screenshots else { return }
                self.screenshots = next
                self.render()
            }
        }
    }

    func mergeScreenshots(_ snapshot: ScreenshotHistorySnapshot, persistUnchanged: Bool = true) {
        let previousItems = screenshotHistoryState.items
        let previousStatus = screenshots.scanStatus
        guard screenshotHistoryState.merge(snapshot) else { return }
        screenshots = screenshotHistoryState.snapshot()
        if previousStatus != screenshots.scanStatus { updateSettingsAuxiliaryState() }
        if snapshot.scanStatus.isReady, persistUnchanged || screenshotHistoryState.items != previousItems {
            let persistenceSnapshot = deferredScreenshotPersistence == nil ? snapshot : screenshots
            if let revision = historyPersistenceCoordinator.submit(.mergeScreenshots(persistenceSnapshot)) {
                screenshotHistoryRevision = revision
                deferredScreenshotPersistence = nil
            } else {
                deferredScreenshotPersistence = screenshots
            }
        }
    }
}
