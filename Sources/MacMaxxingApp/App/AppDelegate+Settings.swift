import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func updateSettingsAuxiliaryState() {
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

    func showSettings(section: SettingsSection = .general) {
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

    func currentSettingsForEditing(launchAtLogin: Bool? = nil) -> AppSettings {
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

    func showOnboardingIfNeeded() {
        guard !AppPreferences.shared.bool(forKey: onboardingDefaultsKey) else {
            return
        }
        showOnboarding()
    }

    @objc func showOnboardingFromMenu() {
        showOnboarding()
    }

    func showOnboarding() {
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

    func apply(settings requestedSettings: AppSettings) {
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

    func preview(settings newSettings: AppSettings) {
        notchPanelController.previewSettings(newSettings)
        updateCapsuleCustomization(newSettings, on: IslandScreenResolver.currentTarget())
    }

    func configureLaunchAtLoginStatus() {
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

    func showLaunchAtLoginError(_ error: Error) {
        logStore.record("Otomatik başlatma hatası: \(error.localizedDescription)")
        SettingsNoticeStore.shared.message = L10n.tr("Otomatik başlatma ayarlanamadı") + "\n" +
            L10n.tr("macOS bu ayarı şu anda kabul etmedi. Uygulama normal çalışmaya devam eder.\n\n\(error.localizedDescription)")
    }

    func synchronizeNotchHiderPreference() {
        let shouldHide = settings.notchHiderEnabled
        Task { @MainActor [weak self] in
            await self?.notchHiderService.setHidden(shouldHide)
        }
    }
}
