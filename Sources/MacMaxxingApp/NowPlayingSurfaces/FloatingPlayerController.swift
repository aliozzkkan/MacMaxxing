import AppKit
import MacMaxxingCore
import SwiftUI

/// Masaüstünde sürüklenebilen, her zaman üstte duran cam oynatıcı penceresi.
/// Hiçbir şey çalmadıysa gizlidir; boyutu ve konumu hatırlanır.
@MainActor
final class FloatingPlayerController {
    private let model: NowPlayingSurfaceModel
    private let actions: NowPlayingSurfaceActions
    private let store: FloatingPlayerStateStore
    private let visibleFrames: () -> [CGRect]
    private var panel: NSPanel?
    private var moveObserver: NSObjectProtocol?
    private var screenPreferencesObserver: NSObjectProtocol?
    private(set) var isEnabled = false

    init(
        actions: NowPlayingSurfaceActions,
        store: FloatingPlayerStateStore = FloatingPlayerStateStore(),
        visibleFrames: @escaping () -> [CGRect] = { NSScreen.screens.map(\.visibleFrame) }
    ) {
        self.actions = actions
        self.store = store
        self.visibleFrames = visibleFrames
        model = NowPlayingSurfaceModel(size: store.size)
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        refreshVisibility()
    }

    func update(snapshot: NowPlayingSnapshot?) {
        model.update(snapshot)
        refreshVisibility()
    }

    private func refreshVisibility() {
        let shouldShow = isEnabled && NowPlayingSurfaceVisibility.hasTrack(model.snapshot)
        if shouldShow {
            let panel = ensurePanel()
            if !panel.isVisible { panel.orderFrontRegardless() }
        } else if let panel, panel.isVisible {
            panel.orderOut(nil)
        }
    }

    private func setSize(_ size: FloatingPlayerSize) {
        guard size != model.size else { return }
        model.size = size
        store.size = size
        guard let panel else { return }
        let frame = FloatingPlayerPlacement.resized(
            from: panel.frame,
            to: size.contentSize,
            visibleFrames: visibleFrames()
        )
        panel.setFrame(frame, display: true, animate: false)
        store.origin = frame.origin
    }

    private func ensurePanel() -> NSPanel {
        if let panel { return panel }
        let size = model.size
        let frame = FloatingPlayerPlacement.frame(
            size: size.contentSize,
            savedOrigin: store.origin,
            visibleFrames: visibleFrames()
        )
        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        // Ortak pencere kabuğu (Option ile her yerden sürükleme); seviye ve davranış aşağıda oynatıcıya göre ayarlanır.
        AppWindowChrome.configure(panel)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.becomesKeyOnlyIfNeeded = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true

        let root = FloatingPlayerRootView(
            model: model,
            actions: actions,
            onSelectSize: { [weak self] in self?.setSize($0) }
        )
        let hosting = AppWindowHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        panel.contentView = hosting
        panel.setFrame(frame, display: false)

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let panel = self.panel, panel.isVisible else { return }
                self.store.origin = panel.frame.origin
                self.refreshDisplayGlass()
            }
        }
        screenPreferencesObserver = NotificationCenter.default.addObserver(
            forName: IslandScreenPreferences.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDisplayGlass() }
        }
        self.panel = panel
        refreshDisplayGlass()
        return panel
    }

    /// Penceredeki ekranın cam türünü modele yazar (ekran değişince ve tercih değişince).
    func refreshDisplayGlass() {
        let material = NowPlayingGlassVariant.displayMaterial(on: panel?.screen)
        if model.displayGlassMaterial != material { model.displayGlassMaterial = material }
    }
}

/// Boyut değişimini `model.size` üzerinden izleyen kök görünüm.
private struct FloatingPlayerRootView: View {
    @ObservedObject var model: NowPlayingSurfaceModel
    let actions: NowPlayingSurfaceActions
    let onSelectSize: (FloatingPlayerSize) -> Void

    var body: some View {
        NowPlayingGlassPlayerView(
            model: model,
            size: model.size,
            actions: actions,
            isInteractive: true,
            onSelectSize: onSelectSize
        )
        .islandThemed(maxScale: NowPlayingSurfaceTextScale.maxScale)
    }
}
