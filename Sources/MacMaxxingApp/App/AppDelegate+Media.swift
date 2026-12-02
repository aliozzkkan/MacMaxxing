import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func configurePersistentMediaPlayer() {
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
    func configureNowPlayingSurfaces() {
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

    func syncNowPlayingSurfacesHold() async {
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

    /// The persistent player is fed by `media.nowPlaying` while it is kept visible.
    func syncPersistentPlayerHold() async {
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

    func toggleMediaPlayback() {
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

    func sendMediaCommand(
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

    func seekMedia(to position: TimeInterval) {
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

    func seekMedia(by offset: TimeInterval) {
        guard let target = PersistentMediaSeek.target(
            elapsedTime: nowPlaying?.elapsedTime,
            duration: nowPlaying?.duration,
            offset: offset
        ) else {
            return
        }
        seekMedia(to: target)
    }

    func showBrowserSeekPermissionHelp(browserName: String) {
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
}
