import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

private final class MenuBarCenterPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Holds the snapshot the open panel shows.
@MainActor
final class MenuBarCenterViewModel: ObservableObject {
    @Published var snapshot = MenuBarCenterSnapshot.empty
}

private struct MenuBarCenterHost: View {
    @ObservedObject var model: MenuBarCenterViewModel
    let tiles: [MenuBarTile]
    let actions: MenuBarCenterActions
    let appearance: DashboardAppearance
    let dismiss: () -> Void

    var body: some View {
        MenuBarCenterView(tiles: tiles, snapshot: model.snapshot, actions: actions,
                          appearance: appearance, dismiss: dismiss)
    }
}

/// Owns the panel that drops from the status item. Nothing runs while it is closed.
@MainActor
final class MenuBarCenterController {
    static let refreshInterval: TimeInterval = 5

    private let context: FeatureContext
    private let tilesProvider: () -> [MenuBarTile]
    private let viewModel = MenuBarCenterViewModel()
    private let sampler = MenuBarSystemLoadSampler()
    private var panel: NSPanel?
    private var refreshTask: Task<Void, Never>?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var isMuted = false

    init(context: FeatureContext, tiles: @escaping () -> [MenuBarTile]) {
        self.context = context
        self.tilesProvider = tiles
    }

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? hide() : show() }

    func show() {
        let tiles = tilesProvider()
        let height = MenuBarCenterView.height(rowCount: MenuBarGridPacker.pack(tiles).count)
        let size = NSSize(width: MenuBarCenterView.width, height: height)
        let panel = ensurePanel()
        let host = NSHostingView(rootView: MenuBarCenterHost(
            model: viewModel, tiles: tiles, actions: makeActions(),
            appearance: context.dashboardAppearance(), dismiss: { [weak self] in self?.hide() }))
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        panel.setFrame(frame(for: size), display: true)
        IslandModel.shared.reloadShelf()
        viewModel.snapshot = collect()
        panel.alphaValue = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 1 : 0
        panel.makeKeyAndOrderFront(nil)
        if panel.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.14; panel.animator().alphaValue = 1 }
        }
        installMonitors()
        startRefreshing()
    }

    func hide() {
        refreshTask?.cancel()
        refreshTask = nil
        removeMonitors()
        guard let panel else { return }
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func tearDown() {
        hide()
        panel = nil
    }

    // MARK: Panel

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let panel = MenuBarCenterPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                       backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.title = L10n.tr("Menü çubuğu kontrol merkezi")
        self.panel = panel
        return panel
    }

    private func frame(for size: NSSize) -> NSRect {
        let anchor = context.statusItemFrame()
        let screen = anchor.flatMap { rect in NSScreen.screens.first { $0.frame.intersects(rect) } } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let centerX = anchor?.midX ?? visible.maxX - size.width / 2 - 12
        let x = min(max(centerX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let top = min(anchor.map { $0.minY - 6 } ?? visible.maxY - 6, visible.maxY - 2)
        return NSRect(x: x, y: top - size.height, width: size.width, height: size.height)
    }

    // MARK: Closing

    private func installMonitors() {
        removeMonitors()
        let closesOnOutsideClick = OutsideClickPreferences().closesOnOutsideClick
        let mouse: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if closesOnOutsideClick {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mouse) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    // A click on the status item itself is handled by its own action (it toggles).
                    if let anchor = self.context.statusItemFrame(), anchor.contains(NSEvent.mouseLocation) { return }
                    self.hide()
                }
            }
        }
        let localMask = closesOnOutsideClick ? mouse.union(.keyDown) : .keyDown
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: localMask) { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53, panel.isKeyWindow { self.hide(); return nil }
            } else if event.window !== panel {
                if let anchor = self.context.statusItemFrame(), anchor.contains(NSEvent.mouseLocation) { return event }
                self.hide()
            }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }

    // MARK: Live data

    private func startRefreshing() {
        refreshTask?.cancel()
        _ = sampler.sample()
        refreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if IslandModel.shared.isPanelVisible { self.hide(); return }
                await IslandModel.shared.refresh()
                let muted = await Task.detached { SystemControlService.readMuted() }.value
                guard !Task.isCancelled else { return }
                self.isMuted = muted
                self.viewModel.snapshot = self.collect()
                try? await Task.sleepWhileActive(for: .seconds(Self.refreshInterval), tolerance: .milliseconds(500))
            }
        }
    }

    private func collect() -> MenuBarCenterSnapshot {
        let model = IslandModel.shared
        var snapshot = MenuBarCenterSnapshot()
        if let playing = model.nowPlaying, let title = playing.title, !title.isEmpty {
            snapshot.media = .init(title: title, artist: playing.artist, isPlaying: playing.state == .playing,
                                   artwork: model.artwork)
        }
        let awake = AwakeStatusStore.shared.state
        snapshot.awakeActive = awake.isActive
        snapshot.awakeEndsAt = awake.endsAt
        let focus = FocusTimerService.shared.snapshot()
        snapshot.focus = .init(phaseTitle: focus.phase.title, isRunning: focus.runState == .running,
                               isPaused: focus.runState == .paused, totalSeconds: focus.totalSeconds,
                               remainingSeconds: focus.remainingSeconds, endsAt: focus.endsAt)
        snapshot.isMuted = isMuted
        let now = Date()
        if let entry = model.calendar.entries.first(where: { ($0.endDate ?? .distantFuture) > now }) {
            snapshot.event = .init(title: entry.title, timeText: entry.timeText, meetingURL: entry.meetingURL)
        }
        snapshot.power = context.powerMetrics()
        let load = sampler.sample()
        snapshot.cpuLoad = load.cpu ?? viewModel.snapshot.cpuLoad
        snapshot.memoryUsage = load.memory
        snapshot.shelfCount = model.shelfItems.count
        return snapshot
    }

    // MARK: Actions

    private func makeActions() -> MenuBarCenterActions {
        var actions = MenuBarCenterActions()
        let model = IslandModel.shared
        actions.togglePlayPause = { [weak self] in model.togglePlayPause(); self?.updateSoon() }
        actions.nextTrack = { [weak self] in model.next(); self?.updateSoon() }
        actions.previousTrack = { [weak self] in model.previous(); self?.updateSoon() }
        actions.toggleAwake = { [weak self] in
            guard let self else { return }
            self.context.setStayAwake(!AwakeStatusStore.shared.state.isActive)
            self.viewModel.snapshot = self.collect()
        }
        actions.focusPrimary = { [weak self] in
            let service = FocusTimerService.shared
            switch service.runState {
            case .idle: service.start(minutes: 25)
            case .running: service.pause()
            case .paused: service.resume()
            }
            self?.viewModel.snapshot = self?.collect() ?? .empty
        }
        actions.toggleMute = { [weak self] in
            Task { @MainActor in
                let result = await SystemControlService.sendInBackground(.toggleMute)
                self?.isMuted = result.isMuted
                self?.viewModel.snapshot = self?.collect() ?? .empty
            }
        }
        actions.joinEvent = { [weak self] url in NSWorkspace.shared.open(url); self?.hide() }
        actions.openShelf = { [weak self] in self?.hide(); self?.context.openIsland(.shelf) }
        actions.openPalette = { [weak self] in self?.hide(); self?.context.showCommandPalette() }
        actions.openNotes = { [weak self] in self?.hide(); ScratchpadController.shared.show() }
        actions.readScreenText = { [weak self] in
            self?.hide()
            // Let the panel leave the screen before the capture overlay appears.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { ScreenReadingService.shared.captureArea() }
        }
        actions.openSettings = { [weak self] in self?.hide(); self?.context.showSettings() }
        return actions
    }

    private func updateSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.isVisible else { return }
            self.viewModel.snapshot = self.collect()
        }
    }
}
