import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let notchPanelController = NotchPanelWindowController()
    private let systemHUDService = SystemHUDService()
    private let settingsWindowController = SettingsWindowController()
    private let widgetLibraryWindowController = WidgetLibraryWindowController()
    private var topBarHandleController: TopBarHandleController?
    private var islandGestureMonitor: IslandGestureMonitor?
    private var islandOutsideClickMonitor: PanelOutsideClickMonitor?
    private var liveActivityWindowController: LiveActivityWindowController?
    private let liveActivitySources = LiveActivitySources()
    private let virtualNotch = VirtualNotchController()
    private lazy var profiles = ProfilesRuntime(hooks: .init(
        flushPendingSettingsEdits: { [weak self] in self?.settingsWindowController.flushPendingEdits() },
        reloadAndApplySettings: { [weak self] in if let self { self.apply(settings: self.settingsStore.load()) } },
        islandHiddenChanged: { [weak self] in self?.islandHideRulesChanged() }
    ))
    private var isLiveActivityShowing = false
    private var isSystemHUDShowing = false
    private var isDashboardOpen = false
    private var persistentMediaPlayerController: PersistentMediaPlayerController?
    private var nowPlayingSurfaces: NowPlayingSurfacesCoordinator?
    private let fileShelfStore = FileShelfStore()
    private let settingsStore = SettingsStore()
    private lazy var launchAtLoginService = LaunchAtLoginService(initialValue: settings.launchAtLogin)
    private let logStore = AppLogStore()
    private let historyPersistenceStore = HistoryPersistenceStore()
    private lazy var historyPersistenceCoordinator = HistoryPersistenceCoordinator(store: historyPersistenceStore)
    private var screenshotHistoryRevision: UInt64 = 0
    private var screenshotDeletionGeneration: UInt64 = 0
    private var isTerminating = false
    private var lastFlushedHistoryRevision: UInt64?
    private var historyIssueTask: Task<Void, Never>?
    private let awakeControlService = AwakeControlService()
    private let commandPalette = CommandPaletteController()
    private let notchHiderService = NotchHiderService()
    private let awakeNotificationService = AwakeNotificationService()
    private let videoDownloadService = VideoDownloadService()
    private let widgetCapabilityRegistry = WidgetCapabilityRegistry()
    /// Packages whose capabilities this host cannot provide are rejected at install.
    private lazy var widgetPackageStore: WidgetPackageStore = {
        let registry = widgetCapabilityRegistry
        let gate = widgetRevocationGate
        return WidgetPackageStore(
            supportsCapability: { await registry.supports($0) },
            revocationCheck: { id, version in await MainActor.run { gate.revocation(for: id, version: version) } }
        )
    }()
    private let widgetPermissionStore = WidgetPermissionStore(defaults: AppPreferences.shared)
    private let capabilityConfigStore = CapabilityConfigStore(defaults: AppPreferences.shared)
    /// The migration set the library offers before it is installed (plan decision 2).
    private var migrationSetEnvelopes: [WidgetPackageEnvelope] = []
    /// Consent categories of the registered capabilities; nil until registration finished.
    private var capabilityPermissionCategories: [String: WidgetPackageCapability]?
    private lazy var packageConsentGate = PackageConsentGate(
        permissions: widgetPermissionStore,
        permissionCategories: { [weak self] in self?.capabilityPermissionCategories },
        onGrantsChanged: { [weak self] in self?.packageWidgetHost.refreshGrants() }
    )
    private let widgetRevocationGate = WidgetRevocationGate()
    private lazy var widgetCatalogClient = WidgetCatalogClient(
        session: URLSession(configuration: .ephemeral),
        cache: WidgetCatalogCache()
    )
    /// Refreshes the signed catalog and feeds each good revocation list into the gate; a failed refresh keeps the last list.
    private lazy var widgetCatalogScheduler: WidgetCatalogScheduler = {
        let gate = widgetRevocationGate
        return WidgetCatalogScheduler(client: WidgetCatalogRevocationFeed(client: widgetCatalogClient) { list in
            await MainActor.run { gate.update(list) }
        })
    }()
    /// `.mxwidget` files (drop, Finder) go through the same checks and consent as a catalog install.
    private lazy var widgetFileInstaller: WidgetFileInstaller = {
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
    private lazy var widgetUpdateService = WidgetUpdateService(
        catalog: widgetCatalogClient,
        store: widgetPackageStore,
        consent: packageConsentGate,
        permissions: widgetPermissionStore,
        revocations: widgetRevocationGate
    )
    private lazy var widgetLibraryCatalogActions = WidgetLibraryCatalogActions(
        catalog: widgetCatalogClient,
        store: widgetPackageStore,
        consent: packageConsentGate,
        updates: widgetUpdateService
    )
    private let widgetDeveloperWindowController = WidgetDeveloperWindowController()
    /// The signed catalog as the library last read it; nil while none is known (offline).
    private var libraryCatalogSnapshot: WidgetCatalogSnapshot?
    private var updateOffersObservation: AnyCancellable?
    private var catalogChangeObserver: NSObjectProtocol?
    private let packageConsentPresenter = PackageConsentPanelPresenter()
    private lazy var packageWidgetHost = PackageWidgetHost(
        registry: widgetCapabilityRegistry,
        permissions: widgetPermissionStore,
        revocations: widgetRevocationGate,
        permissionCategories: { [weak self] in self?.capabilityPermissionCategories },
        log: { [weak self] line in
            Task { @MainActor in self?.logStore.record(line) }
        }
    )
    private var packageRecords: [InstalledPackageRecord] = []
    private var packagePresentations: [WidgetPackageID: WidgetPackagePresentation] = [:]
    /// Phase 2, family 2 capabilities (clipboard, screenshots, media, file shelf); created at registration.
    private var familyTwoCapabilities: FamilyTwoCapabilities?
    private let mirrorWindowController = MirrorWindowController()
    private let screenshotShelfController = ScreenshotShelfController()
    private let systemScreenshotThumbnailService = SystemScreenshotThumbnailService()
    private var teleprompterWindowController: TeleprompterWindowController?
    private var cameraStudioCapability: CameraStudioCapability?
    private var teleprompterCapability: TeleprompterCapability?
    private var videoDownloadCapability: VideoDownloadCapability?
    private lazy var clipboardHistoryStore = ClipboardHistoryStore(persistenceCoordinator: historyPersistenceCoordinator)
    private var onboardingWindowController: OnboardingWindowController?
    private var timer: Timer?
    private var clipboardTimer: Timer?
    private let screenshotHistoryPoller = ScreenshotHistoryPoller(watcher: .shared)
    private var pendingClipboardPromotionTasks: [String: Task<Void, Never>] = [:]
    private var currentMetrics: PowerMetrics?
    private var nowPlaying: NowPlayingSnapshot? {
        didSet { familyTwoCapabilities?.media.ingest(nowPlaying) }
    }
    private var awakeAutomationState = AwakeAutomationState()
    private var awakeAutomationTimer: Timer?
    private var awakeMode = AwakeMode.off
    private var awakeSelectedDuration = AwakeDurationOption.fifteenMinutes
    private var awakeEndsAt: Date?
    private var awakeLidClosedModeEnabled = false
    private var awakeExpirationTask: Task<Void, Never>?
    private var awakeRenderTimer: Timer?
    private var screenshotHistoryState = ScreenshotHistoryState(scanStatus: .loading)
    private var screenshots = ScreenshotHistorySnapshot(items: [], scanStatus: .loading)
    private var screenshotRetryTask: Task<Void, Never>?
    private var settings = AppSettings.default
    private var panelState = PowerPanelState()
    /// What `power.metrics` serves: the readings of this refresh loop, never a reader of its own.
    private let hostPowerSamples = HostPowerSamples()
    private var systemAwakeCapability: SystemAwakeCapability?
    private var hoverOpenTask: Task<Void, Never>?
    private var hoverCloseTask: Task<Void, Never>?
    private var isHandleHovering = false
    private var isPanelHovering = false
    private var terminationSignalSources: [DispatchSourceSignal] = []
    private var screenObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var widgetPackageObserver: NSObjectProtocol?
    private var settingsImportObserver: NSObjectProtocol?
    private let onboardingDefaultsKey = "hasCompletedOnboarding"
    private var refreshTask: Task<Void, Never>?
    private var mediaCommandTask: Task<Void, Never>?
    private var pendingMediaState: NowPlayingState?
    private var hasShownBrowserSeekPermissionHelp = false
    private var isRefreshing = false
    private var pendingRefreshRequested = false
    private var pendingRefreshRequiresPermissions = false
    private var updateState = UpdateState.idle
    private var updateCheckTask: Task<Void, Never>?
    private let inlineUpdateDriver = InlineUpdateDriver.shared
    private lazy var updater = SPUUpdater(
        hostBundle: .main,
        applicationBundle: .main,
        userDriver: inlineUpdateDriver,
        delegate: nil
    )
    private var refreshHealthMonitor = RefreshHealthMonitor()
    private var refreshHealth: RefreshHealth?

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

    private func makeFeatureContext() -> FeatureContext {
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

    /// Seeds the revocation gate from the cached list, then starts the periodic catalog refresh.
    private func startWidgetCatalog() async {
        let feed = WidgetCatalogRevocationFeed(client: widgetCatalogClient) { [widgetRevocationGate] list in
            await MainActor.run { widgetRevocationGate.update(list) }
        }
        await feed.syncRevocations()
        widgetCatalogScheduler.start()
        widgetUpdateService.recompute()
        await refreshLibraryCatalog()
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

    private func flushPendingHistory() async -> Bool {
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

    @objc private func togglePanelFromStatusItem() {
        togglePanel(on: statusItem.button?.window?.screen, explicit: true)
    }

    private func togglePanel(relativeTo anchorView: NSView) {
        togglePanel(on: anchorView.window?.screen)
    }

    private func openPanel(relativeTo anchorView: NSView) {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        guard !profiles.isIslandHidden(on: IslandScreenResolver.screenForOpening(preferred: anchorView.window?.screen)) else { return }
        if !panelState.isPresented {
            panelState.toggle()
        }
        showPanel(on: anchorView.window?.screen)
    }

    /// `explicit`: menü çubuğu simgesi gibi açık kullanıcı eylemi; "adayı gizle" kuralları yalnızca otomatik açılışları engeller.
    private func togglePanel(on screen: NSScreen?, explicit: Bool = false) {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        if notchPanelController.isVisible {
            closePanel()
        } else {
            guard explicit || !profiles.isIslandHidden(on: IslandScreenResolver.screenForOpening(preferred: screen)) else { return }
            if !panelState.isPresented {
                panelState.toggle()
            }
            showPanel(on: screen)
        }
    }

    private func configureIslandGestures() {
        let monitor = IslandGestureMonitor(hooks: .init(
            isIslandVisible: { [weak self] in self?.notchPanelController.isVisible ?? false },
            islandWindow: { [weak self] in self?.notchPanelController.windowForChildPanels },
            topHandleFrame: { [weak self] screen in
                guard let window = self?.topBarHandleController?.panelWindow, window.isVisible,
                      window.screen == screen else { return nil }
                return window.frame
            },
            openIsland: { [weak self] screen in
                guard let self, !self.notchPanelController.isVisible else { return }
                self.togglePanel(on: screen)
            },
            closeIsland: { [weak self] in
                guard let self, self.notchPanelController.isVisible else { return }
                self.closePanel()
            },
            hasMedia: { IslandModel.shared.nowPlaying != nil },
            skipTrack: { forward in
                forward ? IslandModel.shared.next() : IslandModel.shared.previous()
            },
            selectTab: { forward in
                let model = IslandModel.shared
                model.select(
                    IslandTabStepper.neighbour(of: model.selectedTab, forward: forward),
                    reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                )
            }
        ))
        islandGestureMonitor = monitor
        monitor.refresh()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.islandGestureMonitor?.refresh() }
        }
        NotificationCenter.default.addObserver(forName: .quickEntryDidSave, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func closePanel() {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        // The hidden panel never gets its onHover(false), so a stale true would block hover-close later.
        isPanelHovering = false
        notchPanelController.hide()
        if panelState.isPresented {
            panelState.toggle()
        }
    }

    @objc private func showCommandPalette() { commandPalette.show() }

    private func paletteCommands() -> [PaletteCommand] {
        var result: [PaletteCommand] = [
            PaletteCommand(id: "mixer", title: L10n.tr("Uygulama sesleri"), subtitle: L10n.tr("Her uygulamanın sesini ayrı ayarla"), symbol: "slider.horizontal.3", action: { ApplicationAudioMixer.shared.show() }),
            PaletteCommand(id: "emoji-picker", title: L10n.tr("Emoji seçici"), subtitle: L10n.tr("Emoji'leri tablodan seçip yapıştırın"), symbol: "face.smiling", keywords: "emoji smiley ifade surat", action: { PaletteEmojiFeature.shared?.showPicker() }),
            PaletteCommand(id: "scratchpad", title: L10n.tr("Hızlı Notlar"), subtitle: L10n.tr("Otomatik kaydedilen notlar"), symbol: "note.text", action: { ScratchpadController.shared.show() }),
            PaletteCommand(id: "snippets", title: L10n.tr("Kısa Metinler"), subtitle: L10n.tr("Kayıtlı metinleri düzenle"), symbol: "text.badge.plus", action: { SnippetController.shared.show() }),
            PaletteCommand(id: "settingsExport", title: L10n.tr("Ayarları dışa aktar"), subtitle: L10n.tr("Görünüm ve widget düzenini yedekle"), symbol: "square.and.arrow.up", action: { SettingsTransferService.exportSettings() }),
            PaletteCommand(id: "settingsImport", title: L10n.tr("Ayarları içe aktar"), subtitle: L10n.tr("Başka Mac'teki düzeni yükle"), symbol: "square.and.arrow.down", action: { [weak self] in
                if SettingsTransferService.importSettings() { self?.apply(settings: self?.settingsStore.load() ?? .default) }
            }),
            PaletteCommand(id: "autoVolume", title: AudioOutputSafety.shared.isEnabled ? L10n.tr("Ses cihazı kopunca sesi düşür: Açık") : L10n.tr("Ses cihazı kopunca sesi düşür: Kapalı"),
                subtitle: L10n.tr("Ses çıkışı kopunca en fazla %25 ses"), symbol: "headphones", action: { AudioOutputSafety.shared.toggle() }),
            PaletteCommand(id: "read", title: L10n.tr("Ekrandan metin ve QR oku"), subtitle: L10n.tr("Bir alan seç • Cihaz üzerinde çalışır"), symbol: "text.viewfinder",
                keywords: "ocr", aliases: ["ocr"], action: { ScreenReadingService.shared.captureArea() }),
            PaletteCommand(id: "color", title: L10n.tr("Ekrandan renk kopyala"), subtitle: L10n.tr("HEX renk kodu"), symbol: "eyedropper", action: { ScreenReadingService.shared.pickColor() }),
            PaletteCommand(id: "awake30", title: L10n.tr("30 dakika uyanık tut"), subtitle: L10n.tr("Uyanık tut"), symbol: "sun.max", action: { [weak self] in self?.startAwakeControl(duration: .custom(minutes: 30)) }),
            PaletteCommand(id: "awakeOff", title: L10n.tr("Uyanık tutmayı durdur"), subtitle: L10n.tr("Uyanık tut"), symbol: "moon", action: { [weak self] in self?.stopAwakeControl(reason: .manual) }),
            PaletteCommand(id: "settings", title: L10n.tr("Ayarlar"), subtitle: "MacMaxxing", symbol: "gearshape", action: { [weak self] in self?.showSettings() }),
            PaletteCommand(id: "widgets", title: L10n.tr("Widget kütüphanesi"), subtitle: "MacMaxxing", symbol: "square.grid.2x2", action: { [weak self] in self?.showWidgetLibrary() }),
            PaletteCommand(id: "mirror", title: L10n.tr("Kamera aynası"), subtitle: L10n.tr("Kamera"), symbol: "camera", action: { [weak self] in self?.showMirror() }),
            PaletteCommand(id: "mute", title: L10n.tr("Sesi aç / kapat"), subtitle: L10n.tr("Sistem sesi"), symbol: "speaker.slash", action: { Task { _ = await SystemControlService.sendInBackground(.toggleMute) } }),
            PaletteCommand(id: "cleanLink", title: L10n.tr("Panodaki bağlantıyı temizle"), subtitle: L10n.tr("Takip parametrelerini kaldır"), symbol: "link", action: {
                guard let raw = NSPasteboard.general.string(forType: .string), let clean = TrackingLinkCleaner.clean(raw) else { NSSound.beep(); return }
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(clean, forType: .string)
            }),
            PaletteCommand(id: "shelfPaste", title: L10n.tr("Panodakini rafa ekle"), subtitle: L10n.tr("Metin veya bağlantıyı File Shelf'te sakla"), symbol: "tray.and.arrow.down", action: { [weak self] in
                guard let self, let value = NSPasteboard.general.string(forType: .string) else { NSSound.beep(); return }
                self.addToFileShelf(text: value)
            }),
            PaletteCommand(id: "plainPaste", title: L10n.tr("Biçimlendirmesiz yapıştır"), subtitle: L10n.tr("Önceki uygulamaya düz metin ekle"), symbol: "text.badge.checkmark", action: { [weak self] in
                self?.clipboardHistoryStore.suspendCapture(for: 2)
                self?.commandPalette.pastePlainText()
            })
        ]
        if let last = screenshots.items.first {
            result.append(PaletteCommand(id: "lastShot", title: L10n.tr("Son ekran görüntüsünü oku"), subtitle: last.path, symbol: "photo", action: { ScreenReadingService.shared.read(path: last.path) }))
        }
        // Placed package widgets of the active page open their details.
        for widget in settings.visibleWidgets {
            guard let id = widget.packageID, let presentation = packagePresentations[id] else { continue }
            let instance = WidgetInstanceID(pageID: settings.activeDashboardPageID, widget: widget)
            result.append(PaletteCommand(id: "widget-" + id.rawValue, title: presentation.title, subtitle: L10n.tr("Widgetı aç"), symbol: presentation.systemImageName, action: { [weak self] in
                guard let self else { return }
                self.notchPanelController.showDashboard()
                self.showPanel(on: nil)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .macMaxxingOpenWidget, object: instance)
                }
            }))
        }
        for item in clipboardHistoryStore.snapshot().items {
            result.append(PaletteCommand(id: "clipboard-" + item.id, title: item.title, subtitle: L10n.tr("Pano • Kopyala"), symbol: "doc.on.clipboard", action: { [weak self] in _ = self?.copyClipboardItem(id: item.id) }))
            let pinned = clipboardHistoryStore.isPinned(id: item.id)
            result.append(PaletteCommand(id: "clipboard-pin-" + item.id,
                title: pinned ? L10n.tr("Sabitlemeyi kaldır: \(item.title)") : L10n.tr("Panoda sabitle: \(item.title)"),
                subtitle: L10n.tr("Pano geçmişi"), symbol: pinned ? "pin.slash" : "pin", action: { [weak self] in
                    self?.clipboardHistoryStore.togglePin(id: item.id)
                    self?.render()
                }))
        }
        for snippet in SnippetController.shared.entries {
            result.append(PaletteCommand(id: "snippet-\(snippet.id)", title: snippet.title,
                subtitle: L10n.tr("Kısa metni kopyala"), symbol: "text.alignleft", action: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(snippet.text, forType: .string)
                }))
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier else { continue }
            result.append(PaletteCommand(id: "app-" + id, title: app.localizedName ?? id,
                subtitle: L10n.tr("Uygulamaya geç"), symbol: "app", action: { _ = app.activate() }))
        }
        for output in AudioOutputSafety.shared.availableOutputs() {
            result.append(PaletteCommand(id: "audio-output-" + output.id, title: L10n.tr("Ses çıkışı: \(output.name)"),
                subtitle: L10n.tr("Sistem sesini bu cihaza yönlendir"), symbol: "speaker.wave.2", action: {
                    if !AudioOutputSafety.shared.selectOutput(output.id) { NSSound.beep() }
                }))
        }
        result.append(contentsOf: FeatureCenter.shared.paletteCommands())
        return result
    }

    @objc private func refresh() {
        startRefresh(requestPermission: false)
    }

    private func requestPermissionsAndRefresh() {
        logStore.record("İzin yenileme istendi")
        startRefresh(requestPermission: true)
        scheduleScreenshotRefresh()
        updateSettingsAuxiliaryState()
    }

    private func scheduleScreenshotRefresh() {
        guard !isTerminating, screenshotRetryTask == nil else { return }
        screenshotRetryTask = Task { [weak self] in
            await self?.refreshScreenshots()
            self?.screenshotRetryTask = nil
        }
    }

    private func showMirror() {
        isPanelHovering = false
        notchPanelController.hide()
        if panelState.isPresented {
            panelState.toggle()
        }
        mirrorWindowController.showWindow(nil)
    }

    private func showTeleprompter() {
        let targetScreen = notchPanelController.screen
        closePanel()
        let controller = preparedTeleprompterWindowController()
        controller.showEditor(on: targetScreen)
    }

    private func preparedTeleprompterWindowController() -> TeleprompterWindowController {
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

    private func updateSettingsAuxiliaryState() {
        let permissions = PermissionCenter.snapshot(screenshotStatus: screenshots.scanStatus)
        notchPanelController.updateSettingsAuxiliaryState(
            updateState: updateState,
            permissions: permissions,
            logPath: logStore.path
        )
        settingsWindowController.update(
            settings: currentSettingsForEditing(),
            updateState: updateState,
            permissions: permissions,
            logPath: logStore.path
        )
    }

    private func showSettings(section: SettingsSection = .general) {
        launchAtLoginService.refresh()
        updateSettingsAuxiliaryState()
        settingsWindowController.show(
            settings: currentSettingsForEditing(),
            updateState: updateState,
            permissions: PermissionCenter.snapshot(screenshotStatus: screenshots.scanStatus),
            logPath: logStore.path,
            onPreview: { [weak self] newSettings in
                self?.preview(settings: newSettings)
            },
            onSave: { [weak self] newSettings in
                self?.apply(settings: newSettings)
            },
            onCheckForUpdates: { [weak self] in
                self?.checkForUpdates()
            },
            onOpenUpdate: { [weak self] in
                self?.openUpdatePage()
            },
            onRequestPermissions: { [weak self] in
                self?.requestPermissionsAndRefresh()
            },
            onRevealLogs: { [weak self] in
                self?.logStore.reveal()
            },
            onShowOnboarding: { [weak self] in
                self?.showOnboarding()
            },
            initialSection: section
        )
    }

    private func showWidgetLibrary(targetSlot: DashboardLayoutSlot? = nil) {
        widgetLibraryWindowController.show(
            settings: currentSettingsForEditing(),
            packages: libraryPackageItems,
            consentGate: packageConsentGate,
            onVisibilityChanged: { [weak self] widget, isVisible in
                self?.setWidget(widget, isVisible: isVisible)
            },
            onWidgetAdded: { [weak self] widget, size in
                self?.addLibraryWidget(widget, size: size) ?? false
            },
            targetSlot: targetSlot,
            onWidgetSelected: { [weak self] widget, slot in
                self?.addLibraryWidget(widget, size: slot.size, slot: slot) ?? false
            },
            catalogActions: widgetLibraryCatalogActions,
            fileInstaller: widgetFileInstaller,
            catalogState: libraryCatalogState,
            developerModeEnabled: WidgetMarketplacePreferences().developerModeEnabled,
            onOpenDeveloper: { [weak self] in
                self?.widgetDeveloperWindowController.show()
            },
            onPackagesChanged: { [weak self] in
                await self?.reloadPackageRecords()
            }
        )
        Task { [weak self] in await self?.refreshLibraryCatalog() }
    }

    private func currentSettingsForEditing(launchAtLogin: Bool? = nil) -> AppSettings {
        // Already validated when loaded/applied. Opening a window must be a
        // cheap value read, not another system query or full page validation.
        guard let launchAtLogin, launchAtLogin != settings.launchAtLogin else { return settings }
        return AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: launchAtLogin,
            visibleWidgets: settings.visibleWidgets,
            widgetSizes: settings.widgetSizes,
            widgetPlacements: settings.widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: settings.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: settings.activeDashboardPageID,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            packages: packagePresentations
        )
    }

    private func showOnboardingIfNeeded() {
        guard !AppPreferences.shared.bool(forKey: onboardingDefaultsKey) else {
            return
        }
        showOnboarding()
    }

    @objc private func showOnboardingFromMenu() {
        showOnboarding()
    }

    private func showOnboarding() {
        onboardingWindowController?.close()
        let controller = OnboardingWindowController(selections: OnboardingSelections(settings: settings))
        controller.permissionsProvider = { [weak self] in
            PermissionCenter.snapshot(screenshotStatus: self?.screenshots.scanStatus)
        }
        controller.onApplySelections = { [weak self] selections in
            guard let self else { return }
            self.apply(settings: selections.applying(to: self.settings))
        }
        controller.onRequestPermissions = { [weak self] in
            self?.requestPermissionsAndRefresh()
        }
        controller.onOpenCamera = { [weak self] in
            self?.showMirror()
        }
        controller.onOpenPanel = { [weak self] in
            guard let self else { return }
            self.showPanel(on: self.statusItem.button?.window?.screen ?? NSScreen.main)
        }
        controller.onOpenSettings = { [weak self] in
            self?.showSettings()
        }
        controller.onFinish = { [weak self] in
            guard let self else { return }
            AppPreferences.shared.set(true, forKey: self.onboardingDefaultsKey)
        }
        controller.place(on: NSScreen.main)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindowController = controller
    }

    @objc private func quit() {
        logStore.record("Uygulama kapatılıyor")
        NSApp.terminate(nil)
    }

    private func checkForUpdates() {
        guard inlineUpdateDriver.canCheck, updater.canCheckForUpdates else {
            return
        }

        inlineUpdateDriver.setState(.checking)
        logStore.record("Güncelleme kontrolü başladı")

        updateCheckTask?.cancel()
        updateCheckTask = Task { [weak self] in
            guard let self else {
                return
            }
            guard let feedURLString = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
                  let feedURL = URL(string: feedURLString) else {
                inlineUpdateDriver.setState(UpdateState(status: .failed, message: L10n.tr("Güncelleme adresi yapılandırılmamış")))
                logStore.record("Sparkle güncelleme adresi bulunamadı")
                updateSettingsAuxiliaryState()
                return
            }

            let availability = await UpdateFeedChecker.check(url: feedURL)
            guard !Task.isCancelled else {
                return
            }

            switch availability {
            case .available:
                updater.checkForUpdates()
            case let .unavailable(message):
                inlineUpdateDriver.setState(UpdateState(status: .failed, message: message))
                logStore.record("Sparkle güncelleme kaynağı kullanılamıyor: \(message)")
                updateSettingsAuxiliaryState()
            }
        }
    }

    private func openUpdatePage() {
        showSettings(section: .updates)
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else {
            return
        }

        button.image = AppIconPreferences.load().statusSymbol.image()
        button.imagePosition = .imageLeading
        button.title = L10n.tr("W")
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.action = #selector(handleStatusItemClick)
        button.target = self
        AppIconPersonalization.shared.attach(statusItem: statusItem)
    }

    @objc private func handleStatusItemClick() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusItemContextMenu()
        } else if !MenuBarCenterFeature.handleStatusItemClick(optionHeld: NSEvent.modifierFlags.contains(.option)) {
            togglePanelFromStatusItem()
        }
    }

    private func showStatusItemContextMenu() {
        guard let button = statusItem.button else {
            return
        }

        let menu = NSMenu(title: L10n.tr("MacMaxxing"))
        let commands = NSMenuItem(title: L10n.tr("Komut ara…") + (commandPalette.shortcutAvailable ? "  " + (CommandPaletteHotkeyModel.shared.hotkey?.displayString ?? "") : ""), action: #selector(showCommandPalette), keyEquivalent: "")
        commands.target = self
        menu.addItem(commands)
        menu.addItem(.separator())
        for item in TopBarHandleMenuItem.defaultItems {
            if item.action == .quit {
                let welcome = NSMenuItem(title: L10n.tr("Karşılama turunu göster"), action: #selector(showOnboardingFromMenu), keyEquivalent: "")
                welcome.target = self
                welcome.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: welcome.title)
                menu.addItem(welcome)
                menu.addItem(.separator())
            }
            let menuItem = NSMenuItem(
                title: item.title,
                action: #selector(handleStatusItemMenuItem(_:)),
                keyEquivalent: ""
            )
            menuItem.target = self
            menuItem.representedObject = item.action
            menuItem.image = NSImage(systemSymbolName: item.systemImageName, accessibilityDescription: item.title)
            menu.addItem(menuItem)

            if item.action == .widgetLibrary || item.action == .settings {
                menu.addItem(.separator())
            }
        }

        let origin = NSPoint(x: 0, y: button.bounds.minY)
        menu.popUp(positioning: nil, at: origin, in: button)
    }

    @objc private func handleStatusItemMenuItem(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? TopBarHandleMenuAction else {
            return
        }

        guard let button = statusItem.button else {
            return
        }

        handleTopBarMenuAction(action, anchorView: button)
    }

    private func configureNotchPanel() {
        notchPanelController.configure(actions: NotchPanelActions(
            onRefresh: { [weak self] in
                self?.refresh()
            },
            onRequestPermissions: { [weak self] in
                self?.requestPermissionsAndRefresh()
            },
            onSettings: { [weak self] in
                self?.showSettings()
            },
            onClose: { [weak self] in
                self?.closePanel()
            },
            onQuit: { [weak self] in
                self?.quit()
            },
            onFilesDropped: { [weak self] urls in
                self?.handleDroppedFiles(urls)
            },
            onHoverChanged: { [weak self] hovering in
                self?.handlePanelHoverChanged(hovering)
            },
            onWidgetVisibilityChanged: { [weak self] widget, isVisible in
                self?.setWidget(widget, isVisible: isVisible)
            },
            onWidgetSizeChanged: { [weak self] widget, size in
                self?.setWidget(widget, size: size)
            },
            onWidgetPlacementChanged: { [weak self] widget, placements in
                self?.setWidget(widget, placements: placements)
            },
            onOpenWidgetLibrary: { [weak self] slot in
                self?.showWidgetLibrary(targetSlot: slot)
            },
            onSettingsSave: { [weak self] newSettings in
                self?.apply(settings: newSettings)
            },
            onSettingsClose: {},
            onCheckForUpdates: { [weak self] in
                self?.checkForUpdates()
            },
            onOpenUpdate: { [weak self] in
                self?.openUpdatePage()
            },
            onRevealLogs: { [weak self] in
                self?.logStore.reveal()
            }
        ))
    }

    private func configureVideoDownloaderEvents() {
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
    @objc private func startVideoDownloadFromClipboard() {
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

    @objc private func cancelVideoDownload() {
        videoDownloadService.cancel()
        logStore.record("Video indirme iptal edildi")
    }

    @objc private func revealVideoDownload() {
        videoDownloadService.revealLastDownload()
    }

    private func configureTopBarHandle() {
        let profile = ScreenProfileProvider.profile(for: IslandScreenResolver.currentTarget())
        let placement = PanelPlacementResolver.placement(for: profile)
        let controller = TopBarHandleController(
            placement: placement,
            onToggle: { [weak self] anchorView in
                self?.togglePanel(relativeTo: anchorView)
            },
            onMenuAction: { [weak self] action, anchorView in
                self?.handleTopBarMenuAction(action, anchorView: anchorView)
            },
            onFilesDropped: { [weak self] urls in
                self?.handleDroppedFiles(urls)
            },
            onHoverChanged: { [weak self] hovering in
                self?.handleHandleHoverChanged(hovering)
            }
        )
        topBarHandleController = controller
        controller.updateCustomization(
            offsetX: settings.topCapsuleOffsetX,
            offsetY: settings.topCapsuleOffsetY,
            sizePercentage: settings.topCapsuleSizePercentage,
            widthAdjustment: settings.topCapsuleWidthAdjustment,
            on: IslandScreenResolver.currentTarget()
        )
        controller.show(on: IslandScreenResolver.currentTarget())
        if !settings.showsTopBarHandle {
            controller.hide()
        }
    }

    private func configurePersistentMediaPlayer() {
        let profile = ScreenProfileProvider.profile(for: IslandScreenResolver.currentTarget())
        let placement = PanelPlacementResolver.placement(for: profile)
        let controller = PersistentMediaPlayerController(
            placement: placement,
            onTogglePlayback: { [weak self] in
                self?.toggleMediaPlayback()
            },
            onSeekBy: { [weak self] offset in
                self?.seekMedia(by: offset)
            },
            onSeekTo: { [weak self] position in
                self?.seekMedia(to: position)
            },
            onPrevious: { [weak self] in
                self?.sendMediaCommand(.previous)
            },
            onNext: { [weak self] in
                self?.sendMediaCommand(.next)
            },
            onToggleShuffle: { [weak self] in
                self?.sendMediaCommand(.toggleShuffle)
            },
            onToggleRepeat: { [weak self] in
                self?.sendMediaCommand(.toggleRepeat)
            },
            onOpenDashboard: { [weak self] anchorView in
                self?.openPanel(relativeTo: anchorView)
            }
        )
        controller.update(snapshot: nowPlaying)
        persistentMediaPlayerController = controller
        updateTopBarVisibility(on: IslandScreenResolver.currentTarget())
    }

    /// Yüzen ve kilit ekranı oynatıcıları; ayarlardan açılıp kapanır, yalnızca açıkken medya yoklamasını tutar.
    private func configureNowPlayingSurfaces() {
        let coordinator = NowPlayingSurfacesCoordinator(actions: NowPlayingSurfaceActions(
            togglePlayback: { [weak self] in self?.toggleMediaPlayback() },
            previous: { [weak self] in self?.sendMediaCommand(.previous) },
            next: { [weak self] in self?.sendMediaCommand(.next) },
            seekTo: { [weak self] position in self?.seekMedia(to: position) }
        ), powerMetrics: { [weak self] in self?.hostPowerSamples.state.metrics })
        coordinator.onPollingNeedChanged = { [weak self] _ in
            Task { @MainActor in await self?.syncNowPlayingSurfacesHold() }
        }
        nowPlayingSurfaces = coordinator
        coordinator.apply(settings.dashboardAppearance.notchExtras)
        coordinator.update(snapshot: nowPlaying)
    }

    private func syncNowPlayingSurfacesHold() async {
        if nowPlayingSurfaces?.wantsPolling == true {
            try? await widgetCapabilityRegistry.acquire(
                MediaNowPlayingCapability.name, forHostFeature: "nowPlayingSurfaces"
            )
        } else {
            await widgetCapabilityRegistry.release(
                MediaNowPlayingCapability.name, forHostFeature: "nowPlayingSurfaces"
            )
        }
    }

    private func updateTopBarVisibility(on screen: NSScreen?) {
        topBarHandleController?.updatePlacement(for: screen)
        persistentMediaPlayerController?.updatePlacement(for: screen)
        topBarHandleController?.updateCustomization(
            offsetX: settings.topCapsuleOffsetX,
            offsetY: settings.topCapsuleOffsetY,
            sizePercentage: settings.topCapsuleSizePercentage,
            widthAdjustment: settings.topCapsuleWidthAdjustment,
            on: screen
        )
        persistentMediaPlayerController?.updateCustomization(
            offsetX: settings.topCapsuleOffsetX,
            offsetY: settings.topCapsuleOffsetY,
            sizePercentage: settings.topCapsuleSizePercentage,
            widthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            on: screen
        )
        switch TopSurfacePolicy.normalSurface(
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            showsTopBarHandle: settings.showsTopBarHandle
        ) {
        case .capsule:
            topBarHandleController?.hide()
            persistentMediaPlayerController?.show(on: screen)
        case .handle:
            persistentMediaPlayerController?.hide()
            topBarHandleController?.show(on: screen)
        case .none:
            persistentMediaPlayerController?.hide()
            topBarHandleController?.hide()
        }
        applyTopSurfaceSuppression(animated: false)
    }

    private func applyTopSurfaceSuppression(animated: Bool) {
        // Canlı aktivite görünürken çentikteki hap/kapsül onun yerine geçer.
        let hiddenByRule = profiles.isIslandHidden(on: IslandScreenResolver.currentTarget())
        let hidesCapsule = isDashboardOpen || isLiveActivityShowing || isSystemHUDShowing || hiddenByRule
        persistentMediaPlayerController?.setSuppressed(hidesCapsule, animated: animated)
        topBarHandleController?.setSuppressed(hidesCapsule, animated: animated)
        // Ses/parlaklık göstergesi çentiği kullanırken canlı aktivite kenarından taşmasın.
        liveActivityWindowController?.setSuppressed(isDashboardOpen || isSystemHUDShowing || hiddenByRule, animated: animated)
        virtualNotch.setIslandOpen(on: isDashboardOpen ? notchPanelController.windowForChildPanels.screen : nil)
    }

    /// "Adayı gizle" kuralları (tam ekran, uygulama listesi) değişti: açık panel kapanır, yüzeyler gizlenir/geri gelir.
    private func islandHideRulesChanged() {
        if notchPanelController.isVisible, profiles.isIslandHidden(on: IslandScreenResolver.currentTarget()) { closePanel() }
        applyTopSurfaceSuppression(animated: true)
    }

    #if DEBUG
    /// Gerçek ekran kontrolleri için yalnızca debug derlemede paneli dışarıdan açıp kapatır.
    private func configureDebugPanelToggle() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.local.MacMaxxing.debug.togglePanel"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.togglePanel(on: nil)
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.local.MacMaxxing.debug.selectIslandTab"),
            object: nil,
            queue: .main
        ) { notification in
            let name = notification.object as? String
            MainActor.assumeIsolated {
                if let tab = IslandTab.allCases.first(where: { "\($0)" == name }) {
                    IslandModel.shared.select(tab)
                }
            }
        }
        // Gerçek ekran kontrolleri: pencereleri, paleti ve araçları fare/klavye olmadan açar.
        // `open`: "settings[:bölüm]", "palette[:sorgu]", "widgetLibrary". `runCommand`: palet komut kimliği.
        // `setFeature`: "kimlik=on|off". `dumpCommands`: komut listesini geçici klasöre yazar.
        // `scroll`: "0…1" oranı, görünen pencerelerin en büyük kaydırma alanını kaydırır. `closeWindows`: başlıklı pencereleri kapatır.
        // `click`: "x,y" ekran noktası (sol üst orijinli, screencapture ile aynı); o noktadaki pencereye basma/bırakma gönderir.
        for action in ["open", "runCommand", "setFeature", "dumpCommands", "scroll", "closeWindows", "click"] {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.local.MacMaxxing.debug.\(action)"),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let argument = notification.object as? String ?? ""
                MainActor.assumeIsolated {
                    self?.handleDebugAction(action, argument: argument)
                }
            }
        }
    }

    private static func debugLargestScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var best: NSScrollView?
        var stack = [view]
        while let next = stack.popLast() {
            if let scroll = next as? NSScrollView, scroll.frame.height > (best?.frame.height ?? 0),
               (scroll.documentView?.frame.height ?? 0) > scroll.contentView.bounds.height {
                best = scroll
            }
            stack.append(contentsOf: next.subviews)
        }
        return best
    }

    private func handleDebugAction(_ action: String, argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        switch action {
        case "open":
            switch parts.first {
            case "settings":
                let section = SettingsSection.allCases.first { "\($0)" == parts.dropFirst().first } ?? .general
                showSettings(section: section)
            case "palette":
                commandPalette.show(initialQuery: parts.dropFirst().first ?? "")
            case "widgetLibrary":
                showWidgetLibrary()
            default:
                break
            }
        case "runCommand":
            paletteCommands().first { $0.id == argument }?.action()
        case "setFeature":
            let pair = argument.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return }
            FeatureCenter.shared.setEnabled(pair[0], pair[1] == "on")
        case "scroll":
            let fraction = min(max(CGFloat(Double(argument) ?? 0), 0), 1)
            for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled) {
                guard let scrollView = Self.debugLargestScrollView(in: window.contentView),
                      let document = scrollView.documentView else { continue }
                let range = max(document.frame.height - scrollView.contentView.bounds.height, 0)
                let y = document.isFlipped ? range * fraction : range * (1 - fraction)
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        case "closeWindows":
            for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled) {
                window.close()
            }
        case "click":
            // Fare olayını pencerenin kendi `sendEvent` yoluyla verir; Erişilebilirlik izni gerektirmez.
            let numbers = argument.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard numbers.count == 2, let primary = NSScreen.screens.first else { return }
            let screenPoint = NSPoint(x: numbers[0], y: primary.frame.height - numbers[1])
            let candidates = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(screenPoint) }
            guard let window = candidates.max(by: { $0.level.rawValue < $1.level.rawValue }) else { return }
            let local = window.convertPoint(fromScreen: screenPoint)
            let time = ProcessInfo.processInfo.systemUptime
            let events: [(NSEvent.EventType, Float)] = [(.leftMouseDown, 1), (.leftMouseUp, 0)]
            for (type, pressure) in events {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: local, modifierFlags: [], timestamp: time,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: pressure
                ) else { continue }
                window.sendEvent(event)
            }
        case "dumpCommands":
            // Pano kayıtları kullanıcı verisidir; dosyaya yazılmaz.
            let lines = paletteCommands().filter { !$0.id.hasPrefix("clipboard-") }
                .map { "\($0.id)\t\($0.title)\t\($0.subtitle)" }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("macmaxxing-debug-commands.txt")
            try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        default:
            break
        }
    }
    #endif

    private func configureLiveActivities() {
        let controller = LiveActivityWindowController()
        controller.onOpen = { [weak self] screen in
            self?.togglePanel(on: screen)
        }
        controller.onShowingChanged = { [weak self] showing in
            guard let self else { return }
            self.isLiveActivityShowing = showing
            self.applyTopSurfaceSuppression(animated: true)
        }
        liveActivityWindowController = controller
        applyLiveActivityPreferences()
    }

    /// Ayarlardaki çentik ekstralarına göre kaynakları ve sunumu başlatır/durdurur.
    private func applyLiveActivityPreferences() {
        let preferences = settings.dashboardAppearance.notchExtras
        liveActivitySources.apply(preferences: preferences)
        if preferences.liveActivitiesEnabled {
            liveActivityWindowController?.start()
        } else {
            liveActivityWindowController?.stop()
        }
    }

    private func handleTopBarMenuAction(_ action: TopBarHandleMenuAction, anchorView: NSView) {
        switch action {
        case .openPanel:
            togglePanel(relativeTo: anchorView)
        case .refresh:
            refresh()
        case .widgetLibrary:
            showWidgetLibrary()
        case .scratchpad:
            ScratchpadController.shared.show()
        case .settings:
            showSettings()
        case .quit:
            quit()
        }
    }

    private func configureTimer() {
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

    private func configureClipboardPolling() {
        // Capture runs inside the `clipboard.history` capability. The command palette holds it as
        // host feature "commandPalette" (acquireFamilyTwoHostHolds), so it keeps capturing after the
        // widget is removed.
        clipboardTimer?.invalidate()
        clipboardTimer = nil
    }

    private func configureScreenshotShelf() {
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

    private func configureScreenObservers() {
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

    private func configureWidgetPackageObserver() {
        widgetPackageObserver = NotificationCenter.default.addObserver(
            forName: .macMaxxingWidgetPackagesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                await self?.reloadPackageRecords()
            }
        }
        settingsImportObserver = NotificationCenter.default.addObserver(
            forName: .macMaxxingSettingsDidImport,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Runs after the import's own apply(settings:) of the reloaded settings.
            Task { @MainActor in
                guard let self, self.packageConsentGate.isReady else { return }
                await self.runPackageMigration()
            }
        }
    }

    // MARK: Package widgets

    private func configurePackageWidgets() {
        notchPanelController.packageHost = packageWidgetHost
        IslandModel.shared.shelf = LiveFileShelfService(store: fileShelfStore)
        IslandModel.shared.onShelfChanged = { [weak self] in self?.familyTwoCapabilities?.files.changed() }
        IslandModel.shared.onHomeLayoutChanged = { [weak self] in self?.syncPackageWidgetHost() }
        IslandModel.shared.onRequestHomeEditing = { [weak self] in
            guard let self else { return }
            self.notchPanelController.showDashboard()
            self.showPanel(on: nil)
            DispatchQueue.main.async { IslandModel.shared.beginEditingHome() }
        }
        settingsWindowController.packageHost = packageWidgetHost
        widgetDeveloperWindowController.configure(store: widgetPackageStore, host: packageWidgetHost)
        // Delivered on the next run loop turn: `$offers` fires before the property changes.
        updateOffersObservation = widgetUpdateService.$offers
            .receive(on: RunLoop.main)
            .sink { [weak self] offers in
                WidgetLibraryUpdateBadge.shared.count = offers.count
                self?.pushLibraryUpdate()
            }
        catalogChangeObserver = NotificationCenter.default.addObserver(
            forName: .macMaxxingWidgetCatalogDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refreshLibraryCatalog() }
        }
        packageWidgetHost.onSettingsChange = { [weak self] values in
            guard let self else { return }
            self.apply(settings: self.settings.replacingPackageState(packageWidgetSettings: values))
        }
        Task { [weak self] in
            guard let self else { return }
            await registerWidgetCapabilities()
            capabilityPermissionCategories = await widgetCapabilityRegistry.permissionCategories()
            packageWidgetHost.onReviewPermissions = { [weak self] id in
                guard let self,
                      let record = self.packageRecords.first(where: { $0.envelope.manifest.id == id }),
                      let request = self.packageConsentGate.requestForAdding(record.envelope.manifest, origin: record.origin) else { return }
                self.packageConsentPresenter.present(request) { self.packageConsentGate.approve(request) }
            }
            packageWidgetHost.resync()
            if let directory = BundledWidgetPackages.defaultDirectory {
                await BundledWidgetPackages.installMissing(
                    store: widgetPackageStore,
                    removedByUser: settings.removedBundledPackages,
                    placedPackages: Set(
                        (settings.dashboardPages.flatMap(\.visibleWidgets) + settings.visibleWidgets).compactMap(\.packageID)
                    ),
                    directory: directory,
                    approvingFirstInstallsIn: widgetPermissionStore
                )
            }
            if let directory = BundledWidgetPackages.migrationDirectory {
                migrationSetEnvelopes = BundledWidgetPackages.migrationSet(directory: directory)
                // Installed official packages from the migration set follow the app, like bundled ones.
                await BundledWidgetPackages.installMissing(
                    store: widgetPackageStore,
                    removedByUser: [],
                    directory: directory,
                    upgradeOnly: true
                )
            }
            // Launch order: installMissing → migration → host binding (reloadPackageRecords syncs it).
            await runPackageMigration()
            await startWidgetCatalog()
            // Host features hold their capabilities only now: the migration has seeded their configs.
            await acquireFamilyTwoHostHolds()
        }
    }

    /// Replaces built-in widgets with their packages (and drops retired ones) through
    /// `PackageMigrationTable`, then binds the host to the installed packages.
    private func runPackageMigration() async {
        let before = settings
        let migrated = await PackageMigrationRunner.run(
            settings: settings,
            store: settingsStore,
            packageStore: widgetPackageStore,
            permissions: widgetPermissionStore,
            migrationDirectory: BundledWidgetPackages.migrationDirectory
                ?? Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/MigrationWidgets", isDirectory: true),
            capabilityConfigs: capabilityConfigStore,
            log: { [logStore] line in
                NSLog("%@", line)
                logStore.record(line)
            }
        )
        if migrated != before {
            // A change the user made while the migration awaited installs is kept: the migrated
            // rows are applied again to the current settings (migratingBuiltIns is idempotent).
            let done = settingsStore.migratedLegacyWidgets
            apply(settings: settings == before
                ? migrated
                : settings.migratingBuiltIns(PackageMigrationTable.entries.filter { done.contains($0.legacyRawValue) }) { NSLog("%@", $0) })
            logStore.record("Yerleşik widget'lar paket widget'larına taşındı")
        }
        // The migration may have seeded the Keep Awake config: start its rules engine now.
        configureAwakeAutomation()
        await systemAwakeCapability?.restoreRuleHold()
        await reloadPackageRecords()
    }

    /// Adds a library widget; a migration-set package is installed from the app first.
    private func addLibraryWidget(_ widget: DashboardWidgetID, size: AppWidgetSize, slot: DashboardLayoutSlot? = nil) -> Bool {
        let place: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            if let slot { return self.setWidget(widget, in: slot) }
            return self.setWidget(widget, isVisible: true, insertionSize: size)
        }
        guard let id = widget.packageID,
              !packageRecords.contains(where: { $0.envelope.manifest.id == id }),
              migrationSetEnvelopes.contains(where: { $0.manifest.id == id }),
              let directory = BundledWidgetPackages.migrationDirectory else {
            return place()
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await BundledWidgetPackages.installFromMigrationSet(id, store: widgetPackageStore, directory: directory)
                await reloadPackageRecords()
                _ = place()
            } catch {
                logStore.record("Widget paketi kurulamadı: \(id.rawValue) \(error.localizedDescription)")
            }
        }
        return true
    }

    /// The single place host capabilities are registered. It runs before bundled installs,
    /// because the store rejects packages whose capabilities are not registered.
    private func registerWidgetCapabilities() async {
        let systemHealth = SystemHealthCapability()
        packageWidgetHost.officialSources.systemHealth = systemHealth
        let capabilities: [any WidgetCapability] = [systemHealth]
        for capability in capabilities {
            await widgetCapabilityRegistry.register(capability)
        }
        for capability in makeCommandPowerAwakeCapabilities() {
            await widgetCapabilityRegistry.register(capability)
        }
        // Camera and Teleprompter (Task 13): the windows stay in the host.
        let camera = CameraStudioCapability(control: LiveCameraStudioControl(
            open: { [weak self] in self?.showMirror() },
            startRecording: { [weak self] in
                self?.showMirror()
                self?.mirrorWindowController.startRecordingWhenReady()
            },
            isRecording: { [weak self] in self?.mirrorWindowController.isRecording ?? false }
        ))
        cameraStudioCapability = camera
        mirrorWindowController.onRecordingChanged = { [weak camera] in camera?.notifyChanged() }
        await widgetCapabilityRegistry.register(camera)
        packageWidgetHost.officialSources.camera = camera
        let teleprompter = TeleprompterCapability(control: LiveTeleprompterControl(
            controller: { [unowned self] in self.preparedTeleprompterWindowController() },
            openEditor: { [weak self] in self?.showTeleprompter() }
        ))
        teleprompterCapability = teleprompter
        await widgetCapabilityRegistry.register(teleprompter)
        packageWidgetHost.officialSources.teleprompter = teleprompter
        // Video Downloader (Task 14): yt-dlp and FFmpeg run behind the capability.
        let video = VideoDownloadCapability(downloader: videoDownloadService, content: packageWidgetHost.content)
        videoDownloadCapability = video
        await widgetCapabilityRegistry.register(video)
        packageWidgetHost.officialSources.video = video
        // Sony Headphones and Secure Shelf (Task 15). Sony's connection starts in the capability's start().
        let sony = SonyHeadphonesCapability(control: LiveSonyHeadphonesControl())
        await widgetCapabilityRegistry.register(sony)
        packageWidgetHost.officialSources.sony = sony
        let secureShelf = SecureShelfCapability(vault: LiveSecureShelfVault(), content: packageWidgetHost.content)
        await widgetCapabilityRegistry.register(secureShelf)
        packageWidgetHost.officialSources.secureShelf = secureShelf
        for capability in makeFamilyTwoCapabilities().all {
            await widgetCapabilityRegistry.register(capability)
        }
        // Planning family (Task 11).
        let calendarCapability = CalendarEventsCapability()
        let remindersCapability = RemindersCapability()
        let planningCapabilities: [any WidgetCapability] = [calendarCapability, remindersCapability]
        packageWidgetHost.officialSources.calendar = calendarCapability
        packageWidgetHost.officialSources.reminders = remindersCapability
        for capability in planningCapabilities {
            await widgetCapabilityRegistry.register(capability)
        }
        // Official status family (Task 12).
        let contentStore = packageWidgetHost.content
        let githubCapability = GitHubNotificationsCapability()
        let aiUsageCapability = AIUsageCapability()
        packageWidgetHost.officialSources.github = githubCapability
        packageWidgetHost.officialSources.aiUsage = aiUsageCapability
        let statusCapabilities: [any WidgetCapability] = [
            DeviceBatteriesCapability(),
            TimeMachineCapability(),
            LocalServersCapability(registerHandle: { url in
                await MainActor.run {
                    contentStore.register(.file(url), owner: .capability(LocalServersCapability.name))
                }
            }),
            NetworkHealthCapability(),
            githubCapability,
            aiUsageCapability
        ]
        for capability in statusCapabilities {
            await widgetCapabilityRegistry.register(capability)
        }
        packageWidgetHost.officialSources.deviceBatteries = statusCapabilities.compactMap { $0 as? DeviceBatteriesCapability }.first
        packageWidgetHost.officialSources.timeMachine = statusCapabilities.compactMap { $0 as? TimeMachineCapability }.first
        packageWidgetHost.officialSources.localServers = statusCapabilities.compactMap { $0 as? LocalServersCapability }.first
        packageWidgetHost.officialSources.networkHealth = statusCapabilities.compactMap { $0 as? NetworkHealthCapability }.first
        // Weather and Focus Timer (phase 4a). The timer service lives for the whole app run, widget or not.
        await widgetCapabilityRegistry.register(WeatherCapability(locator: CoreLocationWeatherLocator()))
        await widgetCapabilityRegistry.register(FocusTimerCapability())
        await widgetCapabilityRegistry.register(WindowLayoutCapability(control: LiveWindowLayoutControl()))
        await widgetCapabilityRegistry.register(ScreenRecorderCapability(control: LiveScreenRecorderControl(addToShelf: { [weak self] in self?.addToFileShelf(urls: $0) })))
        await widgetCapabilityRegistry.register(NotesScratchpadCapability(content: packageWidgetHost.content))
        await widgetCapabilityRegistry.register(DevToolsCapability(content: packageWidgetHost.content))
        await widgetCapabilityRegistry.register(FilesArchiveCapability(content: packageWidgetHost.content))
        // The status capsule shows power, so it needs the power samples whatever widgets exist.
        try? await widgetCapabilityRegistry.acquire(PowerMetricsCapability.name, forHostFeature: "capsule")
        await systemAwakeCapability?.restoreRuleHold()
    }

    /// Commands, power, Keep Awake and system controls (phase 2, tasks 5-7).
    private func makeCommandPowerAwakeCapabilities() -> [any WidgetCapability] {
        let host = packageWidgetHost
        let commands = AppCommandClosures(
            onRefresh: { [weak self] in self?.refresh() },
            onOpenPermissions: { [weak self] in self?.requestPermissionsAndRefresh() },
            onOpenWidgetLibrary: { [weak self] in self?.showWidgetLibrary() },
            onOpenSettings: { [weak self] in self?.showSettings() },
            onQuit: { [weak self] in self?.quit() }
        )
        let content = host.content
        let processIcons = WorkspaceProcessIcons(
            register: { image in content.register(.image(image), owner: .capability(PowerProcessesCapability.name)) },
            revoke: { content.revoke(owner: .capability(PowerProcessesCapability.name)) }
        )
        let registry = widgetCapabilityRegistry
        let awake = SystemAwakeCapability(
            controller: AwakeSessionClosures(
                onStatus: { [weak self] in self?.awakeSessionStatus ?? .inactive },
                onActivate: { [weak self] minutes, indefinite in self?.activateAwakeSession(minutes: minutes, indefinite: indefinite) },
                onDeactivate: { [weak self] in self?.stopAwakeControl(reason: .manual) },
                onOptionsChanged: { [weak self] in self?.awakeOptionsChanged() }
            ),
            configs: capabilityConfigStore,
            holdRules: { wanted in
                if wanted {
                    try? await registry.acquire(SystemAwakeCapability.name, forHostFeature: SystemAwakeCapability.hostFeature)
                } else {
                    await registry.release(SystemAwakeCapability.name, forHostFeature: SystemAwakeCapability.hostFeature)
                }
            }
        )
        systemAwakeCapability = awake
        host.officialSources.awake = awake
        let systemControls = SystemControlsCapability()
        let powerMetrics = PowerMetricsCapability(samples: hostPowerSamples)
        let powerProcesses = PowerProcessesCapability(samples: hostPowerSamples, icons: processIcons)
        let networkAppIcons = WorkspaceBundleIcons(
            register: { image in content.register(.image(image), owner: .capability(NetworkAppsCapability.name)) },
            revoke: { content.revoke(owner: .capability(NetworkAppsCapability.name)) }
        )
        let networkApps = NetworkAppsCapability(icons: networkAppIcons)
        let networkControl = NetworkControlCapability(engine: NetworkGuardEngine())
        host.officialSources.systemControls = systemControls
        host.officialSources.powerMetrics = powerMetrics
        host.officialSources.powerProcesses = powerProcesses
        return [
            awake,
            systemControls,
            AppCommandsCapability(handler: commands, notifyInstances: { [weak host] in host?.notifyAllInstancesVisible() }),
            AppOpenCapability(resolveFile: { [weak host] handle, instance in
                guard let host, let instance else { return nil }
                return host.contentResolver(for: instance).fileURL(for: handle)
            }),
            powerMetrics,
            powerProcesses,
            networkApps,
            networkControl
        ]
    }

    // MARK: Phase 2, family 2 capabilities (clipboard, screenshots)

    private func makeFamilyTwoCapabilities() -> FamilyTwoCapabilities {
        if let familyTwoCapabilities { return familyTwoCapabilities }
        let content = packageWidgetHost.content
        let clipboard = ClipboardHistoryCapability(
            service: LiveClipboardHistoryService(
                store: clipboardHistoryStore,
                isActive: { [weak self] in self?.isTerminating == false },
                copyItem: { [weak self] id in self?.copyClipboardItem(id: id) ?? false },
                copyLatestItem: { [weak self] in self?.copyLatestClipboardItem() }
            ),
            content: content,
            configStore: capabilityConfigStore,
            ticker: .shared
        )
        clipboard.onChange = { [weak self] in self?.render() }
        let screenshots = ScreenshotsHistoryCapability(
            service: LiveScreenshotHistoryService(hooks: .init(
                snapshot: { [weak self] in self?.screenshots ?? ScreenshotHistorySnapshot(items: [], scanStatus: .loading) },
                shelfEnabled: { [weak self] in self?.settings.screenshotShelfEnabled ?? false },
                refresh: { [weak self] in await self?.refreshScreenshots() },
                preview: { [weak self] path in self?.screenshotShelfController.showPreview(path: path) },
                trash: { [weak self] path in await self?.deleteScreenshot(path: path) ?? false },
                openShelfSettings: { [weak self] in self?.showSettings(section: .behavior) }
            )),
            content: content,
            watcher: .shared
        )
        let media = MediaNowPlayingCapability(
            service: LiveMediaNowPlayingService(hooks: .init(
                togglePlayPause: { [weak self] in self?.toggleMediaPlayback() },
                command: { [weak self] command in self?.sendMediaCommand(command) },
                skip: { [weak self] seconds in self?.seekMedia(by: seconds) },
                seek: { [weak self] position in self?.seekMedia(to: position) }
            )),
            content: content
        )
        media.onReading = { [weak self] reading in
            // An optimistic transport update is newer than a reading taken before it.
            guard let self, self.pendingMediaState == nil, self.mediaCommandTask == nil, self.nowPlaying != reading else { return }
            self.nowPlaying = reading
            self.render()
        }
        packageWidgetHost.officialSources.media = media
        packageWidgetHost.officialSources.clipboard = clipboard
        packageWidgetHost.officialSources.screenshots = screenshots
        let files = FilesShelfCapability(service: LiveFileShelfService(store: fileShelfStore), content: content)
        files.onChange = { [weak self] in self?.render() }
        packageWidgetHost.officialSources.files = files
        let family = FamilyTwoCapabilities(clipboard: clipboard, screenshots: screenshots, media: media, files: files)
        familyTwoCapabilities = family
        return family
    }

    /// Features that need a capability without any placed widget (plan decision 8, Review Focus 3).
    private func acquireFamilyTwoHostHolds() async {
        try? await widgetCapabilityRegistry.acquire(
            ClipboardHistoryCapability.name, forHostFeature: FamilyTwoCapabilities.commandPaletteFeature
        )
        await syncScreenshotShelfHold()
        await syncPersistentPlayerHold()
        await syncNowPlayingSurfacesHold()
        // Drops on the top bar or panel and the command palette fill the file shelf through `files.shelf`.
        for feature in [FamilyTwoCapabilities.topBarDropFeature, FamilyTwoCapabilities.commandPaletteFeature] {
            try? await widgetCapabilityRegistry.acquire(FilesShelfCapability.name, forHostFeature: feature)
        }
    }

    /// Dropped `.mxwidget` files go to the widget installer; every other file keeps going to the shelf.
    private func handleDroppedFiles(_ urls: [URL]) {
        let widgetFiles = urls.filter(WidgetFileInstaller.isWidgetFile)
        let others = urls.filter { !WidgetFileInstaller.isWidgetFile($0) }
        if !others.isEmpty { addToFileShelf(urls: others) }
        installWidgetFiles(widgetFiles)
    }

    /// Shows the Widget Library (it hosts the consent sheet) and queues the files one after another.
    private func installWidgetFiles(_ urls: [URL]) {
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
    private func addToFileShelf(urls: [URL]) {
        if let files = familyTwoCapabilities?.files {
            files.hostAdd(urls: urls)
        } else {
            fileShelfStore.add(urls: urls)
            render()
        }
        IslandModel.shared.noteDroppedShelfFiles(urls)  // "Az önce eklendi" eylem şeridi
    }

    private func addToFileShelf(text: String) {
        if let files = familyTwoCapabilities?.files {
            files.hostAdd(text: text)
        } else {
            fileShelfStore.add(text: text)
            render()
        }
    }

    /// The persistent player is fed by `media.nowPlaying` while it is kept visible.
    private func syncPersistentPlayerHold() async {
        if settings.keepsMediaPlayerVisible {
            try? await widgetCapabilityRegistry.acquire(
                MediaNowPlayingCapability.name, forHostFeature: FamilyTwoCapabilities.persistentPlayerFeature
            )
        } else {
            await widgetCapabilityRegistry.release(
                MediaNowPlayingCapability.name, forHostFeature: FamilyTwoCapabilities.persistentPlayerFeature
            )
        }
    }

    /// The floating shelf and the system thumbnail replacement keep `screenshots.history` running
    /// while `screenshotShelfEnabled`, with or without a Screenshot Shelf widget.
    private func syncScreenshotShelfHold() async {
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

    private func reloadPackageRecords() async {
        do {
            packageRecords = try await widgetPackageStore.installedEnvelopes()
        } catch {
            logStore.record("Widget paketleri okunamadı: \(error.localizedDescription)")
        }
        let presentations = Dictionary(
            packageRecords.map { ($0.envelope.manifest.id, $0.envelope.manifest.presentation) },
            uniquingKeysWith: { first, _ in first }
        )
        if presentations != packagePresentations {
            packagePresentations = presentations
            // Stored package sizes were sanitized without the package's declared sizes.
            apply(settings: sanitizedForInstalledPackages(settings))
        }
        syncPackageWidgetHost()
        pushLibraryUpdate()
    }

    private func refreshLibraryCatalog() async {
        libraryCatalogSnapshot = await widgetCatalogClient.snapshot()
        pushLibraryUpdate()
    }

    private var libraryCatalogState: WidgetLibraryCatalogState {
        WidgetLibraryCatalogState(snapshot: libraryCatalogSnapshot)
    }

    private func pushLibraryUpdate() {
        widgetLibraryWindowController.update(
            settings: currentSettingsForEditing(),
            packages: libraryPackageItems,
            catalogState: libraryCatalogState
        )
    }

    /// Empty until capability registration finished, so no package is placed before the
    /// consent gate knows which capabilities need a grant.
    private var libraryPackageItems: [WidgetLibraryPackageItem] {
        guard packageConsentGate.isReady else { return [] }
        return WidgetLibraryPackageItem.items(
            from: packageRecords,
            migrationSet: migrationSetEnvelopes,
            catalog: libraryCatalogSnapshot,
            offers: widgetUpdateService.offers,
            revocation: { [widgetRevocationGate] id, version in widgetRevocationGate.revocation(for: id, version: version) }
        )
    }

    private func syncPackageWidgetHost() {
        packageWidgetHost.sync(
            pages: settings.dashboardPages + homeHostPages(),
            records: packageRecords,
            settings: settings.packageWidgetSettings
        )
    }

    /// Ana sekmedeki paket widgetları için sahte bir sayfa: çalıştırıcı bu örnekleri de çalıştırır.
    private func homeHostPages() -> [DashboardPage] {
        let widgets = IslandModel.shared.homeLayout.packageIDs.map { DashboardWidgetID.package($0) }
        guard !widgets.isEmpty else { return [] }
        return [DashboardPage(
            id: IslandHomeLayout.hostPageID,
            name: L10n.tr("Ana ekran"),
            visibleWidgets: widgets,
            widgetSizes: [:],
            widgetPlacements: [:],
            canvasSize: settings.canvasSize
        )]
    }

    private func sanitizedForInstalledPackages(_ settings: AppSettings) -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: settings.visibleWidgets,
            widgetSizes: settings.widgetSizes,
            widgetPlacements: settings.widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: settings.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: settings.activeDashboardPageID,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            packages: packagePresentations
        )
    }

    private func apply(settings requestedSettings: AppSettings) {
        let previousSettings = settings
        // A package tile moved to another page keeps its settings and storage (plan decision 9).
        let relocation = PackageInstanceRelocation.relocatingMovedSettings(previous: previousSettings, next: requestedSettings)
        packageWidgetHost.relocate(relocation.moves)
        let newSettings = relocation.settings.seedingNewMigratedPackageInstances(previous: previousSettings)
        guard previousSettings != newSettings else { return }
        let appliedSettings = newSettings
        settings = appliedSettings
        if previousSettings.launchAtLogin != appliedSettings.launchAtLogin {
            launchAtLoginService.setEnabled(appliedSettings.launchAtLogin)
        }
        settingsStore.save(appliedSettings)
        if previousSettings.screenshotShelfEnabled != appliedSettings.screenshotShelfEnabled
            || previousSettings.screenshotShelfReplacesSystemThumbnail != appliedSettings.screenshotShelfReplacesSystemThumbnail {
            configureScreenshotShelf()
        }
        if previousSettings.screenshotShelfEnabled != appliedSettings.screenshotShelfEnabled {
            Task { await syncScreenshotShelfHold() }
        }
        if previousSettings.keepsMediaPlayerVisible != appliedSettings.keepsMediaPlayerVisible {
            Task { await syncPersistentPlayerHold() }
        }
        if previousSettings.notchHiderEnabled != appliedSettings.notchHiderEnabled {
            synchronizeNotchHiderPreference()
        }
        if previousSettings.dashboardAppearance.notchExtras.systemHUDEnabled != appliedSettings.dashboardAppearance.notchExtras.systemHUDEnabled {
            systemHUDService.setEnabled(appliedSettings.dashboardAppearance.notchExtras.systemHUDEnabled)
        }
        logStore.record("Ayarlar kaydedildi")
        if previousSettings.theme != appliedSettings.theme {
            NSApp.appearance = appearance(for: appliedSettings.theme)
        }
        notchPanelController.updateSettings(currentSettingsForEditing())
        widgetLibraryWindowController.update(
            settings: currentSettingsForEditing(),
            packages: libraryPackageItems
        )
        updateSettingsAuxiliaryState()
        if previousSettings.refreshIntervalSeconds != appliedSettings.refreshIntervalSeconds {
            configureTimer()
        }
        updateTopBarVisibility(on: IslandScreenResolver.currentTarget())
        applyLiveActivityPreferences()
        nowPlayingSurfaces?.apply(appliedSettings.dashboardAppearance.notchExtras)

        // The package host draws the new layout; render() syncs it.
        render()
    }

    private func preview(settings newSettings: AppSettings) {
        notchPanelController.previewSettings(newSettings)
        topBarHandleController?.updateCustomization(
            offsetX: newSettings.topCapsuleOffsetX,
            offsetY: newSettings.topCapsuleOffsetY,
            sizePercentage: newSettings.topCapsuleSizePercentage,
            widthAdjustment: newSettings.topCapsuleWidthAdjustment,
            on: IslandScreenResolver.currentTarget()
        )
        persistentMediaPlayerController?.updateCustomization(
            offsetX: newSettings.topCapsuleOffsetX,
            offsetY: newSettings.topCapsuleOffsetY,
            sizePercentage: newSettings.topCapsuleSizePercentage,
            widthAdjustment: newSettings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: newSettings.mediaPlayerOpacity,
            on: IslandScreenResolver.currentTarget()
        )
    }

    /// False when an added widget found no free cell (nothing changed).
    @discardableResult
    private func setWidget(
        _ widget: DashboardWidgetID,
        isVisible: Bool,
        insertionSize: AppWidgetSize? = nil
    ) -> Bool {
        guard let updatedSettings = DashboardWidgetVisibilityEdit.apply(
            to: settings,
            widget: widget,
            isVisible: isVisible,
            insertionSize: insertionSize,
            packages: packagePresentations,
            origin: { [packageRecords] id in packageRecords.first { $0.envelope.manifest.id == id }?.origin }
        ) else {
            return false
        }
        apply(settings: updatedSettings)
        return true
    }

    private func setWidget(_ widget: DashboardWidgetID, size: AppWidgetSize) {
        guard WidgetCatalog.isDashboardCanvasWidget(widget) else {
            return
        }
        guard WidgetCatalog.allowedSizes(for: widget, canvasSize: settings.canvasSize, packages: packagePresentations)
            .contains(size) else {
            return
        }

        var widgetSizes = settings.widgetSizes
        widgetSizes[widget] = size
        let updatedSettings = AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: settings.visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: settings.widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: settings.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: settings.activeDashboardPageID,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            preferredWidget: widget,
            packages: packagePresentations
        )
        apply(settings: updatedSettings)
    }

    /// Puts `widget` into a locked template's slot, replacing whatever stands there.
    /// False when the template or slot is gone or the widget has no matching size (nothing changed).
    @discardableResult
    private func setWidget(_ widget: DashboardWidgetID, in slot: DashboardLayoutSlot) -> Bool {
        guard let template = DashboardLayoutTemplateCatalog.template(id: settings.dashboardTemplateID),
              template.slots.contains(slot),
              WidgetCatalog.allowedSizes(for: widget, packages: packagePresentations).contains(slot.size) else {
            return false
        }

        var visibleWidgets = settings.visibleWidgets
        var widgetSizes = settings.widgetSizes
        var widgetPlacements = settings.widgetPlacements

        if let replacedWidget = visibleWidgets.first(where: {
            $0 != widget && widgetPlacements[$0] == slot.placement
        }) {
            visibleWidgets.removeAll { $0 == replacedWidget }
            widgetPlacements.removeValue(forKey: replacedWidget)
        }
        if !visibleWidgets.contains(widget) {
            visibleWidgets.append(widget)
        }
        widgetSizes[widget] = slot.size
        widgetPlacements[widget] = slot.placement

        let updatedSettings = AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: template.id,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: settings.activeDashboardPageID,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            preferredWidget: widget,
            packages: packagePresentations
        )
        apply(settings: updatedSettings)
        return true
    }

    private func setWidget(_ widget: DashboardWidgetID, placements: [DashboardWidgetID: AppWidgetPlacement]) {
        let updatedSettings = AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: settings.visibleWidgets,
            widgetSizes: settings.widgetSizes,
            widgetPlacements: placements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: settings.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: settings.activeDashboardPageID,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            preferredWidget: widget,
            packages: packagePresentations
        )
        apply(settings: updatedSettings)
    }

    /// SIGTERM / SIGINT skip `applicationWillTerminate`: put back the system settings the app changed, then exit.
    /// Idempotent.
    private func installTerminationSignalHandlers() {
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

    private func configureLaunchAtLoginStatus() {
        launchAtLoginService.onStatusChanged = { [weak self] enabled in
            guard let self, self.settings.launchAtLogin != enabled else { return }
            // Merge only this field into the latest settings, never an old
            // snapshot captured before a slow system operation.
            self.settings = self.currentSettingsForEditing(launchAtLogin: enabled)
            self.settingsStore.save(self.settings)
            self.settingsWindowController.updateLaunchAtLoginStatus(enabled, settings: self.settings)
        }
        launchAtLoginService.onError = { [weak self] error in
            self?.showLaunchAtLoginError(error)
        }
        if AppPreferences.shared.bool(forKey: "firstLaunchLoginSetupPending") {
            AppPreferences.shared.removeObject(forKey: "firstLaunchLoginSetupPending")
            launchAtLoginService.setEnabled(settings.launchAtLogin, force: true)
        } else {
            launchAtLoginService.refresh()
        }
    }

    private func showLaunchAtLoginError(_ error: Error) {
        logStore.record("Otomatik başlatma hatası: \(error.localizedDescription)")
        SettingsNoticeStore.shared.message = L10n.tr("Otomatik başlatma ayarlanamadı") + "\n" +
            L10n.tr("macOS bu ayarı şu anda kabul etmedi. Uygulama normal çalışmaya devam eder.\n\n\(error.localizedDescription)")
    }

    private func toggleMediaPlayback() {
        guard let snapshot = nowPlaying, mediaCommandTask == nil else {
            return
        }

        let command: SystemMediaControlService.Command
        let optimisticState: NowPlayingState?
        switch snapshot.state {
        case .playing:
            command = .pause
            optimisticState = .paused
        case .paused:
            command = .play
            optimisticState = .playing
        case .unknown:
            command = .playPause
            // Durumu henüz okuyamadığımız tarayıcı oturumlarında ilk tıklamayı
            // "oynat" kabul et; böylece düğme anında duraklat simgesine dönüşür.
            optimisticState = .playing
        case .unavailable:
            return
        }

        if let optimisticState {
            pendingMediaState = optimisticState
            nowPlaying = NowPlayingSnapshot(
                state: optimisticState,
                title: snapshot.title,
                artist: snapshot.artist,
                appName: snapshot.appName,
                albumTitle: snapshot.albumTitle,
                artworkData: snapshot.artworkData,
                elapsedTime: snapshot.elapsedTime,
                duration: snapshot.duration,
                sourceURL: snapshot.sourceURL,
                queueItems: snapshot.queueItems,
                isFavorite: snapshot.isFavorite
            )
            render()
        }
        sendMediaCommand(
            command,
            rollbackSnapshot: snapshot,
            expectedState: optimisticState
        )
    }

    private func sendMediaCommand(
        _ command: SystemMediaControlService.Command,
        rollbackSnapshot: NowPlayingSnapshot? = nil,
        expectedState: NowPlayingState? = nil
    ) {
        guard mediaCommandTask == nil else {
            return
        }

        let preferredAppName = nowPlaying?.appName
        let browserControlsEnabled = settings.browserMediaControlsEnabled
        mediaCommandTask = Task { [weak self] in
            let didSend = await Task.detached(priority: .userInitiated) {
                SystemMediaControlService.send(
                    command,
                    preferredAppName: preferredAppName,
                    browserControlsEnabled: browserControlsEnabled
                )
            }.value

            guard let self, !Task.isCancelled else {
                return
            }

            if !didSend {
                if let rollbackSnapshot {
                    self.nowPlaying = rollbackSnapshot
                }
                self.pendingMediaState = nil
                self.logStore.record("Medya komutu uygulanamadı")
                self.mediaCommandTask = nil
                self.render()
                if SystemMediaControlService.seekOffset(for: command) != nil,
                   let browserName = SystemMediaControlService.preferredBrowserForTimelineControl(
                       command: command,
                       preferredAppName: preferredAppName,
                       browserControlsEnabled: browserControlsEnabled
                   ) {
                    self.showBrowserSeekPermissionHelp(browserName: browserName)
                }
                return
            }

            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else {
                return
            }
            var confirmedSnapshot = await Task.detached(priority: .utility) {
                SharedNowPlayingProvider.shared.read(forceFresh: true)
            }.value
            if let expectedState,
               confirmedSnapshot?.state != expectedState {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else {
                    return
                }
                confirmedSnapshot = await Task.detached(priority: .utility) {
                    SharedNowPlayingProvider.shared.read(forceFresh: true)
                }.value
            }
            guard !Task.isCancelled else {
                return
            }
            if let confirmedSnapshot,
               expectedState == nil || confirmedSnapshot.state == expectedState {
                self.nowPlaying = confirmedSnapshot
            }
            self.pendingMediaState = nil
            self.mediaCommandTask = nil
            self.render()
        }
    }

    private func seekMedia(to position: TimeInterval) {
        guard mediaCommandTask == nil,
              position.isFinite,
              position >= 0,
              let snapshot = nowPlaying,
              let duration = snapshot.duration,
              duration.isFinite,
              duration > 0
        else {
            return
        }

        let target = min(position, duration)
        nowPlaying = NowPlayingSnapshot(
            state: snapshot.state,
            title: snapshot.title,
            artist: snapshot.artist,
            appName: snapshot.appName,
            albumTitle: snapshot.albumTitle,
            artworkData: snapshot.artworkData,
            elapsedTime: target,
            duration: duration,
            sourceURL: snapshot.sourceURL,
            queueItems: snapshot.queueItems,
            isFavorite: snapshot.isFavorite
        )
        render()

        let preferredAppName = snapshot.appName
        let browserControlsEnabled = settings.browserMediaControlsEnabled
        mediaCommandTask = Task { [weak self] in
            let didSeek = await Task.detached(priority: .userInitiated) {
                SystemMediaControlService.seek(
                    to: target,
                    preferredAppName: preferredAppName,
                    browserControlsEnabled: browserControlsEnabled
                )
            }.value

            guard let self, !Task.isCancelled else { return }
            if !didSeek {
                self.nowPlaying = snapshot
                self.logStore.record("Medya zaman çizgisi konumu uygulanamadı")
                self.mediaCommandTask = nil
                self.render()
                if let browserName = SystemMediaControlService.preferredBrowserForTimelineControl(
                    command: .skipForward15,
                    preferredAppName: preferredAppName,
                    browserControlsEnabled: browserControlsEnabled
                ) {
                    self.showBrowserSeekPermissionHelp(browserName: browserName)
                }
                return
            }

            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            if let confirmedSnapshot = await Task.detached(priority: .utility, operation: {
                SharedNowPlayingProvider.shared.read(forceFresh: true)
            }).value {
                self.nowPlaying = confirmedSnapshot
            }
            self.mediaCommandTask = nil
            self.render()
        }
    }

    private func seekMedia(by offset: TimeInterval) {
        guard let target = PersistentMediaSeek.target(
            elapsedTime: nowPlaying?.elapsedTime,
            duration: nowPlaying?.duration,
            offset: offset
        ) else {
            return
        }
        seekMedia(to: target)
    }

    private func showBrowserSeekPermissionHelp(browserName: String) {
        guard !hasShownBrowserSeekPermissionHelp else {
            return
        }
        hasShownBrowserSeekPermissionHelp = true

        SettingsNoticeStore.shared.message = L10n.tr("Tarayıcıda sarma izni kapalı") + "\n\n" + L10n.tr("""
        \(browserName) güvenlik nedeniyle videonun zamanını değiştirmeye izin vermiyor.

        \(browserName) menü çubuğunda Görünüm (View) > Geliştirici (Developer) > Apple Events'ten JavaScript'e İzin Ver seçeneğini bir kez açın. Ardından medya widgetındaki ileri veya geri düğmesini tekrar kullanabilirsiniz.
        """)
        showSettings(section: .permissions)
    }

    private func synchronizeNotchHiderPreference() {
        let shouldHide = settings.notchHiderEnabled
        Task { @MainActor [weak self] in
            await self?.notchHiderService.setHidden(shouldHide)
        }
    }

    private func startAwakeControl(duration: AwakeDurationOption, isUpdate: Bool = false) {
        awakeAutomationState.manualStart()
        let preferences = awakePreferences
        let allowDisplaySleep = preferences.boolean(
            AwakeWidgetPreferences.allowsDisplaySleepKey,
            default: AwakeWidgetPreferences.defaultAllowsDisplaySleep
        )
        let keepAwakeWithLidClosed = preferences.boolean(
            AwakeWidgetPreferences.keepsAwakeWithLidClosedKey,
            default: AwakeWidgetPreferences.defaultKeepsAwakeWithLidClosed
        )
        let activation = awakeControlService.activate(
            allowDisplaySleep: allowDisplaySleep,
            keepAwakeWithLidClosed: keepAwakeWithLidClosed
        )
        guard activation.isActive else {
            logStore.record("Uyanık tutma başlatılamadı")
            sendAwakeNotification(
                title: L10n.tr("Uyanık Tut başlatılamadı"),
                body: L10n.tr("macOS güç kontrolü etkinleştirilemedi.")
            )
            render()
            return
        }

        let now = Date()
        awakeSelectedDuration = duration
        awakeLidClosedModeEnabled = activation.lidClosedModeEnabled
        awakeMode = duration == .indefinite ? .indefinite : .timed
        awakeEndsAt = resolvedEndDate(for: duration, now: now)
        scheduleAwakeExpiration()
        configureAwakeRenderTimer()
        logStore.record(isUpdate ? "Uyanık tutma güncellendi: \(duration.title)" : "Uyanık tutma başladı: \(duration.title)")
        sendAwakeNotification(
            title: isUpdate ? L10n.tr("Uyanık Tut güncellendi") : L10n.tr("Uyanık Tut başladı"),
            body: awakeSessionNotificationBody
        )
        if keepAwakeWithLidClosed, !activation.lidClosedModeEnabled {
            logStore.record("Kapak kapalı modu kullanılamıyor; normal uyanık tutma devam ediyor")
            sendAwakeNotification(
                title: L10n.tr("Kapak modu kullanılamıyor"),
                body: L10n.tr("Mac normal şekilde uyanık tutuluyor; kapak kapatılırsa uyuyabilir.")
            )
        }
        liveActivitySources.awakeChanged(isActive: true, endsAt: awakeEndsAt)
        AwakeStatusStore.shared.update(isActive: true, endsAt: awakeEndsAt)
        render()
        systemAwakeCapability?.notifyChanged()
    }

    private enum AwakeStopReason {
        case manual
        case expired
        case lowBattery(percent: Int)
        case configurationFailed
    }

    private func stopAwakeControl(reason: AwakeStopReason) {
        awakeAutomationState.stopped()
        awakeControlService.deactivate()
        awakeMode = .off
        awakeEndsAt = nil
        liveActivitySources.awakeChanged(isActive: false, endsAt: nil)
        AwakeStatusStore.shared.update(isActive: false, endsAt: nil)
        awakeLidClosedModeEnabled = false
        awakeExpirationTask?.cancel()
        awakeExpirationTask = nil
        awakeRenderTimer?.invalidate()
        awakeRenderTimer = nil
        switch reason {
        case .manual:
            logStore.record("Uyanık tutma kapatıldı")
        case .expired:
            logStore.record("Uyanık tutma süresi doldu")
            sendAwakeNotification(title: L10n.tr("Uyanık Tut sona erdi"), body: L10n.tr("Seçilen süre doldu."))
        case .lowBattery(let percent):
            logStore.record("Uyanık tutma düşük pil nedeniyle kapatıldı: %\(percent)")
            sendAwakeNotification(
                title: L10n.tr("Uyanık Tut pilinizi korudu"),
                body: L10n.tr("Pil %\(percent) seviyesine düştüğü için oturum kapatıldı.")
            )
        case .configurationFailed:
            logStore.record("Uyanık tutma yeni ayarlarla sürdürülemedi")
            sendAwakeNotification(
                title: L10n.tr("Uyanık Tut durduruldu"),
                body: L10n.tr("Yeni güç ayarları uygulanamadı.")
            )
        }
        render()
        systemAwakeCapability?.notifyChanged()
    }

    private func scheduleAwakeExpiration() {
        awakeExpirationTask?.cancel()
        awakeExpirationTask = nil

        guard let awakeEndsAt else {
            return
        }
        let seconds = max(1, Int(ceil(awakeEndsAt.timeIntervalSinceNow)))

        awakeExpirationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else {
                return
            }

            await MainActor.run {
                self?.stopAwakeControl(reason: .expired)
            }
        }
    }

    private func configureAwakeRenderTimer() {
        awakeRenderTimer?.invalidate()
        guard awakeMode == .timed else {
            awakeRenderTimer = nil
            return
        }

        awakeRenderTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handleAwakeTick()
            }
        }
        awakeRenderTimer?.tolerance = 0.1
    }

    private func handleAwakeTick() {
        if let awakeEndsAt, Date() >= awakeEndsAt {
            stopAwakeControl(reason: .expired)
        } else {
            render()
        }
    }

    private func configureAwakeAutomation() {
        awakeAutomationTimer?.invalidate()
        awakeAutomationTimer = nil
        let p = awakePreferences
        let enabled = (
            p.boolean(ProductivityPreferences.awakePower, default: false)
            || p.boolean(ProductivityPreferences.awakeDisplay, default: false)
            || !ProductivityPreferences.appIDs(p.text(ProductivityPreferences.awakeApps, default: "")).isEmpty)
        guard enabled else {
            if awakeAutomationState.evaluate(matches: false, sessionActive: awakeMode != .off, safeToStart: true) == .stop {
                stopAwakeControl(reason: .manual)
            }
            _ = awakeAutomationState.evaluate(matches: false, sessionActive: awakeMode != .off, safeToStart: true)
            return
        }
        awakeAutomationTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluateAwakeAutomation() }
        }
        awakeAutomationTimer?.tolerance = 1
        evaluateAwakeAutomation()
    }

    private func evaluateAwakeAutomation() {
        let preferences = awakePreferences
        let enabled = true
        let hasRules = preferences.boolean(ProductivityPreferences.awakePower, default: false)
            || preferences.boolean(ProductivityPreferences.awakeDisplay, default: false)
            || !ProductivityPreferences.appIDs(preferences.text(ProductivityPreferences.awakeApps, default: "")).isEmpty
        let powerInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let source = powerInfo.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        let onPower = source == kIOPSACPowerValue
        let external = NSScreen.screens.contains {
            guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return false }
            return CGDisplayIsBuiltin(id) == 0
        }
        let apps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let matches = ProductivityPreferences.matchesAwake(preferences, onPower: onPower, externalDisplay: external, runningApps: apps)
        var batteryPercent = currentMetrics?.batteryPercent
        if let powerInfo, let sources = IOPSCopyPowerSourcesList(powerInfo)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                if let values = IOPSGetPowerSourceDescription(powerInfo, source)?.takeUnretainedValue() as? [String: Any],
                   let current = values[kIOPSCurrentCapacityKey] as? Int,
                   let maximum = values[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                    batteryPercent = current * 100 / maximum
                }
            }
        }
        let protected = preferences.boolean(AwakeWidgetPreferences.lowBatteryProtectionKey, default: true)
            && !onPower && (batteryPercent ?? 100) <= preferences.integer(AwakeWidgetPreferences.lowBatteryThresholdKey, default: 20)
        switch awakeAutomationState.evaluate(matches: enabled && hasRules && matches, sessionActive: awakeMode != .off, safeToStart: !protected) {
        case .none: break
        case .stop:
            stopAwakeControl(reason: .manual)
            // Ending a condition permits the next matching condition to activate again.
            _ = awakeAutomationState.evaluate(matches: false, sessionActive: false, safeToStart: true)
        case .start:
            startAwakeControl(duration: .indefinite)
            awakeAutomationState.startedAutomatically(success: awakeMode != .off)
        }
    }

    private var awakePreferences: WidgetPreferences {
        // Keep Awake options and rules live in the `system.awake` capability config (they outlive the widget).
        AwakeOptions(config: capabilityConfigStore.config(for: SystemAwakeCapability.name)).preferences
    }

    /// Session state for `system.awake` (`mode` "automatic" while a rule owns the session).
    private var awakeSessionStatus: AwakeSessionStatus {
        guard awakeMode != .off else { return .inactive }
        let remaining: Int? = awakeMode == .timed ? awakeEndsAt.map { max(1, Int(ceil($0.timeIntervalSinceNow))) } : nil
        return AwakeSessionStatus(
            isActive: true,
            mode: awakeAutomationState.ownsSession ? "automatic" : (awakeMode == .timed ? "timed" : "indefinite"),
            remainingSeconds: remaining,
            endsAt: awakeMode == .timed ? awakeEndsAt : nil
        )
    }

    private func activateAwakeSession(minutes: Int?, indefinite: Bool) {
        let wasActive = awakeMode != .off
        startAwakeControl(duration: indefinite ? .indefinite : .custom(minutes: minutes ?? 15), isUpdate: wasActive)
    }

    private func awakeOptionsChanged() {
        if awakeMode != .off { reconfigureActiveAwakeControl() }
        configureAwakeAutomation()
        systemAwakeCapability?.notifyChanged()
    }

    private var awakeSessionNotificationBody: String {
        if let awakeEndsAt {
            return L10n.tr("Mac \(AwakeDurationOption.until(awakeEndsAt).title) uyanık tutulacak.")
        }
        return L10n.tr("Mac siz kapatana kadar uyanık tutulacak.")
    }

    private func resolvedEndDate(for duration: AwakeDurationOption, now: Date) -> Date? {
        switch duration {
        case .indefinite:
            return nil
        case .until(let requestedDate):
            if requestedDate > now {
                return requestedDate
            }
            return Calendar.current.date(byAdding: .day, value: 1, to: requestedDate)
        default:
            return duration.seconds(from: now).map { now.addingTimeInterval(TimeInterval($0)) }
        }
    }

    private func extendAwakeControl(by minutes: Int) {
        let seconds = max(1, minutes) * 60
        guard awakeMode != .indefinite else {
            return
        }
        guard awakeMode == .timed, let currentEnd = awakeEndsAt else {
            startAwakeControl(duration: .custom(minutes: minutes))
            return
        }

        let newEnd = currentEnd.addingTimeInterval(TimeInterval(seconds))
        awakeEndsAt = newEnd
        awakeSelectedDuration = .until(newEnd)
        AwakeStatusStore.shared.update(isActive: true, endsAt: newEnd)
        scheduleAwakeExpiration()
        configureAwakeRenderTimer()
        logStore.record("Uyanık tutma süresine \(minutes) dk eklendi")
        sendAwakeNotification(
            title: L10n.tr("Uyanık Tut uzatıldı"),
            body: L10n.tr("Oturuma \(count: minutes) dakika eklendi. Yeni bitiş: \(AwakeDurationOption.until(newEnd).title).")
        )
        render()
        systemAwakeCapability?.notifyChanged()
    }

    private func reconfigureActiveAwakeControl() {
        let preferences = awakePreferences
        let keepAwakeWithLidClosed = preferences.boolean(
            AwakeWidgetPreferences.keepsAwakeWithLidClosedKey,
            default: AwakeWidgetPreferences.defaultKeepsAwakeWithLidClosed
        )
        let result = awakeControlService.activate(
            allowDisplaySleep: preferences.boolean(
                AwakeWidgetPreferences.allowsDisplaySleepKey,
                default: AwakeWidgetPreferences.defaultAllowsDisplaySleep
            ),
            keepAwakeWithLidClosed: keepAwakeWithLidClosed
        )
        guard result.isActive else {
            stopAwakeControl(reason: .configurationFailed)
            return
        }
        awakeLidClosedModeEnabled = result.lidClosedModeEnabled
        if keepAwakeWithLidClosed, !result.lidClosedModeEnabled {
            logStore.record("Kapak kapalı modu kullanılamıyor; normal uyanık tutma devam ediyor")
        }
    }

    private func checkAwakeBatteryProtection(using metrics: PowerMetrics?) {
        guard awakeMode != .off,
              let metrics,
              !metrics.isConnected,
              let percent = metrics.batteryPercent else {
            return
        }
        let preferences = awakePreferences
        guard preferences.boolean(
            AwakeWidgetPreferences.lowBatteryProtectionKey,
            default: AwakeWidgetPreferences.defaultLowBatteryProtection
        ) else {
            return
        }
        let threshold = preferences.integer(
            AwakeWidgetPreferences.lowBatteryThresholdKey,
            default: AwakeWidgetPreferences.defaultLowBatteryThreshold
        )
        if percent <= threshold {
            stopAwakeControl(reason: .lowBattery(percent: percent))
        }
    }

    private func sendAwakeNotification(title: String, body: String) {
        guard awakePreferences.boolean(
            AwakeWidgetPreferences.notificationsEnabledKey,
            default: AwakeWidgetPreferences.defaultNotificationsEnabled
        ) else {
            return
        }
        awakeNotificationService.send(title: title, body: body)
    }

    private func copyLatestClipboardItem() {
        if clipboardHistoryStore.copyFirstItem() {
            logStore.record("Son pano öğesi tekrar kopyalandı")
            render()
        } else {
            NSSound.beep()
            logStore.record("Pano boş: kopyalanacak öğe yok")
        }
    }

    private func copyClipboardItem(id: String) -> Bool {
        guard clipboardHistoryStore.copyItem(id: id) else {
            NSSound.beep()
            logStore.record("Pano öğesi kopyalanamadı")
            return false
        }

        logStore.record("Pano geçmişinden öğe kopyalandı")
        scheduleClipboardPromotion(id: id, copiedAt: Date())
        return true
    }

    private func scheduleClipboardPromotion(id: String, copiedAt: Date) {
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

    private var pendingScreenshotDeletions: Set<String> = []
    // At most the current, bounded UI snapshot waits outside the disk queue.
    // The next completed batch retries it before applying an older disk view.
    private var deferredScreenshotPersistence: ScreenshotHistorySnapshot?

    private func deleteScreenshot(path: String) async -> Bool {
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

    private func showScreenshotDeletionError(_ error: Error, path: String) {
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

    private func refreshScreenshots() async {
        let deletionGeneration = screenshotDeletionGeneration
        let snapshot = await Task.detached(priority: .utility) { ScreenshotHistoryReader.read() }.value
        guard !Task.isCancelled, !isTerminating,
              screenshotDeletionGeneration == deletionGeneration else { return }
        mergeScreenshots(snapshot)
        render()
    }

    private func reportHistoryIssue(_ issue: HistoryPersistenceStore.Issue) {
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

    private func loadPersistedScreenshots() {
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

    private func mergeScreenshots(_ snapshot: ScreenshotHistorySnapshot, persistUnchanged: Bool = true) {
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

    private func appearance(for theme: AppTheme) -> NSAppearance? {
        switch theme {
        case .system:
            return nil
        case .light:
            return NSAppearance(named: .aqua)
        case .dark:
            return NSAppearance(named: .darkAqua)
        }
    }

    private func render() {
        statusItem.button?.title = PowerMetricsFormatter.statusTitle(for: currentMetrics)
        topBarHandleController?.update(
            presentation: CapsulePresentation.make(from: currentMetrics, metric: settings.capsuleMetric)
        )
        persistentMediaPlayerController?.update(snapshot: nowPlaying)
        nowPlayingSurfaces?.update(snapshot: nowPlaying)
        syncPackageWidgetHost()
        notchPanelController.update(refreshHealth: refreshHealth)
    }

    private func showPanel(on screen: NSScreen?) {
        // Paneli önce oturum önbelleğindeki son verilerle kur. Yeni sistem
        // ölçümü aşağıda arka planda başlar ve hazır olduğunda görünümü yeniler.
        render()
        notchPanelController.show(on: IslandScreenResolver.screenForOpening(preferred: screen))
        if !panelState.isPresented {
            panelState.toggle()
        }
        startRefresh(requestPermission: false)
    }

    private func startRefresh(requestPermission: Bool) {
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

    private func applyPowerMetrics(_ metrics: PowerMetrics?) {
        currentMetrics = metrics
        hostPowerSamples.record(currentMetrics)
        checkAwakeBatteryProtection(using: currentMetrics)
        if metrics == nil {
            logStore.record("Güç verisi okunamadı")
        }
    }

    private func repositionTopSurfaces() {
        updateTopBarVisibility(on: IslandScreenResolver.currentTarget())
        liveActivityWindowController?.reposition()
        // Açık ada, ekranı gizlenmediyse veya çıkarılmadıysa olduğu ekranda kalır.
        notchPanelController.reposition(on: IslandScreenResolver.screenForOpening(preferred: notchPanelController.windowForChildPanels.screen))
        virtualNotch.refresh()
        teleprompterWindowController?.reposition()
    }

    private func handleHandleHoverChanged(_ hovering: Bool) {
        isHandleHovering = hovering
        guard PanelInteractionPolicy.default.opensOnHover || PanelInteractionPolicy.default.closesOnHover else {
            hoverOpenTask?.cancel()
            hoverCloseTask?.cancel()
            return
        }

        if hovering {
            scheduleHoverOpen()
        } else {
            scheduleHoverClose()
        }
    }

    private func handlePanelHoverChanged(_ hovering: Bool) {
        isPanelHovering = hovering
        guard PanelInteractionPolicy.default.closesOnHover else {
            hoverCloseTask?.cancel()
            return
        }

        if hovering {
            hoverCloseTask?.cancel()
        } else {
            scheduleHoverClose()
        }
    }

    private func scheduleHoverOpen() {
        hoverCloseTask?.cancel()
        hoverOpenTask?.cancel()
        hoverOpenTask = Task { [weak self] in
            let delay = await MainActor.run { self?.settings.hoverOpenDelayMilliseconds ?? AppSettings.default.hoverOpenDelayMilliseconds }
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled else {
                return
            }
            await MainActor.run {
                guard let self, self.isHandleHovering, self.settings.showsTopBarHandle else {
                    return
                }
                self.showPanel(on: nil)
            }
        }
    }

    private func scheduleHoverClose() {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        hoverCloseTask = Task { [weak self] in
            let delay = await MainActor.run { self?.settings.hoverCloseDelayMilliseconds ?? AppSettings.default.hoverCloseDelayMilliseconds }
            try? await Task.sleep(for: .milliseconds(delay))
            guard !Task.isCancelled else {
                return
            }
            await MainActor.run {
                guard let self, !self.isHandleHovering, !self.isPanelHovering else {
                    return
                }
                self.notchPanelController.hide()
                if self.panelState.isPresented {
                    self.panelState.toggle()
                }
            }
        }
    }
}


let singleInstanceGuard = SingleInstanceGuard()
if singleInstanceGuard.acquire() {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
