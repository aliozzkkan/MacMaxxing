import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let notchPanelController = NotchPanelWindowController()
    let systemHUDService = SystemHUDService()
    let settingsWindowController = SettingsWindowController()
    let widgetLibraryWindowController = WidgetLibraryWindowController()
    var topBarHandleController: TopBarHandleController?
    var islandGestureMonitor: IslandGestureMonitor?
    var islandOutsideClickMonitor: PanelOutsideClickMonitor?
    var liveActivityWindowController: LiveActivityWindowController?
    let liveActivitySources = LiveActivitySources()
    let virtualNotch = VirtualNotchController()
    lazy var profiles = ProfilesRuntime(hooks: .init(
        flushPendingSettingsEdits: { [weak self] in self?.settingsWindowController.flushPendingEdits() },
        reloadAndApplySettings: { [weak self] in if let self { self.apply(settings: self.settingsStore.load()) } },
        islandHiddenChanged: { [weak self] in self?.islandHideRulesChanged() }
    ))
    var isLiveActivityShowing = false
    var isSystemHUDShowing = false
    var isDashboardOpen = false
    var persistentMediaPlayerController: PersistentMediaPlayerController?
    var nowPlayingSurfaces: NowPlayingSurfacesCoordinator?
    let fileShelfStore = FileShelfStore()
    let settingsStore = SettingsStore()
    lazy var launchAtLoginService = LaunchAtLoginService(initialValue: settings.launchAtLogin)
    let logStore = AppLogStore()
    let historyPersistenceStore = HistoryPersistenceStore()
    lazy var historyPersistenceCoordinator = HistoryPersistenceCoordinator(store: historyPersistenceStore)
    var screenshotHistoryRevision: UInt64 = 0
    var screenshotDeletionGeneration: UInt64 = 0
    var isTerminating = false
    var lastFlushedHistoryRevision: UInt64?
    var historyIssueTask: Task<Void, Never>?
    let awakeControlService = AwakeControlService()
    let commandPalette = CommandPaletteController()
    let notchHiderService = NotchHiderService()
    let awakeNotificationService = AwakeNotificationService()
    let videoDownloadService = VideoDownloadService()
    let widgetCapabilityRegistry = WidgetCapabilityRegistry()
    /// Packages whose capabilities this host cannot provide are rejected at install.
    lazy var widgetPackageStore: WidgetPackageStore = {
        let registry = widgetCapabilityRegistry
        let gate = widgetRevocationGate
        return WidgetPackageStore(
            supportsCapability: { await registry.supports($0) },
            revocationCheck: { id, version in await MainActor.run { gate.revocation(for: id, version: version) } }
        )
    }()
    let widgetPermissionStore = WidgetPermissionStore(defaults: AppPreferences.shared)
    let capabilityConfigStore = CapabilityConfigStore(defaults: AppPreferences.shared)
    /// The migration set the library offers before it is installed (plan decision 2).
    var migrationSetEnvelopes: [WidgetPackageEnvelope] = []
    /// Consent categories of the registered capabilities; nil until registration finished.
    var capabilityPermissionCategories: [String: WidgetPackageCapability]?
    lazy var packageConsentGate = PackageConsentGate(
        permissions: widgetPermissionStore,
        permissionCategories: { [weak self] in self?.capabilityPermissionCategories },
        onGrantsChanged: { [weak self] in self?.packageWidgetHost.refreshGrants() }
    )
    let widgetRevocationGate = WidgetRevocationGate()
    lazy var widgetCatalogClient = WidgetCatalogClient(
        session: URLSession(configuration: .ephemeral),
        cache: WidgetCatalogCache()
    )
    /// Refreshes the signed catalog and feeds each good revocation list into the gate; a failed refresh keeps the last list.
    lazy var widgetCatalogScheduler: WidgetCatalogScheduler = {
        let gate = widgetRevocationGate
        return WidgetCatalogScheduler(client: WidgetCatalogRevocationFeed(client: widgetCatalogClient) { list in
            await MainActor.run { gate.update(list) }
        })
    }()
    /// `.mxwidget` files (drop, Finder) go through the same checks and consent as a catalog install.
    lazy var widgetFileInstaller: WidgetFileInstaller = {
        let gate = widgetRevocationGate
        return WidgetFileInstaller(
            catalog: widgetCatalogClient,
            store: widgetPackageStore,
            consent: packageConsentGate,
            developerModeEnabled: { WidgetMarketplacePreferences().developerModeEnabled },
            revocation: { id, version in gate.revocation(for: id, version: version) },
            checks: WidgetFileInstaller.defaultChecks
        )
    }()
    lazy var widgetUpdateService = WidgetUpdateService(
        catalog: widgetCatalogClient,
        store: widgetPackageStore,
        consent: packageConsentGate,
        permissions: widgetPermissionStore,
        revocations: widgetRevocationGate
    )
    lazy var widgetLibraryCatalogActions = WidgetLibraryCatalogActions(
        catalog: widgetCatalogClient,
        store: widgetPackageStore,
        consent: packageConsentGate,
        updates: widgetUpdateService
    )
    let widgetDeveloperWindowController = WidgetDeveloperWindowController()
    /// The signed catalog as the library last read it; nil while none is known (offline).
    var libraryCatalogSnapshot: WidgetCatalogSnapshot?
    var updateOffersObservation: AnyCancellable?
    var catalogChangeObserver: NSObjectProtocol?
    let packageConsentPresenter = PackageConsentPanelPresenter()
    lazy var packageWidgetHost = PackageWidgetHost(
        registry: widgetCapabilityRegistry,
        permissions: widgetPermissionStore,
        revocations: widgetRevocationGate,
        permissionCategories: { [weak self] in self?.capabilityPermissionCategories },
        log: { [weak self] line in
            Task { @MainActor in self?.logStore.record(line) }
        }
    )
    var packageRecords: [InstalledPackageRecord] = []
    var packagePresentations: [WidgetPackageID: WidgetPackagePresentation] = [:]
    /// Phase 2, family 2 capabilities (clipboard, screenshots, media, file shelf); created at registration.
    var familyTwoCapabilities: FamilyTwoCapabilities?
    let mirrorWindowController = MirrorWindowController()
    let screenshotShelfController = ScreenshotShelfController()
    let systemScreenshotThumbnailService = SystemScreenshotThumbnailService()
    var teleprompterWindowController: TeleprompterWindowController?
    var cameraStudioCapability: CameraStudioCapability?
    var teleprompterCapability: TeleprompterCapability?
    var videoDownloadCapability: VideoDownloadCapability?
    lazy var clipboardHistoryStore = ClipboardHistoryStore(persistenceCoordinator: historyPersistenceCoordinator)
    var onboardingWindowController: OnboardingWindowController?
    var timer: Timer?
    var clipboardTimer: Timer?
    let screenshotHistoryPoller = ScreenshotHistoryPoller(watcher: .shared)
    var pendingClipboardPromotionTasks: [String: Task<Void, Never>] = [:]
    var currentMetrics: PowerMetrics?
    var nowPlaying: NowPlayingSnapshot? {
        didSet { familyTwoCapabilities?.media.ingest(nowPlaying) }
    }
    var awakeAutomationState = AwakeAutomationState()
    var awakeAutomationTimer: Timer?
    var awakeMode = AwakeMode.off
    var awakeSelectedDuration = AwakeDurationOption.fifteenMinutes
    var awakeEndsAt: Date?
    var awakeLidClosedModeEnabled = false
    var awakeExpirationTask: Task<Void, Never>?
    var awakeRenderTimer: Timer?
    var screenshotHistoryState = ScreenshotHistoryState(scanStatus: .loading)
    var screenshots = ScreenshotHistorySnapshot(items: [], scanStatus: .loading)
    var screenshotRetryTask: Task<Void, Never>?
    var settings = AppSettings.default
    var panelState = PowerPanelState()
    /// What `power.metrics` serves: the readings of this refresh loop, never a reader of its own.
    let hostPowerSamples = HostPowerSamples()
    var systemAwakeCapability: SystemAwakeCapability?
    var hoverOpenTask: Task<Void, Never>?
    var hoverCloseTask: Task<Void, Never>?
    var isHandleHovering = false
    var isPanelHovering = false
    var terminationSignalSources: [DispatchSourceSignal] = []
    var screenObserver: NSObjectProtocol?
    var wakeObserver: NSObjectProtocol?
    var widgetPackageObserver: NSObjectProtocol?
    var settingsImportObserver: NSObjectProtocol?
    let onboardingDefaultsKey = "hasCompletedOnboarding"
    var refreshTask: Task<Void, Never>?
    var mediaCommandTask: Task<Void, Never>?
    var pendingMediaState: NowPlayingState?
    var hasShownBrowserSeekPermissionHelp = false
    var isRefreshing = false
    var pendingRefreshRequested = false
    var pendingRefreshRequiresPermissions = false
    var updateState = UpdateState.idle
    var updateCheckTask: Task<Void, Never>?
    let inlineUpdateDriver = InlineUpdateDriver.shared
    lazy var updater = SPUUpdater(
        hostBundle: .main,
        applicationBundle: .main,
        userDriver: inlineUpdateDriver,
        delegate: nil
    )
    var refreshHealthMonitor = RefreshHealthMonitor()
    var refreshHealth: RefreshHealth?
    var pendingScreenshotDeletions: Set<String> = []
    // At most the current, bounded UI snapshot waits outside the disk queue.
    // The next completed batch retries it before applying an older disk view.
    var deferredScreenshotPersistence: ScreenshotHistorySnapshot?

    func applicationDidFinishLaunching(_ notification: Notification) {
        notchPanelController.onWillShow = { [weak self] in
            guard let self else { return }
            self.isDashboardOpen = true
            self.applyTopSurfaceSuppression(animated: true)
            self.packageWidgetHost.setPanelVisible(true)
            self.islandOutsideClickMonitor?.start()
        }
        notchPanelController.onDidHide = { [weak self] in
            guard let self else { return }
            self.islandOutsideClickMonitor?.stop()
            self.isDashboardOpen = false
            self.applyTopSurfaceSuppression(animated: true)
            self.packageWidgetHost.setPanelVisible(false)
        }
        islandOutsideClickMonitor = PanelOutsideClickMonitor(hooks: .init(
            panelWindow: { [weak self] in self?.notchPanelController.windowForChildPanels },
            ignoredWindows: { [weak self] in
                // Bu pencerelerin kendi aç/kapa eylemi var; dışarı tıklama sayılmazlar.
                [self?.statusItem.button?.window, self?.topBarHandleController?.panelWindow].compactMap { $0 }
            },
            close: { [weak self] in
                guard let self, self.notchPanelController.isVisible else { return }
                self.closePanel()
            }
        ))
        // Package capabilities run only while the dashboard shows (spec §5.4); it starts hidden.
        packageWidgetHost.setPanelVisible(notchPanelController.isVisible)
        NSApp.setActivationPolicy(.accessory)
        historyPersistenceStore.onIssue = { [weak self] issue in
            Task { @MainActor [weak self] in self?.reportHistoryIssue(issue) }
        }
        _ = AppLanguageStore.shared
        // Recovery runs even when the vault widget is hidden on this dashboard.
        _ = SecureShelfStore.shared
        inlineUpdateDriver.refreshLanguage()
        AppLanguageStore.shared.onChange = { [weak self] in
            guard let self else { return }
            self.inlineUpdateDriver.refreshLanguage()
            self.settingsWindowController.refreshLanguage(screenshotStatus: self.screenshots.scanStatus)
            self.render()
            self.refresh()
        }
        inlineUpdateDriver.onStateChanged = { [weak self] state in
            self?.updateState = state
            self?.updateSettingsAuxiliaryState()
        }
        do { try updater.start() }
        catch { inlineUpdateDriver.showUpdaterError(error, acknowledgement: {}) }
        settings = settingsStore.load()
        systemHUDService.onVisibilityChanged = { [weak self] showing in
            guard let self, self.isSystemHUDShowing != showing else { return }
            self.isSystemHUDShowing = showing
            self.applyTopSurfaceSuppression(animated: true)
        }
        systemHUDService.setEnabled(settings.dashboardAppearance.notchExtras.systemHUDEnabled)
        configureLaunchAtLoginStatus()
        installTerminationSignalHandlers()
        notchHiderService.onStateChange = { [weak self] in
            self?.render()
        }
        // The status bar window follows the system menu bar appearance, which macOS
        // derives from the wallpaper: vibrantDark means white menu titles.
        notchHiderService.menuBarUsesLightText = { [weak self] in
            guard let appearance = self?.statusItem.button?.window?.effectiveAppearance else { return nil }
            return appearance.bestMatch(from: [.vibrantDark, .vibrantLight]) == .vibrantDark
        }
        synchronizeNotchHiderPreference()
        clipboardHistoryStore.onChange = { [weak self] in
            // The `clipboard.history` capability re-renders the host and notifies package widgets.
            if let clipboard = self?.familyTwoCapabilities?.clipboard { clipboard.historyChanged() } else { self?.render() }
        }
        clipboardHistoryStore.onCaptureIssue = { error in
            let alert = AppThemedAlert()
            alert.alertStyle = .warning
            alert.messageText = L10n.tr("Pano geçmişi")
            alert.informativeText = L10n.tr("İçerik pano geçmişine eklenemedi. Panodaki içerik ve önceki kayıtlar korunuyor.")
                + "\n\n" + error.localizedDescription
            alert.addButton(withTitle: L10n.tr("Tamam"))
            alert.runModal()
        }
        videoDownloadService.onStateChange = { [weak self] in
            self?.render()
            self?.videoDownloadCapability?.notifyChanged()
            if let self {
                self.liveActivitySources.downloadChanged(
                    phase: self.videoDownloadService.phase,
                    progress: self.videoDownloadService.progress,
                    title: self.videoDownloadService.videoTitle
                )
            }
        }
        videoDownloadService.onDiagnostic = { [weak self] message in
            self?.logStore.record(message)
        }
        configureVideoDownloaderEvents()
        logStore.record("Uygulama başladı")
        NSApp.appearance = appearance(for: settings.theme)
        notchPanelController.updateSettings(currentSettingsForEditing())
        updateSettingsAuxiliaryState()
        commandPalette.commands = { [weak self] in self?.paletteCommands() ?? [] }
        commandPalette.registerShortcut()
        configureStatusItem()
        configureNotchPanel()
        configureTopBarHandle()
        configurePersistentMediaPlayer()
        configureNowPlayingSurfaces()
        configureLiveActivities()
        profiles.start()
        DispatchQueue.global(qos: .utility).async { NettopTrafficSampler.terminateOrphans() }
        #if DEBUG
        configureDebugPanelToggle()
        #endif
        configureScreenObservers()
        configureIslandGestures()
        configureClipboardPolling()
        AudioOutputSafety.shared.configure()
        configureWidgetPackageObserver()
        configurePackageWidgets()
        loadPersistedScreenshots()
        Task { await refreshScreenshots() }
        configureScreenshotShelf()
        refresh()
#if DEBUG
        if ProcessInfo.processInfo.environment["MACMAXXING_OPEN_COMMAND_PALETTE"] == "1" {
            DispatchQueue.main.async { [weak self] in self?.showCommandPalette() }
        }
        if ProcessInfo.processInfo.environment["MACMAXXING_OPEN_CAMERA_STUDIO"] == "1" {
            DispatchQueue.main.async { [weak self] in
                self?.showMirror()
            }
        }
#endif
        showOnboardingIfNeeded()

        configureTimer()
        if awakeControlService.restoreClamshellSleepIfLeftDisabled() {
            logStore.record("Önceki oturumdan açık kalan kapak kapalı modu kapatıldı")
        }
        configureAwakeAutomation()
        FeatureCenter.shared.start(context: makeFeatureContext())
    }

    func makeFeatureContext() -> FeatureContext {
        FeatureContext(
            defaults: .standard,
            liveActivities: LiveActivityCenter.shared,
            hotkeys: GlobalHotkeyCenter.shared,
            openIsland: { [weak self] tab in
                if let tab { IslandModel.shared.select(tab) }
                guard let self, !self.notchPanelController.isVisible else { return }
                self.togglePanel(on: nil)
            },
            addFilesToShelf: { [weak self] urls in self?.addToFileShelf(urls: urls) },
            addTextToShelf: { [weak self] text in self?.addToFileShelf(text: text) },
            showSettings: { [weak self] in self?.showSettings() },
            showCommandPalette: { [weak self] in self?.showCommandPalette() },
            systemHealthSnapshot: { await SystemHealthDataReader.shared.read(preferences: SystemHealthCapability.defaultPreferences) },
            shelfItems: { IslandModel.shared.shelfItems },
            clipboardHistory: { [weak self] in self?.clipboardHistoryStore.snapshot() ?? ClipboardHistorySnapshot(items: []) },
            clipboardText: { [weak self] id in self?.clipboardHistoryStore.plainText(id: id) },
            pauseClipboardCapture: { [weak self] seconds in self?.clipboardHistoryStore.suspendCapture(for: seconds) },
            allPaletteCommands: { [weak self] in self?.paletteCommands() ?? [] },
            powerMetrics: { [weak self] in self?.currentMetrics },
            setStayAwake: { [weak self] on in
                if on { self?.startAwakeControl(duration: .indefinite) } else { self?.stopAwakeControl(reason: .manual) }
            },
            dashboardAppearance: { [weak self] in self?.settings.dashboardAppearance ?? .default },
            statusItemFrame: { [weak self] in
                guard let button = self?.statusItem.button, let window = button.window else { return nil }
                return window.convertToScreen(button.convert(button.bounds, to: nil))
            }
        )
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        widgetCatalogScheduler.applicationDidBecomeActive()
    }

    func applicationWillTerminate(_ notification: Notification) {
        islandGestureMonitor?.stop()
        systemHUDService.stop()
        widgetCatalogScheduler.stop()
        liveActivitySources.stopAll()
        FeatureCenter.shared.stopAll()
        GlobalHotkeyCenter.shared.unregisterAll()
        timer?.invalidate()
        awakeAutomationTimer?.invalidate()
        commandPalette.stop()
        ApplicationAudioMixer.shared.stopAll()
        videoDownloadService.cancel(resetToIdle: false)
        NotificationCenter.default.removeObserver(self)
        clipboardTimer?.invalidate()
        screenshotHistoryPoller.stop()
        pendingClipboardPromotionTasks.values.forEach { $0.cancel() }
        awakeRenderTimer?.invalidate()
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        awakeExpirationTask?.cancel()
        refreshTask?.cancel()
        mediaCommandTask?.cancel()
        awakeControlService.deactivate()
        teleprompterWindowController?.stop()
        screenshotShelfController.close()
        systemScreenshotThumbnailService.shutdown()
        AudioOutputSafety.shared.shutdown()
        packageWidgetHost.stopAll()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let settingsImportObserver {
            NotificationCenter.default.removeObserver(settingsImportObserver)
        }
        if let widgetPackageObserver {
            NotificationCenter.default.removeObserver(widgetPackageObserver)
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !isTerminating else { return .terminateLater }
        isTerminating = true
        Task { @MainActor [weak self] in
            guard let self else { sender.reply(toApplicationShouldTerminate: true); return }
            // A settings edit made in the last ~180 ms is still waiting in the debounce.
            self.settingsWindowController.flushPendingEdits()
            var discardUnsavedHistory = false
            var discardUnsavedNotes = false
            while true {
                let historySaved = await self.flushPendingHistory()
                if !historySaved, !discardUnsavedHistory {
                    let alert = AppThemedAlert()
                    alert.alertStyle = .warning
                    alert.messageText = L10n.tr("Geçmiş kaydı tamamlanamadı")
                    alert.informativeText = L10n.tr("Geçmiş dosyası okunamadı veya kaydedilemedi. Mevcut dosya korunuyor; bu oturumdaki yeni öğeler uygulama kapatılırsa kaybolabilir.")
                    alert.addButton(withTitle: L10n.tr("Yeniden dene"))
                    alert.addButton(withTitle: L10n.tr("Kapat"))
                    alert.addButton(withTitle: L10n.tr("Vazgeç"))
                    let response = alert.runModal()
                    if response == .alertFirstButtonReturn { continue }
                    if response != .alertSecondButtonReturn {
                        self.isTerminating = false
                        sender.reply(toApplicationShouldTerminate: false)
                        return
                    }
                    discardUnsavedHistory = true
                }
                if !discardUnsavedNotes, !(await SecureShelfStore.shared.flushPendingNotes()) {
                    let alert = AppThemedAlert()
                    alert.alertStyle = .warning
                    alert.messageText = L10n.tr("Güvenli Raf notu kaydedilemedi")
                    alert.informativeText = L10n.tr("Son not değişiklikleri diske yazılamadı. Önceki kayıt korunuyor. Kaydetmeden kapatırsanız son değişiklikler kaybolur.")
                    alert.addButton(withTitle: L10n.tr("Yeniden dene"))
                    alert.addButton(withTitle: L10n.tr("Kaydetmeden kapat"))
                    alert.addButton(withTitle: L10n.tr("Vazgeç"))
                    let response = alert.runModal()
                    if response == .alertFirstButtonReturn { continue }
                    if response != .alertSecondButtonReturn {
                        self.isTerminating = false
                        sender.reply(toApplicationShouldTerminate: false)
                        return
                    }
                    discardUnsavedNotes = true
                }
                if !(await self.videoDownloadService.cancelAndWait()) {
                    let alert = AppThemedAlert()
                    alert.alertStyle = .warning
                    alert.messageText = L10n.tr("İndirme durdurulamadı")
                    alert.informativeText = L10n.tr("İndirme işlemi durdurulamadı; geçici dosyalar korunuyor.")
                    alert.addButton(withTitle: L10n.tr("Yeniden dene"))
                    alert.addButton(withTitle: L10n.tr("Vazgeç"))
                    if alert.runModal() == .alertFirstButtonReturn { continue }
                    self.isTerminating = false
                    sender.reply(toApplicationShouldTerminate: false)
                    return
                }
                // Capture any history edit submitted while awaiting converter exit.
                if !discardUnsavedHistory {
                    if !(await self.flushPendingHistory()) { continue }
                }
                if !discardUnsavedNotes, !(await SecureShelfStore.shared.flushPendingNotes()) { continue }
                _ = await self.logStore.flush()
                // All awaits above may allow a final user edit. Check both
                // stores together without yielding before approving exit.
                if !discardUnsavedHistory,
                   self.lastFlushedHistoryRevision.map({ self.historyPersistenceCoordinator.isCurrent($0) }) != true { continue }
                if !discardUnsavedHistory, self.clipboardHistoryStore.hasPendingCaptures { continue }
                if !discardUnsavedNotes, SecureShelfStore.shared.hasPendingNotes { continue }
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
        }
        return .terminateLater
    }

    func flushPendingHistory() async -> Bool {
        while true {
            await clipboardHistoryStore.drainImageCaptures()
            let result = await historyPersistenceCoordinator.flushLatest()
            guard result.isSaved else { return false }
            guard historyPersistenceCoordinator.isCurrent(result.revision) else { continue }
            guard let snapshot = deferredScreenshotPersistence else {
                lastFlushedHistoryRevision = result.revision
                return true
            }
            guard let revision = historyPersistenceCoordinator.submit(.mergeScreenshots(snapshot)) else { return false }
            screenshotHistoryRevision = revision
            deferredScreenshotPersistence = nil
        }
    }

    @objc func refresh() {
        startRefresh(requestPermission: false)
    }

    func requestPermissionsAndRefresh() {
        logStore.record("İzin yenileme istendi")
        startRefresh(requestPermission: true)
        scheduleScreenshotRefresh()
        updateSettingsAuxiliaryState()
    }

    @objc func quit() {
        logStore.record("Uygulama kapatılıyor")
        NSApp.terminate(nil)
    }

    func configureTimer() {
        timer?.invalidate()
        let interval = TimeInterval(settings.refreshIntervalSeconds)
        let newTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
        newTimer.tolerance = interval * 0.2
        timer = newTimer
    }

    func configureScreenObservers() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionTopSurfaces()
                self?.islandGestureMonitor?.refresh()
            }
        }

        // Hedef ekran, gizleme ya da çentiksiz ekran biçimi değişince yüzeyler yeniden konumlanır.
        NotificationCenter.default.addObserver(forName: IslandScreenPreferences.didChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.repositionTopSurfaces() }
        }
        virtualNotch.refresh()

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.repositionTopSurfaces()
                self?.refresh()
            }
        }
    }

    /// SIGTERM / SIGINT skip `applicationWillTerminate`: put back the system settings the app changed, then exit.
    /// Idempotent.
    func installTerminationSignalHandlers() {
        guard terminationSignalSources.isEmpty else { return }
        for signalNumber in [SIGTERM, SIGINT] {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    self?.systemScreenshotThumbnailService.shutdown()
                    self?.awakeControlService.deactivate()
                }
                exit(0)
            }
            source.resume()
            terminationSignalSources.append(source)
        }
    }

    func appearance(for theme: AppTheme) -> NSAppearance? {
        switch theme {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }

    func render() {
        statusItem.button?.title = PowerMetricsFormatter.statusTitle(for: currentMetrics)
        topBarHandleController?.update(
            presentation: CapsulePresentation.make(from: currentMetrics, metric: settings.capsuleMetric)
        )
        persistentMediaPlayerController?.update(snapshot: nowPlaying)
        nowPlayingSurfaces?.update(snapshot: nowPlaying)
        syncPackageWidgetHost()
        notchPanelController.update(refreshHealth: refreshHealth)
    }

    func startRefresh(requestPermission: Bool) {
        guard !isTerminating else { return }
        if isRefreshing {
            pendingRefreshRequested = true
            pendingRefreshRequiresPermissions = pendingRefreshRequiresPermissions || requestPermission
            return
        }

        isRefreshing = true
        pendingRefreshRequested = false
        pendingRefreshRequiresPermissions = false
        let previousMetrics = currentMetrics
        let refreshStart = Date()

        refreshTask = Task { [weak self] in
            // A permission refresh only asks macOS for the access the packages' capabilities use
            // (calendar, reminders, camera); the readings themselves belong to those capabilities.
            // Every other refresh reads the power metrics the status capsule and `power.metrics` serve.
            let metrics: PowerMetrics?
            if requestPermission {
                await Task.detached(priority: .userInitiated) {
                    _ = await WidgetRefreshBoundary.read(
                        previous: CalendarSnapshot(status: .unavailable, events: []), timeoutSeconds: 3, sourceID: "system:calendar"
                    ) { SystemCalendarReader.read(requestPermission: true, lookAheadHours: 24) }
                    _ = await WidgetRefreshBoundary.read(
                        previous: ReminderSnapshot(status: .unavailable, items: []), timeoutSeconds: 3, sourceID: "system:reminders"
                    ) { SystemReminderReader.read(requestPermission: true) }
                    _ = await WidgetRefreshBoundary.read(
                        previous: MirrorSnapshot(status: .ready), timeoutSeconds: 3, sourceID: "system:mirror"
                    ) { SystemMirrorReader.read(requestPermission: true) }
                }.value
                metrics = previousMetrics
            } else {
                metrics = await Task.detached(priority: .userInitiated) {
                    await WidgetRefreshBoundary.read(
                        previous: previousMetrics, timeoutSeconds: 2, sourceID: "system:power"
                    ) { SystemPowerMetricsReader.read() }.value
                }.value
            }

            await MainActor.run {
                guard let self, !Task.isCancelled else {
                    return
                }

                if !requestPermission { self.applyPowerMetrics(metrics) }
                if requestPermission {
                    self.updateSettingsAuxiliaryState()
                }
                self.refreshHealth = self.refreshHealthMonitor.record(
                    durationSeconds: Date().timeIntervalSince(refreshStart),
                    didReadPower: metrics != nil
                )
                self.isRefreshing = false
                self.panelState.didRefresh()
                self.render()

                if self.pendingRefreshRequested {
                    let pendingNeedsPermissions = self.pendingRefreshRequiresPermissions
                    self.startRefresh(requestPermission: pendingNeedsPermissions)
                }
            }
        }
    }

    func applyPowerMetrics(_ metrics: PowerMetrics?) {
        currentMetrics = metrics
        hostPowerSamples.record(currentMetrics)
        checkAwakeBatteryProtection(using: currentMetrics)
        if metrics == nil {
            logStore.record("Güç verisi okunamadı")
        }
    }

    func repositionTopSurfaces() {
        updateTopBarVisibility(on: IslandScreenResolver.currentTarget())
        liveActivityWindowController?.reposition()
        // Açık ada, ekranı gizlenmediyse veya çıkarılmadıysa olduğu ekranda kalır.
        notchPanelController.reposition(on: IslandScreenResolver.screenForOpening(preferred: notchPanelController.windowForChildPanels.screen))
        virtualNotch.refresh()
        teleprompterWindowController?.reposition()
    }
}
