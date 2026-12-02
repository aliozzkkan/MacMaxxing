import AppKit
import MacMaxxingCore
import QuartzCore
import SwiftUI

/// Açılışın başlangıcı ve kapanışın sonu aynı çentik geometrisini kullanır.
enum DynamicIslandPanelTransition {
    static let duration = 0.42
    static let collapsedAlpha: CGFloat = 0.72

    static func collapsedFrame(from expandedFrame: NSRect, connectorHeight: Double) -> NSRect {
        let width = max(112, expandedFrame.width * CGFloat(NotchMotionProfile.default.openScale))
        let height = max(24, CGFloat(connectorHeight))
        return NSRect(
            x: expandedFrame.midX - width / 2,
            y: expandedFrame.maxY - height,
            width: width,
            height: height
        )
    }

    static var openingTiming: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.16, 1, 0.30, 1)
    }

    static var closingTiming: CAMediaTimingFunction {
        // Kübik eğriyi zamanda ters çevir: açılışın birebir ters hareketi.
        CAMediaTimingFunction(controlPoints: 0.70, 0, 0.84, 0)
    }
}

@MainActor
struct NotchPanelActions {
    let onRefresh: () -> Void
    let onRequestPermissions: () -> Void
    let onSettings: () -> Void
    let onClose: () -> Void
    let onQuit: () -> Void
    let onFilesDropped: ([URL]) -> Void
    let onHoverChanged: (Bool) -> Void
    let onWidgetVisibilityChanged: (DashboardWidgetID, Bool) -> Void
    let onWidgetSizeChanged: (DashboardWidgetID, AppWidgetSize) -> Void
    let onWidgetPlacementChanged: (DashboardWidgetID, [DashboardWidgetID: AppWidgetPlacement]) -> Void
    let onOpenWidgetLibrary: (DashboardLayoutSlot?) -> Void
    let onSettingsSave: (AppSettings) -> Void
    let onSettingsClose: () -> Void
    let onCheckForUpdates: () -> Void
    let onOpenUpdate: () -> Void
    let onRevealLogs: () -> Void
}

@MainActor
final class NotchPanelWindowController {
    fileprivate enum ContentMode: Equatable {
        case dashboard
        case settings
    }

    private let panel: FloatingNotchPanel
    private let contentRefresh = PointerSafeContentRefresh()
    private var contentMode = ContentMode.dashboard
    private var settings = AppSettings.default
    /// Runs and publishes package widgets; package tiles read it from the environment.
    var packageHost: PackageWidgetHost?
    private var updateState = UpdateState.idle
    private var permissions: [PermissionItem] = PermissionCenter.snapshot()
    private var logPath = ""
    private var animationGeneration = 0
    /// Liquid Glass morph'u için pencere → SwiftUI açılış/kapanış kanalı.
    private let revealModel = NotchRevealModel()
    /// Called at the start of every dashboard show (before any animation).
    var onWillShow: (() -> Void)?
    /// Called once a hide animation has completed and was not superseded by a reopen.
    var onDidHide: (() -> Void)?
    private var usesNotchConnector = false
    /// Paneldeki ekranın menü çubuğu yüksekliği; çentiksiz ekranda 0.
    private var menuBarHeight = 0.0
    private var dashboardPanelSize: NotchPanelDashboardSize {
        NotchPanelLayout.dashboardPanelSize(for: settings.canvasSize, pageCount: settings.dashboardPages.count)
    }
    /// Pencerenin gövde boyutu (çentik köprüsü hariç). Ada düzeninde en büyük sekmeye (ızgara
    /// ya da ada) göre; klasik düzende ızgara boyutudur.
    private var dashboardBodySize: NotchPanelDashboardSize {
        guard contentMode == .dashboard, settings.dashboardAppearance.liquidGlass.islandLayoutActive else {
            return dashboardPanelSize
        }
        let window = IslandLayoutMetrics.windowBodySize(gridSize: IslandLayoutMetrics.gridSize(settings: settings))
        return NotchPanelDashboardSize(width: Double(window.width), height: Double(window.height))
    }
    private var dashboardConnectorHeight: Double {
        guard usesNotchConnector else { return 0 }
        return max(
            NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: dashboardBodySize.width).height,
            menuBarHeight
        )
    }
    private var size: NSSize {
        if contentMode == .settings {
            return NSSize(width: max(dashboardPanelSize.width, 760), height: 640)
        }

        if islandLayoutActive {
            // Ada düzeni: gövde + çentik bölgesi + alttaki sekme çubuğu şeridi + şeffaf paylar
            // (yay aşımı ve ters yaylar için). Üst kenar ve yatay merkez değişmez.
            let window = IslandLayoutMetrics.windowSize(
                gridSize: IslandLayoutMetrics.gridSize(settings: settings),
                connectorHeight: CGFloat(dashboardConnectorHeight)
            )
            return NSSize(width: window.width, height: window.height)
        }

        return NSSize(
            width: dashboardBodySize.width,
            height: dashboardBodySize.height + dashboardConnectorHeight
        )
    }
    private var islandLayoutActive: Bool {
        contentMode == .dashboard && settings.dashboardAppearance.liquidGlass.islandLayoutActive
    }
    private var refreshHealth: RefreshHealth?
    private var actions = NotchPanelActions(
        onRefresh: {},
        onRequestPermissions: {},
        onSettings: {},
        onClose: {},
        onQuit: {},
        onFilesDropped: { _ in },
        onHoverChanged: { _ in },
        onWidgetVisibilityChanged: { _, _ in },
        onWidgetSizeChanged: { _, _ in },
        onWidgetPlacementChanged: { _, _ in },
        onOpenWidgetLibrary: { _ in },
        onSettingsSave: { _ in },
        onSettingsClose: {},
        onCheckForUpdates: {},
        onOpenUpdate: {},
        onRevealLogs: {}
    )

    var isVisible: Bool {
        panel.isVisible
    }

    var screen: NSScreen? {
        panel.screen
    }

    var windowForChildPanels: NSWindow {
        panel
    }

    init() {
        panel = FloatingNotchPanel(
            contentRect: NSRect(
                origin: .zero,
                size: NSSize(
                    width: NotchPanelLayout.dashboardPanelSize(for: AppSettings.default.canvasSize).width,
                    height: NotchPanelLayout.dashboardPanelSize(for: AppSettings.default.canvasSize).height
                )
            ),
            styleMask: [.borderless, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.isOpaque = false
        panel.hasShadow = false
        panel.becomesKeyOnlyIfNeeded = true
        applyWindowDraggingPolicy()
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentViewController = makeHostingController()
        // Yoğunluk, şekil ve ekran başına cam tercihleri pencere boyutunu ve çizimi değiştirir.
        for name in [IslandCustomizationRuntime.didChange, IslandScreenPreferences.didChange] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.render()
                    self?.reposition(on: self?.panel.screen ?? NSScreen.main)
                }
            }
        }
    }

    /// Ada düzeni yalnızca panel görünürken ve düzen açıkken veri yoklar.
    private func updateIslandVisibility(_ visible: Bool) {
        IslandModel.shared.setPanelVisible(visible && settings.dashboardAppearance.liquidGlass.islandLayoutActive)
    }

    func configure(actions: NotchPanelActions) {
        self.actions = actions
        IslandModel.shared.onRequestCalendarAccess = actions.onRequestPermissions
        render()
    }

    func update(refreshHealth: RefreshHealth?) {
        self.refreshHealth = refreshHealth
        render()
        reposition(on: panel.screen ?? NSScreen.main)
    }

    func updateSettings(_ settings: AppSettings) {
        if self.settings != settings {
            self.settings = settings
            render()
        }
        // Preview changes content first; saving must still apply window geometry.
        reposition(on: panel.screen ?? NSScreen.main)
    }

    func previewSettings(_ settings: AppSettings) {
        guard self.settings != settings else { return }
        self.settings = settings
        render()
    }

    func updateSettingsAuxiliaryState(updateState: UpdateState, permissions: [PermissionItem], logPath: String) {
        guard self.updateState != updateState || self.permissions != permissions || self.logPath != logPath else { return }
        self.updateState = updateState
        self.permissions = permissions
        self.logPath = logPath
        render()
        reposition(on: panel.screen ?? NSScreen.main)
    }

    func showSettings(_ settings: AppSettings) {
        self.settings = settings
        contentMode = .settings
        applyWindowDraggingPolicy()
        render()
        reposition(on: panel.screen ?? NSScreen.main)
    }

    func showDashboard() {
        contentMode = .dashboard
        applyWindowDraggingPolicy()
        render()
        reposition(on: panel.screen ?? NSScreen.main)
    }

    func show(on screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else {
            return
        }

        onWillShow?()
        if contentMode == .dashboard { IslandFeedback.play(.islandOpen) }
        updateIslandVisibility(true)
        move(to: screen)
        render()
        animationGeneration += 1
        let generation = animationGeneration
        let finalFrame = NSRect(origin: origin(on: screen), size: size)
        if usesMorphTransition {
            showWithMorph(finalFrame: finalFrame, on: screen, generation: generation)
            return
        }
        // Morph dışı yollar panelin tam açık görünümünü bekler.
        revealModel.setExpanded(true, animated: false)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(finalFrame, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            return
        }

        let animation = contentMode == .dashboard ? settings.dashboardOpeningAnimation : .fade
        switch animation {
        case .dynamicIsland:
            animateOpen(
                from: DynamicIslandPanelTransition.collapsedFrame(
                    from: finalFrame, connectorHeight: dashboardConnectorHeight
                ),
                to: finalFrame,
                initialAlpha: DynamicIslandPanelTransition.collapsedAlpha,
                duration: DynamicIslandPanelTransition.duration,
                timing: DynamicIslandPanelTransition.openingTiming
            )

        case .slideDown:
            animateOpen(
                from: finalFrame.offsetBy(dx: 0, dy: 26),
                to: finalFrame,
                initialAlpha: 0.35,
                duration: 0.34,
                timing: CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            )

        case .softScale:
            animateOpen(
                from: scaledFrame(finalFrame, scale: 0.88),
                to: finalFrame,
                initialAlpha: 0.25,
                duration: 0.32,
                timing: CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            )

        case .fade:
            animateOpen(
                from: finalFrame,
                to: finalFrame,
                initialAlpha: 0,
                duration: 0.24,
                timing: CAMediaTimingFunction(name: .easeOut)
            )

        case .bounce:
            let startFrame = finalFrame.offsetBy(dx: 0, dy: 30)
            let overshootFrame = finalFrame.offsetBy(dx: 0, dy: -7)
            panel.setFrame(startFrame, display: true)
            panel.alphaValue = 0.2
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.28
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.18, 0.88, 0.24, 1.12)
                panel.animator().setFrame(overshootFrame, display: false)
                panel.animator().alphaValue = 1
            } completionHandler: {
                Task { @MainActor in
                    guard generation == self.animationGeneration else { return }
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.14
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        self.panel.animator().setFrame(finalFrame, display: false)
                    }
                }
            }

        case .horizontalExpand:
            animateOpen(
                from: horizontallyScaledFrame(finalFrame, scale: 0.38),
                to: finalFrame,
                initialAlpha: 0.18,
                duration: 0.38,
                timing: CAMediaTimingFunction(controlPoints: 0.16, 1, 0.30, 1)
            )

        case .floatUp:
            animateOpen(
                from: finalFrame.offsetBy(dx: 0, dy: -34),
                to: finalFrame,
                initialAlpha: 0.16,
                duration: 0.40,
                timing: CAMediaTimingFunction(controlPoints: 0.16, 1, 0.30, 1)
            )

        case .sideGlide:
            animateOpen(
                from: finalFrame.offsetBy(dx: -52, dy: 0),
                to: finalFrame,
                initialAlpha: 0.12,
                duration: 0.38,
                timing: CAMediaTimingFunction(controlPoints: 0.18, 0.88, 0.24, 1)
            )

        case .elasticPop:
            animateOpenInTwoStages(
                from: scaledFrame(finalFrame, scale: 0.76),
                via: scaledFrame(finalFrame, scale: 1.025),
                to: finalFrame,
                initialAlpha: 0.14,
                middleAlpha: 1,
                firstDuration: 0.29,
                secondDuration: 0.15,
                firstTiming: CAMediaTimingFunction(controlPoints: 0.16, 0.92, 0.22, 1.08),
                generation: generation
            )

        case .cinematicZoom:
            animateOpen(
                from: scaledFrame(finalFrame, scale: 1.075).offsetBy(dx: 0, dy: 8),
                to: finalFrame,
                initialAlpha: 0,
                duration: 0.46,
                timing: CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
            )
        }
    }

    /// Liquid Glass morph'u yalnızca dashboard modunda ve hareket azaltma kapalıyken çalışır.
    private var usesMorphTransition: Bool {
        contentMode == .dashboard
            && settings.dashboardAppearance.liquidGlass.morphTransitionActive
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// Pencere son boyutunda ve opak açılır; büyümeyi SwiftUI şekli yapar.
    private func showWithMorph(finalFrame: NSRect, on screen: NSScreen, generation: Int) {
        let wasVisible = panel.isVisible
        revealModel.collapsedNotchWidth = usesNotchConnector ? IslandScreenResolver.notchMetrics(for: screen)?.width : nil
        if !wasVisible {
            // İlk kare çentik boyutunda başlasın; sonra yaylı açılış gelir.
            revealModel.setExpanded(false, animated: false)
        }
        panel.setFrame(finalFrame, display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        Task { @MainActor in
            // Çökmüş ilk karenin çizilmesi için kısa bir tur bekle.
            try? await Task.sleep(for: .milliseconds(wasVisible ? 0 : 30))
            guard generation == self.animationGeneration else { return }
            self.revealModel.setExpanded(true, animated: true)
        }
    }

    private func animateOpen(
        from startFrame: NSRect,
        to finalFrame: NSRect,
        initialAlpha: CGFloat,
        duration: Double,
        timing: CAMediaTimingFunction
    ) {
        panel.setFrame(startFrame, display: true)
        panel.alphaValue = initialAlpha
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timing
            panel.animator().setFrame(finalFrame, display: false)
            panel.animator().alphaValue = 1
        }
    }

    private func animateOpenInTwoStages(
        from startFrame: NSRect,
        via middleFrame: NSRect,
        to finalFrame: NSRect,
        initialAlpha: CGFloat,
        middleAlpha: CGFloat,
        firstDuration: Double,
        secondDuration: Double,
        firstTiming: CAMediaTimingFunction,
        generation: Int
    ) {
        panel.setFrame(startFrame, display: true)
        panel.alphaValue = initialAlpha
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = firstDuration
            context.timingFunction = firstTiming
            panel.animator().setFrame(middleFrame, display: false)
            panel.animator().alphaValue = middleAlpha
        } completionHandler: {
            Task { @MainActor in
                guard generation == self.animationGeneration else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = secondDuration
                    context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    self.panel.animator().setFrame(finalFrame, display: false)
                    self.panel.animator().alphaValue = 1
                }
            }
        }
    }

    private func scaledFrame(_ frame: NSRect, scale: CGFloat) -> NSRect {
        let scaledSize = NSSize(width: frame.width * scale, height: frame.height * scale)
        return NSRect(
            x: frame.midX - scaledSize.width / 2,
            y: frame.midY - scaledSize.height / 2,
            width: scaledSize.width,
            height: scaledSize.height
        )
    }

    private func horizontallyScaledFrame(_ frame: NSRect, scale: CGFloat) -> NSRect {
        let width = frame.width * scale
        return NSRect(x: frame.midX - width / 2, y: frame.minY, width: width, height: frame.height)
    }

    func reposition(on screen: NSScreen?) {
        guard panel.isVisible, let screen = screen ?? NSScreen.main else {
            return
        }

        move(to: screen)
    }

    func hide() {
        animationGeneration += 1
        let generation = animationGeneration
        if usesMorphTransition && panel.isVisible {
            revealModel.setExpanded(false, animated: true)
            Task { @MainActor in
                let collapse = self.islandLayoutActive
                    ? NotchMorphMotion.islandCollapseDuration : NotchMorphMotion.collapseDuration
                try? await Task.sleep(for: .seconds(collapse))
                guard generation == self.animationGeneration else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                self.updateIslandVisibility(false)
                self.onDidHide?()
            }
            return
        }
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let usesIslandTransition = contentMode == .dashboard
            && settings.dashboardOpeningAnimation == .dynamicIsland
            && !reduceMotion
        let expandedFrame: NSRect
        if let screen = panel.screen ?? NSScreen.main {
            expandedFrame = NSRect(origin: origin(on: screen), size: size)
        } else {
            expandedFrame = panel.frame
        }
        let closeMotion = NotchMotionProfile(reduceMotion: reduceMotion)
        let hiddenFrame = usesIslandTransition
            ? DynamicIslandPanelTransition.collapsedFrame(
                from: expandedFrame, connectorHeight: dashboardConnectorHeight
            )
            : panel.frame.offsetBy(dx: 0, dy: closeMotion.closeYOffset)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = usesIslandTransition
                ? DynamicIslandPanelTransition.duration : closeMotion.closeDuration
            context.timingFunction = usesIslandTransition
                ? DynamicIslandPanelTransition.closingTiming
                : CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1)
            panel.animator().setFrame(hiddenFrame, display: false)
            panel.animator().alphaValue = usesIslandTransition
                ? DynamicIslandPanelTransition.collapsedAlpha : 0
        } completionHandler: {
            Task { @MainActor in
                guard generation == self.animationGeneration else {
                    return
                }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                self.updateIslandVisibility(false)
                self.onDidHide?()
            }
        }
    }

    private var rootView: NotchPanelRootView {
        applyWindowDraggingPolicy()
        applyWindowLevel()
        if islandLayoutActive {
            IslandModel.shared.prefetchIfNeeded()
        }
        return NotchPanelRootView(
            mode: contentMode,
            refreshHealth: refreshHealth,
            settings: settings,
            updateState: updateState,
            permissions: permissions,
            logPath: logPath,
            onRefresh: actions.onRefresh,
            onRequestPermissions: actions.onRequestPermissions,
            onSettings: actions.onSettings,
            onClose: actions.onClose,
            onQuit: actions.onQuit,
            onFilesDropped: actions.onFilesDropped,
            onHoverChanged: actions.onHoverChanged,
            onWidgetVisibilityChanged: actions.onWidgetVisibilityChanged,
            onWidgetSizeChanged: actions.onWidgetSizeChanged,
            onWidgetPlacementChanged: actions.onWidgetPlacementChanged,
            onOpenWidgetLibrary: actions.onOpenWidgetLibrary,
            onSettingsSave: actions.onSettingsSave,
            onSettingsClose: actions.onSettingsClose,
            onCheckForUpdates: actions.onCheckForUpdates,
            onOpenUpdate: actions.onOpenUpdate,
            onRevealLogs: actions.onRevealLogs,
            dashboardPanelWidth: CGFloat(dashboardBodySize.width),
            usesNotchConnector: usesNotchConnector,
            menuBarHeight: menuBarHeight,
            packageHost: packageHost,
            revealModel: revealModel,
            displayGlassMaterial: panel.screen.flatMap {
                IslandScreenPreferences.shared.settings(for: IslandScreenResolver.displayID(of: $0)).glassMaterial
            }
        )
    }

    /// Ada düzeninde panel menü çubuğunun bir kat altındadır: ada menü çubuğunun arkasına uzanır,
    /// saydam çubuktaki yazılar ve simgeler adanın üstünde görünmeye ve tıklanmaya devam eder.
    private func applyWindowLevel() {
        let islandActive = contentMode == .dashboard
            && settings.dashboardAppearance.liquidGlass.islandLayoutActive
        let level = islandActive ? NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue - 1) : .statusBar
        if panel.level != level {
            panel.level = level
        }
    }

    private func applyWindowDraggingPolicy() {
        let allowsDragging = contentMode == .settings && PanelChromePolicy.default.settingsPanelAllowsWindowDrag
        panel.isMovable = allowsDragging
        panel.isMovableByWindowBackground = allowsDragging
    }

    private func makeHostingController() -> NSHostingController<NotchPanelRootView> {
        let controller = NSHostingController(rootView: rootView)
        // Pencere boyutunu çentik animasyonu yönetir; sabit dashboard
        // içeriğinin minimum boyutu kapanırken küçülmeyi engellememeli.
        controller.sizingOptions = []
        if let view = controller.view as? NSHostingView<NotchPanelRootView> {
            view.sizingOptions = []
        }
        return controller
    }

    private func render() {
        updateIslandVisibility(panel.isVisible)
        contentRefresh.request(
            shouldDefer: { [weak self] in
                self?.panel.isVisible == true && NSEvent.pressedMouseButtons != 0
            },
            apply: { [weak self] in self?.applyLatestContent() }
        )
    }

    private func applyLatestContent() {
        guard let hostingController = panel.contentViewController as? NSHostingController<NotchPanelRootView> else {
            panel.contentViewController = makeHostingController()
            return
        }

        hostingController.rootView = rootView
    }

    private func origin(on screen: NSScreen) -> NSPoint {
        let topSafeAreaInset = Double(IslandScreenResolver.notchMetrics(for: screen)?.height ?? 0)
        let frame = screen.visibleFrame
        let topGap = NotchPanelLayout.dashboardTopGap(topSafeAreaInset: topSafeAreaInset)
        let appliesDashboardOffset = contentMode == .dashboard
        let offsetX = appliesDashboardOffset ? CGFloat(settings.dashboardOffsetX) : 0
        // Ayarlardaki pozitif Y, ekranda daha doğal şekilde aşağı yönü ifade eder.
        let offsetY = appliesDashboardOffset ? CGFloat(settings.dashboardOffsetY) : 0
        // Connector pencereyi yukarı doğru büyütür; dashboard gövdesinin eski
        // başlangıç noktası ve kullanıcının X–Y ayarları değişmeden kalır.
        let connectorCompensation = appliesDashboardOffset
            ? CGFloat(dashboardConnectorHeight)
            : 0
        return NSPoint(
            x: frame.midX - size.width / 2 + offsetX,
            y: frame.maxY - size.height - topGap - offsetY + connectorCompensation
        )
    }

    private func move(to screen: NSScreen) {
        let notch = contentMode == .dashboard ? IslandScreenResolver.notchMetrics(for: screen) : nil
        let shouldUseNotchConnector = notch != nil
        let screenMenuBarHeight = notch.map { max(Double($0.height), Double(screen.frame.maxY - screen.visibleFrame.maxY)) } ?? 0
        if usesNotchConnector != shouldUseNotchConnector || menuBarHeight != screenMenuBarHeight {
            usesNotchConnector = shouldUseNotchConnector
            menuBarHeight = screenMenuBarHeight
            render()
        }
        panel.setFrame(NSRect(origin: origin(on: screen), size: size), display: true)
    }
}

/// Keeps the hosting tree intact between mouse-down and mouse-up. A refresh
/// requested during a click is coalesced, never discarded, and reads the newest
/// controller state after the gesture finishes.
@MainActor
final class PointerSafeContentRefresh {
    private var pendingApply: (() -> Void)?
    private var waitTask: Task<Void, Never>?

    func request(shouldDefer: @escaping () -> Bool, apply: @escaping () -> Void) {
        pendingApply = apply
        guard shouldDefer() else {
            waitTask?.cancel()
            waitTask = nil
            flush()
            return
        }
        guard waitTask == nil else { return }
        waitTask = Task { @MainActor [weak self] in
            while shouldDefer() {
                do {
                    try await Task.sleep(for: .milliseconds(20))
                } catch {
                    return
                }
                guard self != nil else { return }
            }
            guard !Task.isCancelled, let self else { return }
            self.waitTask = nil
            self.flush()
        }
    }

    private func flush() {
        let apply = pendingApply
        pendingApply = nil
        apply?()
    }
}

private struct NotchPanelRootView: View {
    let mode: NotchPanelWindowController.ContentMode
    let refreshHealth: RefreshHealth?
    let settings: AppSettings
    let updateState: UpdateState
    let permissions: [PermissionItem]
    let logPath: String
    let onRefresh: () -> Void
    let onRequestPermissions: () -> Void
    let onSettings: () -> Void
    let onClose: () -> Void
    let onQuit: () -> Void
    let onFilesDropped: ([URL]) -> Void
    let onHoverChanged: (Bool) -> Void
    let onWidgetVisibilityChanged: (DashboardWidgetID, Bool) -> Void
    let onWidgetSizeChanged: (DashboardWidgetID, AppWidgetSize) -> Void
    let onWidgetPlacementChanged: (DashboardWidgetID, [DashboardWidgetID: AppWidgetPlacement]) -> Void
    let onOpenWidgetLibrary: (DashboardLayoutSlot?) -> Void
    let onSettingsSave: (AppSettings) -> Void
    let onSettingsClose: () -> Void
    let onCheckForUpdates: () -> Void
    let onOpenUpdate: () -> Void
    let onRevealLogs: () -> Void
    let dashboardPanelWidth: CGFloat
    let usesNotchConnector: Bool
    var menuBarHeight = 0.0
    let packageHost: PackageWidgetHost?
    let revealModel: NotchRevealModel
    /// Bu ekran için seçilmiş cam türü; `nil` = genel ayar.
    var displayGlassMaterial: LiquidGlassMaterial?

    var body: some View {
        Group {
            switch mode {
            case .dashboard:
                MacMaxxingNotchPanelView(
                    settings: settings,
                    onRefresh: onRefresh,
                    onSettings: onSettings,
                    onClose: onClose,
                    onQuit: onQuit,
                    onFilesDropped: onFilesDropped,
                    onHoverChanged: onHoverChanged,
                    onWidgetVisibilityChanged: onWidgetVisibilityChanged,
                    onWidgetSizeChanged: onWidgetSizeChanged,
                    onWidgetPlacementChanged: onWidgetPlacementChanged,
                    onOpenWidgetLibrary: onOpenWidgetLibrary,
                    onSettingsSave: onSettingsSave,
                    dashboardPanelWidth: dashboardPanelWidth,
                    usesNotchConnector: usesNotchConnector,
                    menuBarHeight: menuBarHeight,
                    reveal: revealModel
                )
            case .settings:
                SettingsPanelView(
                    settings: settings,
                    updateState: updateState,
                    permissions: permissions,
                    logPath: logPath,
                    onPreview: { _ in },
                    onSave: onSettingsSave,
                    onClose: onSettingsClose,
                    onCheckForUpdates: onCheckForUpdates,
                    onOpenUpdate: onOpenUpdate,
                    onRequestPermissions: onRequestPermissions,
                    onRevealLogs: onRevealLogs,
                    packageHost: packageHost
                )
                .frame(width: max(dashboardPanelWidth, 760), height: 640)
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.985)))
        .animation(.easeOut(duration: 0.16), value: mode)
        .environment(\.packageWidgetHost, packageHost)
        .environment(\.islandDisplayGlassMaterial, displayGlassMaterial)
    }
}

final class FloatingNotchPanel: NSPanel {
    // AppKit normalde pencereyi menü çubuğunun altına iter. Panel çentik köprüsüyle menü çubuğunun
    // arkasına uzanır; itilirse köprü boş bir bant olarak görünür ve üstteki siyah şeritle üst üste
    // binmek yerine yan yana durur, arada ölçeğe göre ince bir çizgi kalır.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        false
    }
}
