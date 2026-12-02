import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    @objc func togglePanelFromStatusItem() {
        togglePanel(on: statusItem.button?.window?.screen, explicit: true)
    }

    func togglePanel(relativeTo anchorView: NSView) {
        togglePanel(on: anchorView.window?.screen)
    }

    func openPanel(relativeTo anchorView: NSView) {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        guard !profiles.isIslandHidden(on: IslandScreenResolver.screenForOpening(preferred: anchorView.window?.screen)) else { return }
        if !panelState.isPresented {
            panelState.toggle()
        }
        showPanel(on: anchorView.window?.screen)
    }

    /// `explicit`: menü çubuğu simgesi gibi açık kullanıcı eylemi; "adayı gizle" kuralları yalnızca otomatik açılışları engeller.
    func togglePanel(on screen: NSScreen?, explicit: Bool = false) {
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

    func configureIslandGestures() {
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

    func closePanel() {
        hoverOpenTask?.cancel()
        hoverCloseTask?.cancel()
        // The hidden panel never gets its onHover(false), so a stale true would block hover-close later.
        isPanelHovering = false
        notchPanelController.hide()
        if panelState.isPresented {
            panelState.toggle()
        }
    }

    func configureNotchPanel() {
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

    func configureTopBarHandle() {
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

    func updateCapsuleCustomization(_ s: AppSettings, on screen: NSScreen?) {
        topBarHandleController?.updateCustomization(
            offsetX: s.topCapsuleOffsetX, offsetY: s.topCapsuleOffsetY,
            sizePercentage: s.topCapsuleSizePercentage, widthAdjustment: s.topCapsuleWidthAdjustment, on: screen)
        persistentMediaPlayerController?.updateCustomization(
            offsetX: s.topCapsuleOffsetX, offsetY: s.topCapsuleOffsetY,
            sizePercentage: s.topCapsuleSizePercentage, widthAdjustment: s.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: s.mediaPlayerOpacity, on: screen)
    }

    func updateTopBarVisibility(on screen: NSScreen?) {
        topBarHandleController?.updatePlacement(for: screen)
        persistentMediaPlayerController?.updatePlacement(for: screen)
        updateCapsuleCustomization(settings, on: screen)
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

    func applyTopSurfaceSuppression(animated: Bool) {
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
    func islandHideRulesChanged() {
        if notchPanelController.isVisible, profiles.isIslandHidden(on: IslandScreenResolver.currentTarget()) { closePanel() }
        applyTopSurfaceSuppression(animated: true)
    }

    func configureLiveActivities() {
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
    func applyLiveActivityPreferences() {
        let preferences = settings.dashboardAppearance.notchExtras
        liveActivitySources.apply(preferences: preferences)
        if preferences.liveActivitiesEnabled {
            liveActivityWindowController?.start()
        } else {
            liveActivityWindowController?.stop()
        }
    }

    func handleTopBarMenuAction(_ action: TopBarHandleMenuAction, anchorView: NSView) {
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

    func showPanel(on screen: NSScreen?) {
        // Paneli önce oturum önbelleğindeki son verilerle kur. Yeni sistem
        // ölçümü aşağıda arka planda başlar ve hazır olduğunda görünümü yeniler.
        render()
        notchPanelController.show(on: IslandScreenResolver.screenForOpening(preferred: screen))
        if !panelState.isPresented {
            panelState.toggle()
        }
        startRefresh(requestPermission: false)
    }

    func handleHandleHoverChanged(_ hovering: Bool) {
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

    func handlePanelHoverChanged(_ hovering: Bool) {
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

    func scheduleHoverOpen() {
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

    func scheduleHoverClose() {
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
