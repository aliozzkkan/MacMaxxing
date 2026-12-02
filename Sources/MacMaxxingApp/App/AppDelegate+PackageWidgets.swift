import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    /// Seeds the revocation gate from the cached list, then starts the periodic catalog refresh.
    func startWidgetCatalog() async {
        let feed = WidgetCatalogRevocationFeed(client: widgetCatalogClient) { [widgetRevocationGate] list in
            await MainActor.run { widgetRevocationGate.update(list) }
        }
        await feed.syncRevocations()
        widgetCatalogScheduler.start()
        widgetUpdateService.recompute()
        await refreshLibraryCatalog()
    }

    func configureWidgetPackageObserver() {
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

    func configurePackageWidgets() {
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
    func runPackageMigration() async {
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

    /// The single place host capabilities are registered. It runs before bundled installs,
    /// because the store rejects packages whose capabilities are not registered.
    func registerWidgetCapabilities() async {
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
        await widgetCapabilityRegistry.register(AppsPortableCapability(content: packageWidgetHost.content))
        // The status capsule shows power, so it needs the power samples whatever widgets exist.
        try? await widgetCapabilityRegistry.acquire(PowerMetricsCapability.name, forHostFeature: "capsule")
        await systemAwakeCapability?.restoreRuleHold()
    }

    /// Commands, power, Keep Awake and system controls (phase 2, tasks 5-7).
    func makeCommandPowerAwakeCapabilities() -> [any WidgetCapability] {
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

    func makeFamilyTwoCapabilities() -> FamilyTwoCapabilities {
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
    func acquireFamilyTwoHostHolds() async {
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

    func reloadPackageRecords() async {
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

    func syncPackageWidgetHost() {
        packageWidgetHost.sync(
            pages: settings.dashboardPages + homeHostPages(),
            records: packageRecords,
            settings: settings.packageWidgetSettings
        )
    }
}
