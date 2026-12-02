import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

enum SettingsEditingStateReloadPolicy {
    static func requiresReset(current: AppSettings, incoming: AppSettings) -> Bool { current != incoming }
}

enum SettingsWindowLayout {
    static let defaultSize = NSSize(width: 800, height: 640)
    static let minimumSize = NSSize(width: 760, height: 560)
    static let sizing = AppWindowSizing(defaultSize: defaultSize, minimumSize: minimumSize)

    static func initialSize(for visibleFrame: NSRect) -> NSSize {
        sizing.initialSize(for: visibleFrame)
    }
}

@MainActor
final class SettingsWindowController {
    private var panel: NSPanel?
    private let sizeGuard = AppWindowSizeGuard(sizing: SettingsWindowLayout.sizing)
    private let launchAtLoginUpdates = PassthroughSubject<LaunchAtLoginStatusUpdate, Never>()
    private let flushRequests = PassthroughSubject<Void, Never>()
    private var settings = AppSettings.default
    private var updateState = UpdateState.idle
    private var permissions: [PermissionItem] = PermissionCenter.snapshot()
    private var logPath = ""
    private var onPreview: (AppSettings) -> Void = { _ in }
    private var onSave: (AppSettings) -> Void = { _ in }
    private var onCheckForUpdates: () -> Void = {}
    private var onOpenUpdate: () -> Void = {}
    private var onRequestPermissions: () -> Void = {}
    private var onRevealLogs: () -> Void = {}
    private var onShowOnboarding: (() -> Void)?
    private var isApplyingLiveSettings = false
    private var initialSection: SettingsSection = .general
    /// Lets Settings → Widgets list and edit the package widgets placed on the page.
    var packageHost: PackageWidgetHost?

    func show(
        settings: AppSettings,
        updateState: UpdateState,
        permissions: [PermissionItem],
        logPath: String,
        onPreview: @escaping (AppSettings) -> Void,
        onSave: @escaping (AppSettings) -> Void,
        onCheckForUpdates: @escaping () -> Void,
        onOpenUpdate: @escaping () -> Void,
        onRequestPermissions: @escaping () -> Void,
        onRevealLogs: @escaping () -> Void,
        onShowOnboarding: (() -> Void)? = nil,
        initialSection: SettingsSection = .general
    ) {
        self.onShowOnboarding = onShowOnboarding
        self.initialSection = initialSection
        self.settings = settings
        self.updateState = updateState
        self.permissions = permissions
        self.logPath = logPath
        self.onPreview = onPreview
        self.onSave = onSave
        self.onCheckForUpdates = onCheckForUpdates
        self.onOpenUpdate = onOpenUpdate
        self.onRequestPermissions = onRequestPermissions
        self.onRevealLogs = onRevealLogs

        let panel = panel ?? makePanel()
        if self.panel == nil {
            self.panel = panel
        }

        // Panel yeniden açılırken önceki SwiftUI @State taslağını taşımamalı.
        // Aksi halde dışarıda değiştirilen widget düzeni ilk renk değişiminde
        // eski taslakla birlikte yeniden kaydedilir.
        render(resetEditingState: true)
        // Her açılışta varsayılan çerçeveye dön.
        placeInitialFrame(for: panel)
        panel.orderFrontRegardless()
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    func update(
        settings: AppSettings,
        updateState: UpdateState,
        permissions: [PermissionItem],
        logPath: String
    ) {
        let settingsChanged = SettingsEditingStateReloadPolicy.requiresReset(
            current: self.settings,
            incoming: settings
        )
        let auxiliaryChanged = self.updateState != updateState || self.permissions != permissions || self.logPath != logPath
        self.settings = settings
        self.updateState = updateState
        self.permissions = permissions
        self.logPath = logPath
        guard panel?.isVisible == true else {
            return
        }
        guard !isApplyingLiveSettings else {
            return
        }
        guard settingsChanged || auxiliaryChanged else { return }

        render(resetEditingState: settingsChanged)
    }

    /// Writes a debounced edit that has not been saved yet (called before the app quits).
    func flushPendingEdits() {
        flushRequests.send()
    }

    func updateLaunchAtLoginStatus(_ enabled: Bool, settings: AppSettings) {
        let previous = self.settings.launchAtLogin
        self.settings = settings
        // Keep page/name/slider drafts and pending saves intact when a slow
        // system reply arrives. A whole new hosting controller would lose them.
        launchAtLoginUpdates.send(LaunchAtLoginStatusUpdate(previous: previous, confirmed: enabled))
    }

    func refreshLanguage(screenshotStatus: ScreenshotScanStatus? = nil) {
        panel?.title = L10n.text(.settingsTitle)
        permissions = PermissionCenter.snapshot(screenshotStatus: screenshotStatus)
        if panel?.isVisible == true { render() }
    }

    private func close() {
        panel?.close()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: SettingsWindowLayout.defaultSize),
            styleMask: [.titled, .resizable, .utilityWindow, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.text(.settingsTitle)
        panel.titleVisibility = .hidden
        panel.delegate = sizeGuard
        panel.backgroundColor = .clear
        panel.appearance = nil
        panel.isOpaque = false
        panel.hasShadow = true
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = true
        panel.isMovableByWindowBackground = true
        AppWindowChrome.configure(panel)
        return panel
    }

    private func placeInitialFrame(for panel: NSPanel) {
        panel.place(SettingsWindowLayout.sizing, on: NSScreen.main)
    }

    private func render(resetEditingState: Bool = false) {
        let rootView = SettingsPanelView(
            settings: settings,
            updateState: updateState,
            permissions: permissions,
            logPath: logPath,
            onPreview: onPreview,
            onSave: { [weak self] newSettings in
                guard let self else {
                    return
                }

                self.isApplyingLiveSettings = true
                self.onSave(newSettings)
                self.isApplyingLiveSettings = false
            },
            onClose: { [weak self] in
                self?.close()
            },
            onCheckForUpdates: onCheckForUpdates,
            onOpenUpdate: onOpenUpdate,
            onRequestPermissions: onRequestPermissions,
            onRevealLogs: onRevealLogs,
            onShowOnboarding: onShowOnboarding,
            initialSection: initialSection,
            launchAtLoginUpdates: launchAtLoginUpdates.eraseToAnyPublisher(),
            packageHost: packageHost,
            flushRequests: flushRequests.eraseToAnyPublisher()
        )

        if !resetEditingState,
           let hostingController = panel?.contentViewController as? NSHostingController<SettingsPanelView> {
            hostingController.rootView = rootView
        } else {
            panel?.setSwiftUIContent(rootView)
        }
    }
}

struct LaunchAtLoginStatusUpdate {
    let previous: Bool
    let confirmed: Bool

    func reconciled(with draft: Bool) -> Bool {
        draft == previous ? confirmed : draft
    }
}
