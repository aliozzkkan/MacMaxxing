import AppKit
import MacMaxxingCore
import SwiftUI

/// Kilit ekranında çalan parçayı gösteren cam oynatıcı.
///
/// ÖZEL API (SkyLight) kullanır; bu yüzden yalnızca Developer ID dağıtımına uygundur ve macOS
/// güncellemelerinden sonra çalışmayabilir. Her adım korumalıdır: sembol yoksa veya uzay
/// yaratılamazsa hiçbir şey gösterilmez, uygulamanın geri kalanı ve kilit ekranı etkilenmez.
/// Gerçek bir kilit ekranı olmadan test edilemez.
@MainActor
final class LockScreenPlayerController {
    static let lockedNotification = Notification.Name("com.apple.screenIsLocked")
    static let unlockedNotification = Notification.Name("com.apple.screenIsUnlocked")
    /// Yalnızca gösterim kipi: kilit ekranında girdi iletilmiyorsa `defaults write ... -bool YES` ile açılır.
    static let displayOnlyKey = "lockScreenPlayerDisplayOnly"
    static let size = FloatingPlayerSize.player

    private let model = NowPlayingSurfaceModel(size: LockScreenPlayerController.size)
    private let widgetModel = LockScreenWidgetModel()
    private let provider: LockScreenWidgetProvider
    private var widgetKinds: [LockScreenWidgetKind] = []
    private let actions: NowPlayingSurfaceActions
    private let loadFunctions: () -> SkyLightFunctions?
    private let center: NotificationCenter
    private let defaults: UserDefaults
    private let screenFrame: () -> CGRect?
    private var observers: [NSObjectProtocol] = []
    private var panel: NSPanel?
    private var session: SkyLightSpaceSession?
    private var functions: SkyLightFunctions?
    private var didAttemptLoad = false

    private(set) var isEnabled = false
    private(set) var isLocked = false
    /// Kilitliyken çalan parçayı izlemek için ortak medya yoklamasının gerekip gerekmediği.
    var onPollingNeedChanged: ((Bool) -> Void)?
    private var lastPollingNeed = false

    init(
        actions: NowPlayingSurfaceActions,
        center: NotificationCenter = DistributedNotificationCenter.default(),
        defaults: UserDefaults = .standard,
        loadFunctions: @escaping () -> SkyLightFunctions? = { SkyLightLoader.load() },
        screenFrame: @escaping () -> CGRect? = { (NSScreen.main ?? NSScreen.screens.first)?.frame },
        powerMetrics: @escaping @MainActor () -> PowerMetrics? = { nil },
        provider: LockScreenWidgetProvider? = nil
    ) {
        self.provider = provider ?? LockScreenWidgetProvider(sources: .live(power: powerMetrics))
        self.actions = actions
        self.center = center
        self.defaults = defaults
        self.loadFunctions = loadFunctions
        self.screenFrame = screenFrame
        self.provider.onChange = { [weak self] _ in self?.refresh() }
    }

    var wantsPolling: Bool { isEnabled && isLocked }

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            observers = [
                center.addObserver(forName: Self.lockedNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.setLocked(true) }
                },
                center.addObserver(forName: Self.unlockedNotification, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.setLocked(false) }
                }
            ]
        } else {
            for observer in observers { center.removeObserver(observer) }
            observers = []
            isLocked = false
            provider.stop()
            teardown()
        }
        publishPollingNeed()
    }

    /// Kilit ekranında gösterilecek widget türleri (sıralı).
    func setWidgetKinds(_ kinds: [LockScreenWidgetKind]) {
        let sanitized = LockScreenWidgetKind.sanitized(kinds)
        guard sanitized != widgetKinds else { return }
        widgetKinds = sanitized
        provider.setEnabledKinds(sanitized)
        refresh()
    }

    func update(snapshot: NowPlayingSnapshot?) {
        model.update(snapshot)
        refresh()
    }

    func setLocked(_ locked: Bool) {
        guard locked != isLocked else { return }
        isLocked = locked
        // Kilit açıkken hiçbir widget kaynağı okunmaz.
        if locked && isEnabled { provider.start() } else { provider.stop() }
        publishPollingNeed()
        refresh()
    }

    private func publishPollingNeed() {
        let need = wantsPolling
        guard need != lastPollingNeed else { return }
        lastPollingNeed = need
        onPollingNeedChanged?(need)
    }

    private func refresh() {
        guard isEnabled && isLocked else {
            teardown()
            return
        }
        let showsPlayer = widgetKinds.contains(.nowPlaying) && NowPlayingSurfaceVisibility.hasTrack(model.snapshot)
        let chips = LockScreenWidgetLayout.chips(for: provider.snapshot, enabled: widgetKinds)
        guard showsPlayer || !chips.isEmpty else {
            teardown()
            return
        }
        widgetModel.update(chips: chips, showsPlayer: showsPlayer)
        let size = LockScreenPlayerRootView.contentSize(showsPlayer: showsPlayer, chipCount: chips.count)
        if let panel {
            // Satır sayısı değişince panel yeni boyuta oturur.
            if let frame = panelFrame(size: size) {
                panel.setFrame(frame, display: true)
                panel.contentView?.frame = NSRect(origin: .zero, size: size)
            }
        } else {
            present(size: size)
        }
    }

    /// Panelin oturduğu ekran (kilit ekranı paneli ekran çerçevesinden konumlanır).
    private func screen(matching frame: CGRect) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } ?? NSScreen.main
    }

    private func panelFrame(size: CGSize) -> CGRect? {
        guard let screen = screenFrame() else { return nil }
        return CGRect(x: screen.midX - size.width / 2, y: screen.minY + 140, width: size.width, height: size.height)
    }

    private func present(size: CGSize) {
        if !didAttemptLoad {
            didAttemptLoad = true
            functions = loadFunctions()
        }
        // Özel API yoksa kilit ekranına çıkılamaz; sessizce vazgeç.
        guard let functions, let frame = panelFrame(size: size) else { return }

        let panel = NSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        let displayOnly = defaults.bool(forKey: Self.displayOnlyKey)
        panel.ignoresMouseEvents = displayOnly
        let hosting = NSHostingView(rootView: LockScreenPlayerRootView(
            model: model,
            widgets: widgetModel,
            actions: actions,
            isInteractive: !displayOnly
        ))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setFrame(frame, display: false)
        model.displayGlassMaterial = NowPlayingGlassVariant.displayMaterial(on: screen(matching: frame))
        panel.orderFrontRegardless()

        guard let session = SkyLightSpaceSession(functions: functions, windowNumber: panel.windowNumber) else {
            panel.orderOut(nil)
            panel.close()
            return
        }
        self.panel = panel
        self.session = session
    }

    private func teardown() {
        session?.teardown()
        session = nil
        if let panel {
            panel.orderOut(nil)
            panel.close()
        }
        panel = nil
    }
}
