import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

enum SettingsEditingStateReloadPolicy {
    static func requiresReset(current: AppSettings, incoming: AppSettings) -> Bool {
        current != incoming
    }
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

struct SettingsPanelView: View {
    private let launchAtLoginUpdates: AnyPublisher<LaunchAtLoginStatusUpdate, Never>
    private let flushRequests: AnyPublisher<Void, Never>
    @ObservedObject private var language = AppLanguageStore.shared
    @Environment(\.colorScheme) private var systemColorScheme
    let updateState: UpdateState
    let permissions: [PermissionItem]
    let logPath: String
    let onPreview: (AppSettings) -> Void
    let onSave: (AppSettings) -> Void
    let onClose: () -> Void
    let onCheckForUpdates: () -> Void
    let onOpenUpdate: () -> Void
    let onRequestPermissions: () -> Void
    let onRevealLogs: () -> Void
    let onShowOnboarding: (() -> Void)?
    private let packageHost: PackageWidgetHost?

    @State private var permissionsRefreshInProgress = false
    @State private var refreshedPermissions: [PermissionItem]?
    @State private var permissionInProgress: PermissionKind?
    @State private var permissionFeedback: [PermissionKind: String] = [:]

    @State private var selectedSection: SettingsSection
    @State private var refreshIntervalSeconds: Int
    @State private var showsTopBarHandle: Bool
    @AppStorage(IslandTextSize.defaultsKey) private var interfaceTextSize = IslandTextSize.normal.rawValue
    @AppStorage(IslandGesturePreferences.opensOnScrollKey) private var gestureOpensOnScroll = true
    @AppStorage(IslandGesturePreferences.switchesTabsKey) private var gestureSwitchesTabs = true
    @AppStorage(IslandGesturePreferences.skipsTracksKey) private var gestureSkipsTracks = true
    @AppStorage(OutsideClickPreferences.closesOnOutsideClickKey) private var closesOnOutsideClick = true
    @State private var keepsMediaPlayerVisible: Bool
    @State private var topCapsuleOffsetX: Int
    @State private var topCapsuleOffsetY: Int
    @State private var topCapsuleSizePercentage: Int
    @State private var topCapsuleWidthAdjustment: Int
    @State private var mediaPlayerOpacity: Double
    @State private var theme: AppTheme
    @State private var dashboardOpacity: Double
    @State private var detailPanelOpacity: Double
    @State private var dashboardOffsetX: Int
    @State private var dashboardOffsetY: Int
    @State private var dashboardOpeningAnimation: DashboardOpeningAnimation
    @State private var notchHiderEnabled: Bool
    @State private var dashboardBackgroundColor: Color
    @State private var dashboardWidgetColor: Color
    @State private var dashboardButtonColor: Color
    @State private var dashboardBorderColor: Color
    @State private var dashboardUsesDarkOverlay: Bool
    @State private var notchConnectorStyle: DashboardNotchConnectorStyle
    @State private var notchConnectorWidthPercentage: Int
    @State private var liquidGlass: LiquidGlassAppearance
    @State private var iconPreferences = AppIconPersonalization.shared.preferences
    @State private var notchExtras: NotchExtrasPreferences
    @ObservedObject private var audioLevelStatus = AudioLevelStatusModel.shared
    @State private var launchAtLogin: Bool
    @State private var visibleWidgets: [DashboardWidgetID]
    @State private var widgetSizes: [DashboardWidgetID: AppWidgetSize]
    @State private var widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
    @State private var widgetPreferences: [DashboardWidgetID: WidgetPreferences]
    @State private var packageWidgetSettings: [String: [String: JSONValue]]
    @State private var removedBundledPackages: Set<WidgetPackageID>
    @State private var expandedPackageSettings: WidgetPackageID?
    /// Bumped when installed package presentations change, so package rows refresh when records load.
    @State private var hostRevision = 0
    @State private var canvasColumns: Int
    @State private var canvasRows: Int
    @State private var dashboardTemplateID: String?
    @State private var dashboardPages: [DashboardPage]
    @State private var activeDashboardPageID: UUID
    @State private var dashboardPageTransitionAxis: DashboardPageTransitionAxis
    @State private var capsuleMetric: CapsuleMetric
    @State private var widgetHoverEffect: WidgetHoverEffect
    @State private var hoverOpenDelayMilliseconds: Int
    @State private var hoverCloseDelayMilliseconds: Int
    @State private var browserMediaControlsEnabled: Bool
    @State private var screenshotShelfEnabled: Bool
    @State private var screenshotShelfReplacesSystemThumbnail: Bool
    @State private var pendingSaveTask: Task<Void, Never>?

    init(
        settings: AppSettings,
        updateState: UpdateState,
        permissions: [PermissionItem],
        logPath: String,
        onPreview: @escaping (AppSettings) -> Void,
        onSave: @escaping (AppSettings) -> Void,
        onClose: @escaping () -> Void,
        onCheckForUpdates: @escaping () -> Void,
        onOpenUpdate: @escaping () -> Void,
        onRequestPermissions: @escaping () -> Void,
        onRevealLogs: @escaping () -> Void,
        onShowOnboarding: (() -> Void)? = nil,
        initialSection: SettingsSection = .general,
        launchAtLoginUpdates: AnyPublisher<LaunchAtLoginStatusUpdate, Never> = Empty().eraseToAnyPublisher(),
        packageHost: PackageWidgetHost? = nil,
        flushRequests: AnyPublisher<Void, Never> = Empty().eraseToAnyPublisher()
    ) {
        self.launchAtLoginUpdates = launchAtLoginUpdates
        self.flushRequests = flushRequests
        self.packageHost = packageHost
        self.updateState = updateState
        self.permissions = permissions
        self.logPath = logPath
        self.onPreview = onPreview
        self.onSave = onSave
        self.onClose = onClose
        self.onCheckForUpdates = onCheckForUpdates
        self.onOpenUpdate = onOpenUpdate
        self.onRequestPermissions = onRequestPermissions
        self.onRevealLogs = onRevealLogs
        self.onShowOnboarding = onShowOnboarding
        _selectedSection = State(initialValue: initialSection)
        _refreshIntervalSeconds = State(initialValue: settings.refreshIntervalSeconds)
        _showsTopBarHandle = State(initialValue: settings.showsTopBarHandle)
        _keepsMediaPlayerVisible = State(initialValue: settings.keepsMediaPlayerVisible)
        _topCapsuleOffsetX = State(initialValue: settings.topCapsuleOffsetX)
        _topCapsuleOffsetY = State(initialValue: settings.topCapsuleOffsetY)
        _topCapsuleSizePercentage = State(initialValue: settings.topCapsuleSizePercentage)
        _topCapsuleWidthAdjustment = State(initialValue: settings.topCapsuleWidthAdjustment)
        _mediaPlayerOpacity = State(initialValue: settings.mediaPlayerOpacity)
        _theme = State(initialValue: settings.theme)
        _dashboardOpacity = State(initialValue: settings.dashboardOpacity)
        _detailPanelOpacity = State(initialValue: settings.detailPanelOpacity)
        _dashboardOffsetX = State(initialValue: settings.dashboardOffsetX)
        _dashboardOffsetY = State(initialValue: settings.dashboardOffsetY)
        _dashboardOpeningAnimation = State(initialValue: settings.dashboardOpeningAnimation)
        _notchHiderEnabled = State(initialValue: settings.notchHiderEnabled)
        _dashboardBackgroundColor = State(initialValue: settings.dashboardAppearance.backgroundColor.swiftUIColor)
        _dashboardWidgetColor = State(initialValue: settings.dashboardAppearance.widgetColor.swiftUIColor)
        _dashboardButtonColor = State(initialValue: settings.dashboardAppearance.buttonColor.swiftUIColor)
        _dashboardBorderColor = State(initialValue: settings.dashboardAppearance.borderColor.swiftUIColor)
        _dashboardUsesDarkOverlay = State(initialValue: settings.dashboardAppearance.usesDarkOverlay)
        _notchConnectorStyle = State(initialValue: settings.dashboardAppearance.notchConnectorStyle)
        _notchConnectorWidthPercentage = State(initialValue: settings.dashboardAppearance.notchConnectorWidthPercentage)
        _liquidGlass = State(initialValue: settings.dashboardAppearance.liquidGlass)
        _notchExtras = State(initialValue: settings.dashboardAppearance.notchExtras)
        _launchAtLogin = State(initialValue: settings.launchAtLogin)
        _visibleWidgets = State(initialValue: settings.visibleWidgets)
        _widgetSizes = State(initialValue: settings.widgetSizes)
        _widgetPlacements = State(initialValue: settings.widgetPlacements)
        _widgetPreferences = State(initialValue: settings.widgetPreferences)
        _packageWidgetSettings = State(initialValue: settings.packageWidgetSettings)
        _removedBundledPackages = State(initialValue: settings.removedBundledPackages)
        _canvasColumns = State(initialValue: settings.canvasSize.columns)
        _canvasRows = State(initialValue: settings.canvasSize.rows)
        _dashboardTemplateID = State(initialValue: settings.dashboardTemplateID)
        _dashboardPages = State(initialValue: settings.dashboardPages)
        _activeDashboardPageID = State(initialValue: settings.activeDashboardPageID)
        _dashboardPageTransitionAxis = State(initialValue: settings.dashboardPageTransitionAxis)
        _capsuleMetric = State(initialValue: settings.capsuleMetric)
        _widgetHoverEffect = State(initialValue: settings.widgetHoverEffect)
        _hoverOpenDelayMilliseconds = State(initialValue: settings.hoverOpenDelayMilliseconds)
        _hoverCloseDelayMilliseconds = State(initialValue: settings.hoverCloseDelayMilliseconds)
        _browserMediaControlsEnabled = State(initialValue: settings.browserMediaControlsEnabled)
        _screenshotShelfEnabled = State(initialValue: settings.screenshotShelfEnabled)
        _screenshotShelfReplacesSystemThumbnail = State(initialValue: settings.screenshotShelfReplacesSystemThumbnail)
        _pendingSaveTask = State(initialValue: nil)
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            HStack(spacing: 0) {
                sidebar

                Divider()
                    .overlay(separatorColor)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsInlineNotice()
                        selectedContent
                    }
                    .padding(18)
                }
                .appScrollStyle()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            footer
        }
        .background(settingsBackground)
        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .stroke(separatorColor, lineWidth: 1)
        )
        .preferredColorScheme(theme == .system ? nil : (theme == .dark ? .dark : .light))
        .environment(\.locale, L10n.currentLocale)
        .tint(dashboardButtonColor)
        .animation(.easeOut(duration: 0.16), value: selectedSection)
        .animation(.easeOut(duration: 0.16), value: visibleWidgets)
        .onReceive(launchAtLoginUpdates) { update in
            launchAtLogin = update.reconciled(with: launchAtLogin)
        }
        .onReceive(flushRequests) { _ in
            flushPendingSave()
        }
        .onChange(of: currentSettings) { _, newSettings in
            onPreview(newSettings)
            scheduleSave(newSettings)
        }
        .onDisappear {
            flushPendingSave()
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Button(action: closeSettings) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .appInteractiveHover()
            .foregroundStyle(primaryTextColor)
            .background(Circle().fill(controlSurfaceColor))
            .accessibilityLabel(L10n.tr("Panele dön"))
            .help(L10n.tr("Panele dön"))

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L10n.text(.settingsTitle))
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(verbatim: L10n.text(.settingsSubtitle))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
            }
            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            .overlay(SettingsWindowDragRegion())
            .help(L10n.tr("Ayarlar panelini taşımak için sürükle"))

            Button(L10n.tr("Tamam"), action: closeSettings)
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .appInteractiveHover()
            .controlSize(.regular)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
    }

    private var sidebar: some View {
        GeometryReader { geometry in
            ScrollView {
                sidebarContent
                    .padding(14)
                    .frame(minHeight: geometry.size.height, alignment: .top)
            }
            .appScrollStyle()
        }
        .frame(width: 190)
    }

    private var sidebarContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(SettingsSection.allCases, id: \.self) { section in
                Button {
                    selectedSection = section
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: section.systemImage)
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 18)
                        Text(section.title)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .appInteractiveHover(scale: 1.012)
                .foregroundStyle(selectedSection == section ? primaryTextColor : secondaryTextColor)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(selectedSection == section ? selectedSurfaceColor : Color.clear)
                )
                .accessibilityLabel(section.title)
            }

            Spacer(minLength: 12)

            settingsSummary
        }
    }

    @ViewBuilder
    private var selectedContent: some View {
        switch selectedSection {
        case .general:
            generalSection
        case .panel:
            panelSection
        case .dynamicIsland:
            dynamicIslandSection
        case .appearance:
            appearanceSection
        case .widgets:
            widgetSection
        case .behavior:
            behaviorSection
        case .permissions:
            permissionsSection
        case .updates:
            updatesSection
        case .logs:
            logsSection
        case .features:
            FeatureSettingsView(colorScheme: resolvedColorScheme)
        }
    }

    private var generalSection: some View {
        settingsCard(title: L10n.tr("Genel"), systemImage: "gearshape") {
            settingRow(title: L10n.tr("Dil"), subtitle: L10n.tr("Uygulama dili anında uygulanır")) {
                Picker(L10n.tr("Dil"), selection: Binding(
                    get: { language.selection }, set: { language.select($0) }
                )) {
                    Text(L10n.tr("Sistem")).tag("system")
                    ForEach(L10n.availableLanguages, id: \.self) { code in
                        Text(verbatim: AppLanguageStore.displayName(for: code)).tag(code)
                    }
                }
                .labelsHidden()
                .frame(width: 210)
                .accessibilityIdentifier("settings.language")
            }
            settingRow(title: L10n.tr("Tema"), subtitle: L10n.tr("Uygulamanın açık/koyu görünümü")) {
                Picker(L10n.tr("Tema"), selection: $theme) {
                    Text(verbatim: L10n.tr("Sistem")).tag(AppTheme.system)
                    Text(verbatim: L10n.tr("Açık tema")).tag(AppTheme.light)
                    Text(verbatim: L10n.tr("Koyu tema")).tag(AppTheme.dark)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
                .appInteractiveHover(scale: 1.012)
            }

            settingRow(title: L10n.tr("Mac açılınca başlat"), subtitle: L10n.tr("MacMaxxing arka planda hazır başlar")) {
                Toggle("", isOn: $launchAtLogin)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(title: L10n.tr("Ayar yedeği"), subtitle: L10n.tr("Görünüm ve widget düzenini başka bir Mac'e taşı")) {
                HStack(spacing: 8) {
                    Button(L10n.tr("Dışa aktar")) { SettingsTransferService.exportSettings() }
                    Button(L10n.tr("İçe aktar")) {
                        flushPendingSave()
                        if SettingsTransferService.importSettings() {
                            onSave(SettingsStore().load())
                        }
                    }
                }
                .buttonStyle(.bordered)
                .appInteractiveHover()
            }
        }
    }

    private var panelSection: some View {
        VStack(spacing: 14) {
            dashboardPagesCard

            settingsCard(title: L10n.tr("Panel"), systemImage: "rectangle.topthird.inset.filled") {
            settingRow(title: L10n.tr("Canvas boyutu"), subtitle: L10n.tr("Panelde widgetlar için ayrılan alan")) {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(verbatim: L10n.tr("Sütun"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(secondaryTextColor)
                        Slider(
                            value: Binding(
                                get: { Double(canvasColumns) },
                                set: { canvasColumns = Int($0.rounded()) }
                            ),
                            in: Double(WidgetCanvasSize.allowedColumnRange.lowerBound)...Double(WidgetCanvasSize.allowedColumnRange.upperBound),
                            step: 1
                        )
                        .frame(width: 216)
                        .appInteractiveHover(scale: 1.006)
                        Text("\(canvasColumns)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 26, alignment: .trailing)
                    }

                    HStack(spacing: 8) {
                        Text(verbatim: L10n.tr("Satır"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(secondaryTextColor)
                        Picker(L10n.tr("Satır"), selection: $canvasRows) {
                            ForEach([2, 3, 4], id: \.self) { value in
                                Text("\(value)").tag(value)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 118)
                        .appInteractiveHover(scale: 1.012)
                    }
                }
                .onChange(of: canvasColumns) { _, _ in
                    discardTemplateIfCanvasChanged()
                }
                .onChange(of: canvasRows) { _, _ in
                    discardTemplateIfCanvasChanged()
                }
            }

            settingRow(title: L10n.tr("Yerleşim şablonu"), subtitle: L10n.tr("Hazır şablonda kutular sabit kalır; yalnızca içindeki widget değişir")) {
                Picker(L10n.tr("Yerleşim şablonu"), selection: $dashboardTemplateID) {
                    Text(verbatim: L10n.tr("Serbest düzen")).tag(String?.none)
                    ForEach(availableDashboardTemplates) { template in
                        Text(verbatim: L10n.templateAreas(title: template.title, count: template.slots.count))
                            .tag(Optional(template.id))
                    }
                }
                .labelsHidden()
                .frame(width: 250)
                .appInteractiveHover(scale: 1.008)
            }

            settingRow(title: L10n.tr("Dashboard konumu"), subtitle: L10n.tr("X: sola/sağa, Y: yukarı/aşağı hareket ettirir")) {
                VStack(alignment: .trailing, spacing: 8) {
                    dashboardOffsetControl(label: L10n.tr("X"), value: $dashboardOffsetX)
                    dashboardOffsetControl(label: L10n.tr("Y"), value: $dashboardOffsetY)

                    Button(L10n.tr("Ortala")) {
                        dashboardOffsetX = AppSettings.defaultDashboardOffsetX
                        dashboardOffsetY = AppSettings.defaultDashboardOffsetY
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .disabled(
                        dashboardOffsetX == AppSettings.defaultDashboardOffsetX
                            && dashboardOffsetY == AppSettings.defaultDashboardOffsetY
                    )
                }
            }

            settingRow(title: L10n.tr("Widget hover efekti"), subtitle: widgetHoverEffect.summary) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(controlSurfaceColor)
                        .overlay {
                            Image(systemName: "rectangle.on.rectangle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(primaryTextColor.opacity(0.72))
                        }
                        .frame(width: 42, height: 30)
                        .modifier(DashboardWidgetHoverModifier(
                            effect: widgetHoverEffect,
                            tint: dashboardButtonColor,
                            isHovering: true
                        ))

                    Picker(L10n.tr("Widget hover efekti"), selection: $widgetHoverEffect) {
                        ForEach(WidgetHoverEffect.allCases, id: \.self) { effect in
                            Text(effect.title).tag(effect)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .appInteractiveHover(scale: 1.008)
                }
            }
            }
        }
    }

    private var dashboardPagesCard: some View {
        settingsCard(title: L10n.tr("Dashboard Sayfaları"), systemImage: "rectangle.stack") {
            settingRow(title: L10n.tr("Düzenlenen sayfa"), subtitle: L10n.tr("Widget ve canvas ayarları seçili sayfaya uygulanır")) {
                Picker(
                    L10n.tr("Düzenlenen sayfa"),
                    selection: Binding(
                        get: { activeDashboardPageID },
                        set: { switchDashboardPage(to: $0) }
                    )
                ) {
                    ForEach(dashboardPages) { page in
                        Text(page.displayName).tag(page.id)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

            settingRow(title: L10n.tr("Sayfa adı"), subtitle: L10n.tr("Ana ekrandaki sayfa göstergesinde görünür")) {
                TextField(L10n.tr("Sayfa adı"), text: activeDashboardPageNameBinding)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)
            }

            settingRow(title: L10n.tr("Geçiş yönü"), subtitle: L10n.tr("Trackpad veya mouse sürüklemesinin yönü")) {
                Picker(L10n.tr("Geçiş yönü"), selection: $dashboardPageTransitionAxis) {
                    ForEach(DashboardPageTransitionAxis.allCases, id: \.self) { axis in
                        Text(axis.title).tag(axis)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 250)
            }

            settingRow(title: L10n.tr("Sayfa yönetimi"), subtitle: L10n.tr("Yeni sayfa boş oluşturulur; en fazla \(AppSettings.maximumDashboardPageCount) sayfa")) {
                HStack(spacing: 8) {
                    Button {
                        addDashboardPage()
                    } label: {
                        Label(L10n.tr("Boş sayfa ekle"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(dashboardPages.count >= AppSettings.maximumDashboardPageCount)

                    Button(role: .destructive) {
                        deleteActiveDashboardPage()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .disabled(dashboardPages.count <= 1)
                    .help(L10n.tr("Seçili sayfayı sil"))
                }
            }
        }
    }

    private var behaviorSection: some View {
        VStack(spacing: 14) {
            ContextProfilesSettingsView(colorScheme: resolvedColorScheme)
            IslandHideSettingsView(colorScheme: resolvedColorScheme)
            settingsCard(title: L10n.tr("Ekran Görüntüsü Rafı"), systemImage: "rectangle.stack") {
                settingRow(
                    title: L10n.tr("Yeni ekran görüntülerini rafta göster"),
                    subtitle: L10n.tr("Yeni çekimler sağ altta karar verene kadar yukarı doğru birikir")
                ) {
                    Toggle("", isOn: $screenshotShelfEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                        .accessibilityLabel(L10n.tr("Ekran Görüntüsü Rafı"))
                }

                settingRow(
                    title: L10n.tr("macOS önizlemesinin yerine kullan"),
                    subtitle: L10n.tr("Sistem önizlemesini kapatır; görüntüler MacMaxxing rafına daha hızlı gelir")
                ) {
                    Toggle("", isOn: $screenshotShelfReplacesSystemThumbnail)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(!screenshotShelfEnabled)
                        .appInteractiveHover(scale: 1.012)
                        .accessibilityLabel(L10n.tr("MacMaxxing rafını sistem önizlemesinin yerine kullan"))
                }

                VStack(alignment: .leading, spacing: 6) {
                    Label(L10n.tr("Sakla dosyayı yerinde bırakır; Sil Çöp Sepeti'ne taşır."), systemImage: "tray.and.arrow.down")
                    Label(L10n.tr("Bir görseli Codex, Finder, Mail veya başka bir uygulamaya sürükleyebilirsin."), systemImage: "hand.draw")
                }
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(secondaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            settingsCard(title: L10n.tr("Davranış"), systemImage: "cursorarrow.motionlines") {
                settingRow(title: L10n.tr("Yenileme hızı"), subtitle: L10n.tr("Düşük değer daha canlı, yüksek değer daha sakin çalışır")) {
                    Picker(L10n.tr("Yenileme"), selection: $refreshIntervalSeconds) {
                        ForEach(AppSettings.allowedRefreshIntervals, id: \.self) { value in
                            Text(verbatim: L10n.tr("\(value) sn")).tag(value)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                    .appInteractiveHover(scale: 1.012)
                }
            }
        }
    }

    private var dynamicIslandSection: some View {
        VStack(spacing: 14) {
            settingsCard(title: L10n.tr("Üst kapsül"), systemImage: "capsule") {
                settingRow(title: L10n.tr("Üst kapsülü göster"), subtitle: L10n.tr("Menü çubuğu altındaki mini island görünümü")) {
                    Toggle("", isOn: $showsTopBarHandle)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(title: L10n.tr("Kapsül konumu"), subtitle: L10n.tr("X: sola/sağa, Y: yukarı/aşağı hareket ettirir")) {
                    VStack(alignment: .trailing, spacing: 8) {
                        topCapsuleOffsetControl(label: L10n.tr("X"), value: $topCapsuleOffsetX)
                        topCapsuleOffsetControl(label: L10n.tr("Y"), value: $topCapsuleOffsetY)

                        Button(L10n.tr("Ortala")) {
                            topCapsuleOffsetX = AppSettings.defaultTopCapsuleOffsetX
                            topCapsuleOffsetY = AppSettings.defaultTopCapsuleOffsetY
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .disabled(
                            topCapsuleOffsetX == AppSettings.defaultTopCapsuleOffsetX
                                && topCapsuleOffsetY == AppSettings.defaultTopCapsuleOffsetY
                        )
                    }
                }

                settingRow(title: L10n.tr("Kapsül boyutu"), subtitle: L10n.tr("Üst kapsülü orantılı olarak büyütür veya küçültür")) {
                    topCapsuleSizeControl
                }

                settingRow(title: L10n.tr("Kapsül genişliği"), subtitle: L10n.tr("Yüksekliği değiştirmeden sağa ve sola piksel bazında genişletir")) {
                    topCapsuleWidthControl
                }

                settingRow(
                    title: L10n.tr("Medya oynatıcıyı hep göster"),
                    subtitle: L10n.tr("Dashboard kapalıyken de üst çubukta kompakt oynatıcı görünür")
                ) {
                    Toggle("", isOn: $keepsMediaPlayerVisible)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(
                    title: L10n.tr("Medya oynatıcı opaklığı"),
                    subtitle: L10n.tr("%100 tam siyah; kamera çentiğiyle aynı koyulukta görünür")
                ) {
                    opacitySlider(value: $mediaPlayerOpacity, range: AppSettings.mediaPlayerOpacityRange)
                }

                settingRow(title: L10n.tr("Kapsül bilgisi"), subtitle: L10n.tr("Mini island içinde hangi veri görünsün")) {
                    Picker(L10n.tr("Kapsül bilgisi"), selection: $capsuleMetric) {
                        ForEach(CapsuleMetric.allCases, id: \.self) { metric in
                            Text(title(for: metric)).tag(metric)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                    .appInteractiveHover(scale: 1.012)
                }
            }

            settingsCard(title: L10n.tr("Kaydırma hareketleri"), systemImage: "hand.draw") {
                settingRow(title: L10n.tr("Aşağı kaydırarak aç"), subtitle: L10n.tr("Çentik üzerinde iki parmakla aşağı kaydır; yukarı kaydırmak adayı kapatır")) {
                    Toggle("", isOn: $gestureOpensOnScroll).labelsHidden().toggleStyle(.switch)
                }
                settingRow(title: L10n.tr("Kaydırarak sekme değiştir"), subtitle: L10n.tr("Açık adada iki parmakla yana kaydırarak sekmeler arasında geç")) {
                    Toggle("", isOn: $gestureSwitchesTabs).labelsHidden().toggleStyle(.switch)
                }
                settingRow(title: L10n.tr("Çentikte kaydırarak şarkı değiştir"), subtitle: L10n.tr("Kapalı çentik üzerinde iki parmakla yana kaydırarak sonraki veya önceki şarkıya geç")) {
                    Toggle("", isOn: $gestureSkipsTracks).labelsHidden().toggleStyle(.switch)
                }
            }

            IslandScreenSettingsCards(textColor: primaryTextColor)

            settingsCard(title: L10n.tr("Görünüm"), systemImage: "paintpalette") {
                settingRow(
                    title: L10n.tr("Koyu dashboard katmanı"),
                    subtitle: L10n.tr("Siyah renk seçiliyken tam siyah; diğer renkleri koyulaştırır")
                ) {
                    Toggle(L10n.tr("Koyu dashboard katmanı"), isOn: $dashboardUsesDarkOverlay)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                notchConnectorStylePicker

                settingRow(
                    title: L10n.tr("Çentik bağlantısı genişliği"),
                    subtitle: L10n.tr("Çentiği panele bağlayan üst bölümü daraltır veya genişletir")
                ) {
                    notchConnectorWidthControl
                }

            }

            settingsCard(title: L10n.tr("Davranış"), systemImage: "cursorarrow.motionlines") {
                settingRow(
                    title: L10n.tr("Açılış animasyonu"),
                    subtitle: liquidGlass.morphTransitionActive
                        ? L10n.tr("Liquid Glass açılışı kullanılıyor")
                        : dashboardOpeningAnimation.summary
                ) {
                    Picker(L10n.tr("Açılış animasyonu"), selection: $dashboardOpeningAnimation) {
                        ForEach(DashboardOpeningAnimation.allCases, id: \.self) { animation in
                            Text(animation.title).tag(animation)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .disabled(liquidGlass.morphTransitionActive)
                    .appInteractiveHover(scale: 1.008)
                }

                settingRow(title: L10n.tr("Tarayıcı medya kontrolleri"), subtitle: L10n.tr("YouTube ve tarayıcı oynatıcıları için medya komutları")) {
                    Toggle("", isOn: $browserMediaControlsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(title: L10n.tr("Çentiği gizle"), subtitle: L10n.tr("Duvar kâğıdının üstüne siyah bant ekler; hareketli duvar kâğıtları açıkken durağan kalır, kapatınca orijinali geri gelir")) {
                    Toggle("", isOn: $notchHiderEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(title: L10n.tr("Açılma gecikmesi"), subtitle: L10n.tr("İşaretçiyle açılma ve kapanma için bekleme süresi")) {
                    Picker(L10n.tr("Açılma gecikmesi"), selection: $hoverOpenDelayMilliseconds) {
                        ForEach(AppSettings.allowedHoverOpenDelays, id: \.self) { delay in
                            Text("\(delay) ms").tag(delay)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                settingRow(title: L10n.tr("Kapanma gecikmesi"), subtitle: L10n.tr("İşaretçiyle açılma ve kapanma için bekleme süresi")) {
                    Picker(L10n.tr("Kapanma gecikmesi"), selection: $hoverCloseDelayMilliseconds) {
                        ForEach(AppSettings.allowedHoverCloseDelays, id: \.self) { delay in
                            Text("\(delay) ms").tag(delay)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                settingRow(title: L10n.tr("Dışarı tıklayınca kapat"), subtitle: L10n.tr("Panelin dışında bir yere tıklayınca ada ve menü çubuğu paneli kapanır")) {
                    Toggle("", isOn: $closesOnOutsideClick)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }
            }
        }
    }

    private var appearanceSection: some View {
        VStack(spacing: 14) {
            // Yeni görünüm ve çentik özellikleri, bulunması kolay olsun diye sayfanın en üstünde.
            liquidGlassPreview
            AppearancePresetsSettingsView(colorScheme: resolvedColorScheme)

            primarySettingsCard(title: L10n.tr("Liquid Glass"), systemImage: "sparkles") {
                liquidGlassSettings
            }

            settingsCard(title: L10n.tr("Okunabilirlik"), systemImage: "textformat.size") {
                settingRow(
                    title: L10n.tr("Arayüz metin boyutu"),
                    subtitle: L10n.tr("Ada ve çentik yüzeylerindeki yazıları büyütür veya küçültür; widget başlıkları sabit kalır")
                ) {
                    Picker(L10n.tr("Arayüz metin boyutu"), selection: $interfaceTextSize) {
                        ForEach(IslandTextSize.allCases) { size in
                            Text(verbatim: size.title).tag(size.rawValue)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
            }

            primarySettingsCard(title: L10n.tr("Çentik özellikleri"), systemImage: "rectangle.topthird.inset.filled") {
                notchExtrasSettings
            }

            primarySettingsCard(title: L10n.tr("Canlı aktivite görünümü"), systemImage: "slider.horizontal.3") {
                LiveActivityAppearanceSettings(textColor: primaryTextColor)
            }

            primarySettingsCard(title: L10n.tr("Kilit ekranı"), systemImage: "lock.rectangle") {
                lockScreenSettings
            }

            settingsCard(title: L10n.tr("Panel"), systemImage: "rectangle.topthird.inset.filled") {
                settingRow(title: L10n.tr("Dashboard rengi"), subtitle: L10n.tr("Ana panelin arka plan rengi")) {
                    ColorPicker(L10n.tr("Dashboard rengi"), selection: $dashboardBackgroundColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }

                settingRow(title: L10n.tr("Dashboard cam yoğunluğu"), subtitle: L10n.tr("%0 düz seçili renk, %100 tamamen cam ve blur görünümü")) {
                    opacitySlider(value: $dashboardOpacity, range: AppSettings.dashboardOpacityRange)
                }

                settingRow(title: L10n.tr("Detay penceresi cam yoğunluğu"), subtitle: L10n.tr("%0 düz widget rengi, %100 tamamen cam ve blur görünümü")) {
                    opacitySlider(value: $detailPanelOpacity, range: AppSettings.detailPanelOpacityRange)
                }

                settingRow(title: L10n.tr("Çerçeve rengi"), subtitle: L10n.tr("Dashboard'un dış ve iç kenar çizgileri")) {
                    ColorPicker(L10n.tr("Çerçeve rengi"), selection: $dashboardBorderColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }
            }

            settingsCard(title: L10n.tr("Widgetlar"), systemImage: "square.grid.2x2") {
                settingRow(title: L10n.tr("Tüm widgetların rengi"), subtitle: L10n.tr("Özel renk seçilmemiş bütün widgetların ortak arka planı")) {
                    ColorPicker(L10n.tr("Tüm widgetların rengi"), selection: $dashboardWidgetColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }

                settingRow(title: L10n.tr("Tüm widgetların opaklığı"), subtitle: L10n.tr("Bütün widget kartlarının yüzey opaklığını birlikte ayarlar")) {
                    HStack(spacing: 10) {
                        Slider(
                            value: bulkWidgetOpacityBinding,
                            in: Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.lowerBound)...Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.upperBound),
                            step: Double(WidgetAppearancePreferences.opacityStep)
                        )
                        .frame(width: 150)
                        .appInteractiveHover(scale: 1.006)

                        Text(bulkWidgetOpacityTitle)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(secondaryTextColor)
                            .frame(width: 46, alignment: .trailing)
                    }
                }


                settingRow(title: L10n.tr("Tüm widget detaylarının opaklığı"), subtitle: L10n.tr("Detay içeriklerini değiştirmeden bütün detay sayfası arka planlarını birlikte ayarlar")) {
                    HStack(spacing: 10) {
                        Slider(
                            value: bulkWidgetDetailOpacityBinding,
                            in: Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.lowerBound)...Double(WidgetAppearancePreferences.allowedOpacityPercentageRange.upperBound),
                            step: Double(WidgetAppearancePreferences.opacityStep)
                        )
                        .frame(width: 150)
                        .appInteractiveHover(scale: 1.006)

                        Text(bulkWidgetDetailOpacityTitle)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(secondaryTextColor)
                            .frame(width: 46, alignment: .trailing)
                    }
                }
            }

            settingsCard(title: L10n.tr("Kontroller"), systemImage: "switch.2") {
                accentPalettePicker

                settingRow(title: L10n.tr("Buton ve vurgu rengi"), subtitle: L10n.tr("Butonlar, aktif ikonlar ve seçim vurguları")) {
                    ColorPicker(L10n.tr("Buton ve vurgu rengi"), selection: $dashboardButtonColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }
            }

            settingsCard(title: L10n.tr("Simgeler"), systemImage: "app.badge") {
                iconPersonalizationSettings
            }

            settingsCard(title: L10n.tr("Varsayılanlar"), systemImage: "arrow.counterclockwise") {
                settingRow(title: L10n.tr("Varsayılan görünüm"), subtitle: L10n.tr("Renkleri, cam ayarlarını, cam tonunu ve simgeleri uygulamanın ilk görünümüne döndürür")) {
                    Button(L10n.tr("Varsayılana dön"), action: resetAppearanceColors)
                        .buttonStyle(.bordered)
                        .appInteractiveHover()
                }
            }
        }
    }

    private func opacitySlider(
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 10) {
            Slider(value: value, in: range, step: 0.05)
                .frame(width: 150)
                .appInteractiveHover(scale: 1.006)

            Text(verbatim: L10n.tr("%\(Int((value.wrappedValue * 100).rounded()))"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 38, alignment: .trailing)
        }
    }

    private var widgetSection: some View {
        settingsCard(title: L10n.tr("Widgetlar"), systemImage: "square.grid.2x2") {
            VStack(spacing: 10) {
                // Read so a host presentation change re-evaluates the package rows (keeping their identity).
                let _ = hostRevision
                ForEach(visibleWidgets.compactMap(\.packageID), id: \.self) { id in
                    VStack(spacing: 8) {
                        packageWidgetRow(id)
                        if expandedPackageSettings == id {
                            packageWidgetEditor(id)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            }
            // Package rows read installed records from the host; refresh them when those change
            // (not on every tile update, which would rebuild the rows constantly).
            .onReceive(packagePresentationChanges) { _ in hostRevision &+= 1 }
        }
    }

    private var permissionsSection: some View {
        settingsCard(title: L10n.tr("İzinler"), systemImage: "lock.shield") {
            VStack(spacing: 10) {
                Text(L10n.tr("Yalnızca kullanacağınız özelliklere izin verin. Düğmeler ilgili macOS penceresini açar; son onayı siz verirsiniz."))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                let askable = PermissionCenter.requestable(in: refreshedPermissions ?? permissions)
                if !askable.isEmpty {
                    Button {
                        requestAllPermissions(askable)
                    } label: {
                        Label(L10n.tr("Sorulmamış izinlerin hepsini iste (\(askable.count))"), systemImage: "checkmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(permissionInProgress != nil)
                    .appInteractiveHover()
                    .accessibilityIdentifier("permission-request-all")
                }

                ForEach(refreshedPermissions ?? permissions) { item in
                    permissionRow(item).id(item.kind)
                }

                Button {
                    refreshPermissionStates()
                } label: {
                    Label(L10n.tr("İzinleri tekrar kontrol et"), systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .appInteractiveHover()
                .id("permission-refresh")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissionStates()
        }
        .onChange(of: permissions) { _, _ in refreshedPermissions = nil }
    }

    private var updatesSection: some View {
        settingsCard(title: L10n.tr("Güncellemeler"), systemImage: "arrow.down.circle") {
            InlineUpdateStatusView(driver: .shared, onCheck: onCheckForUpdates)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
    }

    private var logsSection: some View {
        settingsCard(title: L10n.tr("Loglar"), systemImage: "doc.text.magnifyingglass") {
            settingRow(title: L10n.tr("Tanılama dosyası"), subtitle: logPath.isEmpty ? L10n.tr("Log yolu hazırlanıyor") : logPath) {
                Button(L10n.tr("Finder'da göster"), action: onRevealLogs)
                    .appInteractiveHover()
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text(verbatim: L10n.tr("Değişiklikler anında uygulanır."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(secondaryTextColor)
            Spacer()
            Button(L10n.tr("Panele dön"), action: closeSettings)
                .buttonStyle(.plain)
                .appInteractiveHover()
                .foregroundStyle(secondaryTextColor)
                .accessibilityLabel(L10n.tr("Panele dön"))
            Button(L10n.tr("Tamam"), action: closeSettings)
            .buttonStyle(.borderedProminent)
            .appInteractiveHover()
            .accessibilityLabel(L10n.tr("Ayarları kapat"))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(controlSurfaceColor)
    }

    private var settingsSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: L10n.tr("Özet"))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(secondaryTextColor)
            summaryLine("\(currentSettings.visibleWidgets.count)", L10n.tr("aktif widget"))
            summaryLine("\(dashboardPages.count)", L10n.tr("dashboard sayfası"))
            summaryLine(L10n.tr("\(refreshIntervalSeconds) sn"), L10n.tr("yenileme"))
            summaryLine("\(canvasColumns)x\(canvasRows)", L10n.tr("widget alanı"))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(controlSurfaceColor)
        )
    }

    /// Görünüm sayfasının birincil bölümleri: daha büyük başlık ve vurgu rengiyle çerçevelenmiş kart.
    private func primarySettingsCard<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let accent = dashboardButtonColor
        return VStack(alignment: .leading, spacing: 14) {
            Label {
                Text(title).lineLimit(1)
            } icon: {
                Image(systemName: systemImage).foregroundStyle(accent)
            }
            .font(.system(size: 17, weight: .bold, design: .rounded))
            .foregroundStyle(primaryTextColor)

            VStack(spacing: 0) {
                content()
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(accent.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(accent.opacity(0.28), lineWidth: 1)
        )
    }

    /// Mevcut Liquid Glass seçimlerini yansıtan küçük, canlı ada maketi.
    private var liquidGlassPreview: some View {
        let enabled = liquidGlass.isEnabled
        let isIsland = enabled && liquidGlass.usesIslandLayout
        let material = liquidGlass.material
        let caption: String = enabled
            ? (isIsland ? L10n.tr("Ada düzeni") : L10n.tr("Klasik düzen")) + " · " + liquidGlass.material.title
                + " · " + liquidGlass.panelTheme.title
            : L10n.tr("Liquid Glass kapalı")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.tr("Canlı önizleme"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Spacer(minLength: 8)
                Text(caption)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            ZStack(alignment: .top) {
                glassPreviewWallpaper
                VStack(spacing: 5) {
                    miniIsland(isIsland: isIsland, material: material, enabled: enabled)
                    if isIsland {
                        HStack(spacing: 8) {
                            ForEach(0..<3, id: \.self) { index in
                                Image(systemName: ["house.fill", "square.grid.2x2.fill", "tray.fill"][index])
                                    .font(.system(size: 8, weight: .semibold))
                                    .foregroundStyle(.white.opacity(index == 0 ? 0.95 : 0.5))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 124)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(separatorColor, lineWidth: 1)
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(L10n.tr("Canlı önizleme") + ": " + caption))
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(rowSurfaceColor)
        )
    }

    private var systemIsDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    /// Önizlemedeki ada açık temada mı çizilsin (Sistem temasında macOS görünümüne bakar).
    private var previewUsesLightTheme: Bool {
        liquidGlass.material.isGlass && liquidGlass.panelTheme.isLight(systemIsDark: systemIsDark)
    }

    /// Önizlemede cam tonunun okunurluk için kısılmış hâli.
    private func glassPreviewWash(light: Bool) -> (color: Color, opacity: Double)? {
        guard liquidGlass.material.isGlass,
              let tint = liquidGlass.glassTint.resolvedColor(accent: dashboardButtonColor.appColorValue) else { return nil }
        let opacity = LiquidGlassTintContrast.clampedOpacity(
            requested: liquidGlass.material == .clear ? 0.18 : 0.3, color: tint, isLight: light
        )
        return (tint.swiftUIColor, opacity)
    }

    /// Önizlemelerin ortak zemini: keskin şekiller camın neyi gösterdiğini belli eder.
    private var glassPreviewWallpaper: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.98, green: 0.62, blue: 0.32), Color(red: 0.86, green: 0.3, blue: 0.56), Color(red: 0.3, green: 0.36, blue: 0.86)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            GeometryReader { proxy in
                Circle().fill(Color.white.opacity(0.92))
                    .frame(width: proxy.size.height * 0.6, height: proxy.size.height * 0.6)
                    .offset(x: proxy.size.width * 0.14, y: proxy.size.height * 0.2)
                Capsule().fill(Color(red: 0.08, green: 0.1, blue: 0.2).opacity(0.85))
                    .frame(width: proxy.size.width * 0.42, height: proxy.size.height * 0.14)
                    .offset(x: proxy.size.width * 0.5, y: proxy.size.height * 0.56)
            }
        }
    }

    /// Önizlemede cam türünün yoğunluğu; bulanıklık çizilmediği için Derin Cam biraz daha örtücüdür.
    private func glassPreviewFill(_ material: LiquidGlassMaterial, light: Bool) -> Color {
        if material == .solid { return .black }
        let base: Color = light ? .white : .black
        return base.opacity(material == .deep ? 0.86 : 0.3)
    }

    private func miniIsland(isIsland: Bool, material: LiquidGlassMaterial, enabled: Bool) -> some View {
        let isClear = material == .clear
        let light = enabled && previewUsesLightTheme
        let ink: Color = light ? Color(red: 0.06, green: 0.07, blue: 0.1) : .white
        let shape = UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16, style: .continuous)
        return VStack(spacing: 6) {
            if isIsland {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(LinearGradient(colors: [dashboardButtonColor, dashboardButtonColor.opacity(0.5)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(ink.opacity(0.85)).frame(width: 70, height: 4)
                        Capsule().fill(ink.opacity(0.4)).frame(width: 46, height: 3)
                        Capsule().fill(ink.opacity(0.18)).frame(height: 2)
                            .overlay(alignment: .leading) { Capsule().fill(dashboardButtonColor).frame(width: 38, height: 2) }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ink.opacity(0.1))
                            .frame(height: 30)
                    }
                }
                HStack(spacing: 6) {
                    ForEach(0..<2, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(ink.opacity(0.1))
                            .frame(height: 22)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .frame(width: isIsland ? 210 : 250)
        .background {
            if !enabled {
                shape.fill(Color(red: 0.12, green: 0.14, blue: 0.13))
            } else {
                shape.fill(glassPreviewFill(material, light: light))
                    .overlay {
                        if let wash = glassPreviewWash(light: light) {
                            shape.fill(wash.color.opacity(wash.opacity))
                        }
                    }
                    .overlay(shape.strokeBorder(
                        (light ? Color.black : Color.white).opacity(isClear ? 0.32 : (material == .solid ? 0.08 : 0.14)),
                        lineWidth: 0.5
                    ))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isIsland)
    }

    private func settingsCard<Content: View>(
        title: String,
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(primaryTextColor)

            VStack(spacing: 0) {
                content()
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func settingRow<Accessory: View>(
        title: String,
        subtitle: String,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            Spacer(minLength: 12)

            accessory()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    private func summaryLine(_ value: String, _ label: String) -> some View {
        HStack {
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(primaryTextColor)
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(secondaryTextColor)
        }
    }

    private var settingsBackground: some View {
        AppSettingsSurfaceBackground(colorScheme: resolvedColorScheme)
    }

    private var resolvedColorScheme: ColorScheme {
        theme == .system ? systemColorScheme : (theme == .dark ? .dark : .light)
    }

    private var primaryTextColor: Color {
        resolvedColorScheme == .dark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15)
    }

    private var secondaryTextColor: Color {
        primaryTextColor.opacity(0.52)
    }

    private var tertiaryTextColor: Color {
        primaryTextColor.opacity(0.32)
    }

    private var controlSurfaceColor: Color {
        primaryTextColor.opacity(0.075)
    }

    private var selectedSurfaceColor: Color {
        primaryTextColor.opacity(0.13)
    }

    private var rowSurfaceColor: Color {
        primaryTextColor.opacity(0.070)
    }

    private var separatorColor: Color {
        primaryTextColor.opacity(0.12)
    }

    private var currentSettings: AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: refreshIntervalSeconds,
            showsTopBarHandle: showsTopBarHandle,
            keepsMediaPlayerVisible: keepsMediaPlayerVisible,
            topCapsuleOffsetX: topCapsuleOffsetX,
            topCapsuleOffsetY: topCapsuleOffsetY,
            topCapsuleSizePercentage: topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: topCapsuleWidthAdjustment,
            mediaPlayerOpacity: mediaPlayerOpacity,
            theme: theme,
            dashboardOpacity: dashboardOpacity,
            detailPanelOpacity: detailPanelOpacity,
            dashboardOffsetX: dashboardOffsetX,
            dashboardOffsetY: dashboardOffsetY,
            dashboardOpeningAnimation: dashboardOpeningAnimation,
            dashboardAppearance: DashboardAppearance(
                backgroundColor: dashboardBackgroundColor.appColorValue,
                widgetColor: dashboardWidgetColor.appColorValue,
                buttonColor: dashboardButtonColor.appColorValue,
                borderColor: dashboardBorderColor.appColorValue,
                usesDarkOverlay: dashboardUsesDarkOverlay,
                notchConnectorStyle: notchConnectorStyle,
                notchConnectorWidthPercentage: notchConnectorWidthPercentage,
                liquidGlass: liquidGlass,
                notchExtras: notchExtras
            ),
            notchHiderEnabled: notchHiderEnabled,
            launchAtLogin: launchAtLogin,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: widgetPreferences,
            packageWidgetSettings: packageWidgetSettings,
            removedBundledPackages: removedBundledPackages,
            canvasSize: WidgetCanvasSize(columns: canvasColumns, rows: canvasRows),
            dashboardTemplateID: dashboardTemplateID,
            dashboardPages: dashboardPagesWithCurrentDraft,
            activeDashboardPageID: activeDashboardPageID,
            dashboardPageTransitionAxis: dashboardPageTransitionAxis,
            capsuleMetric: capsuleMetric,
            widgetHoverEffect: widgetHoverEffect,
            hoverOpenDelayMilliseconds: hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: browserMediaControlsEnabled,
            screenshotShelfEnabled: screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: screenshotShelfReplacesSystemThumbnail,
            packages: packageHost?.presentations ?? [:]
        )
    }

    private func scheduleSave(_ settings: AppSettings) {
        pendingSaveTask?.cancel()
        pendingSaveTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 180_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            pendingSaveTask = nil
            onSave(settings)
        }
    }

    private func flushPendingSave() {
        guard pendingSaveTask != nil else { return }
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        onSave(currentSettings)
    }

    private func closeSettings() {
        flushPendingSave()
        onClose()
    }

    private func dashboardOffsetControl(label: String, value: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(secondaryTextColor)
                .frame(width: 12)

            Button {
                value.wrappedValue = max(
                    value.wrappedValue - 1,
                    AppSettings.dashboardOffsetRange.lowerBound
                )
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.dashboardOffsetRange.lowerBound)
            .accessibilityLabel(L10n.tr("\(label) konumunu 1 piksel azalt"))

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: Double(AppSettings.dashboardOffsetRange.lowerBound)...Double(AppSettings.dashboardOffsetRange.upperBound)
            )
            .frame(width: 130)
            .appInteractiveHover(scale: 1.006)

            Button {
                value.wrappedValue = min(
                    value.wrappedValue + 1,
                    AppSettings.dashboardOffsetRange.upperBound
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.dashboardOffsetRange.upperBound)
            .accessibilityLabel(L10n.tr("\(label) konumunu 1 piksel artır"))

            Text(verbatim: L10n.tr("\(value.wrappedValue) px"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 52, alignment: .trailing)
        }
    }

    private func topCapsuleOffsetControl(label: String, value: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(secondaryTextColor)
                .frame(width: 12)

            Button {
                value.wrappedValue = max(value.wrappedValue - 1, AppSettings.topCapsuleOffsetRange.lowerBound)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.topCapsuleOffsetRange.lowerBound)
            .accessibilityLabel(L10n.tr("Kapsül \(label) konumunu 1 piksel azalt"))

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: Double(AppSettings.topCapsuleOffsetRange.lowerBound)...Double(AppSettings.topCapsuleOffsetRange.upperBound)
            )
            .frame(width: 130)
            .appInteractiveHover(scale: 1.006)

            Button {
                value.wrappedValue = min(value.wrappedValue + 1, AppSettings.topCapsuleOffsetRange.upperBound)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.topCapsuleOffsetRange.upperBound)
            .accessibilityLabel(L10n.tr("Kapsül \(label) konumunu 1 piksel artır"))

            Text(verbatim: L10n.tr("\(value.wrappedValue) px"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 52, alignment: .trailing)
        }
    }

    /// Liquid Glass ana anahtarı ve (açıkken) alt seçenekleri.
    @ViewBuilder
    private var liquidGlassSettings: some View {
        settingRow(
            title: L10n.tr("Liquid Glass görünüm"),
            subtitle: L10n.tr("Çentikten büyüyen açılış, cam yüzey, sade kartlar ve kapak renkli medya. Kapalıyken klasik görünüm kullanılır.")
        ) {
            Toggle(L10n.tr("Liquid Glass görünüm"), isOn: liquidGlassBinding(.isEnabled))
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        if liquidGlass.isEnabled {
            liquidGlassMaterialPicker
            liquidGlassPanelThemePicker
            liquidGlassTintPicker

            settingRow(
                title: L10n.tr("Çentikten büyüyen açılış"),
                subtitle: L10n.tr("Seçili açılış animasyonunun yerine geçer")
            ) {
                Toggle(L10n.tr("Çentikten büyüyen açılış"), isOn: liquidGlassBinding(.morph))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(
                title: L10n.tr("Ada düzeni"),
                subtitle: L10n.tr("Panel, büyük oynatıcı ve bugünün takvimiyle tek bir ada olarak açılır; widget ızgarası Widgetlar sekmesine taşınır.")
            ) {
                Toggle(L10n.tr("Ada düzeni"), isOn: liquidGlassBinding(.island))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            if liquidGlass.islandLayoutActive {
                settingRow(
                    title: L10n.tr("Ana ekran"),
                    subtitle: L10n.tr("Oynatıcı, takvim ve paket widgetlarını en çok dört birimlik satırda sırala, boyutlandır. Adaya sağ tıklayıp da açabilirsin.")
                ) {
                    Button(L10n.tr("Düzenle")) { IslandModel.shared.requestHomeEditing() }
                        .appInteractiveHover(scale: 1.012)
                }
            }

            settingRow(
                title: L10n.tr("Sade kartlar"),
                subtitle: L10n.tr("Yarı saydam yüzey ve ince ışık kenarı; ağır kontur yok")
            ) {
                Toggle(L10n.tr("Sade kartlar"), isOn: liquidGlassBinding(.cards))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(
                title: L10n.tr("Medya kapak rengi ve dalga formu"),
                subtitle: L10n.tr("Kapaktan çıkan renk medya kontrollerinin vurgusunu boyar")
            ) {
                Toggle(L10n.tr("Medya kapak rengi ve dalga formu"), isOn: liquidGlassBinding(.tint))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }

            settingRow(
                title: L10n.tr("Düşük Güç Modunda düz yüzey"),
                subtitle: L10n.tr("Düşük Güç Modu açıkken cam yerine düz siyah yüzey kullanır")
            ) {
                Toggle(L10n.tr("Düşük Güç Modunda düz yüzey"), isOn: liquidGlassBinding(.solid))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
            }
        }
    }

    /// Canlı aktiviteler, sistem göstergesi ve karşılama turu.
    @ViewBuilder
    private var notchExtrasSettings: some View {
        settingRow(
            title: L10n.tr("Canlı aktiviteler"),
            subtitle: L10n.tr("Panel kapalıyken çalan medya, şarj, cihazlar, toplantılar, AI limitleri ve zamanlayıcılar çentiğin yanında görünür.")
        ) {
            Toggle(L10n.tr("Canlı aktiviteler"), isOn: notchExtrasLiveBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        if notchExtras.liveActivitiesEnabled {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(LiveActivityKind.allCases.filter { $0 != .ambient }, id: \.self) { kind in
                    Toggle(kind.title, isOn: notchExtrasKindBinding(kind))
                        .toggleStyle(.switch)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(primaryTextColor)
                        .appInteractiveHover(scale: 1.006)
                }
                LiveActivitySideBySideToggle(textColor: primaryTextColor)
                if notchExtras.enabledLiveActivities.contains(.agents) {
                    AgentProviderToggles(textColor: primaryTextColor)
                }
            }
            .padding(.leading, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        settingRow(
            title: L10n.tr("Ses ve parlaklık göstergesi"),
            subtitle: L10n.tr("Ses ve parlaklık değişince çentikten büyüyen bir gösterge çıkar. Sistem göstergesini gizlemek için Erişilebilirlik izni gerekir; izin yoksa iki gösterge birlikte görünür.")
        ) {
            Toggle(L10n.tr("Ses ve parlaklık göstergesi"), isOn: notchExtrasHUDBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        SystemHUDOptionsSettings(textColor: primaryTextColor, hudEnabled: notchExtras.systemHUDEnabled)

        if notchExtras.systemHUDEnabled {
            HStack {
                Spacer()
                Button(L10n.tr("Erişilebilirlik iznini aç")) {
                    PermissionCenter.openAccessibilitySettings()
                }
                .buttonStyle(.bordered)
                .appInteractiveHover()
            }
            .padding(.top, 6)
        }

        settingRow(
            title: L10n.tr("Yüzen oynatıcı"),
            subtitle: L10n.tr("Masaüstünde sürükleyebileceğin, her zaman üstte duran cam bir oynatıcı. Mini, Oynatıcı ve Geniş boyutları vardır; hiçbir şey çalmıyorsa gizlenir.")
        ) {
            Toggle(L10n.tr("Yüzen oynatıcı"), isOn: notchExtrasFloatingPlayerBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        settingRow(
            title: L10n.tr("Dalga formu müziğe tepki versin"),
            subtitle: L10n.tr("Çentikteki dalga formu çalan müziğin gerçek ses düzeyini izler. Sistem ses kaydı izni gerekir; ses yalnızca bu Mac'te analiz edilir, hiçbir zaman kaydedilmez veya saklanmaz.")
        ) {
            VStack(alignment: .trailing, spacing: 4) {
                Toggle(L10n.tr("Dalga formu müziğe tepki versin"), isOn: notchExtrasAudioReactiveBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
                if notchExtras.audioReactiveWaveform, !audioLevelStatus.summary.isEmpty {
                    Text(audioLevelStatus.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 260, alignment: .trailing)
                }
            }
        }

        if let onShowOnboarding {
            settingRow(
                title: L10n.tr("Karşılama turu"),
                subtitle: L10n.tr("İlk açılıştaki tanıtım ve izin adımlarını yeniden gösterir")
            ) {
                Button(L10n.tr("Karşılama turunu göster"), action: onShowOnboarding)
                    .buttonStyle(.bordered)
                    .appInteractiveHover()
            }
        }
    }

    private var notchExtrasLiveBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.liveActivitiesEnabled },
            set: {
                notchExtras = notchExtras.updating(liveActivitiesEnabled: $0)
            }
        )
    }

    private var notchExtrasHUDBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.systemHUDEnabled },
            set: {
                notchExtras = notchExtras.updating(systemHUDEnabled: $0)
            }
        )
    }

    private var notchExtrasFloatingPlayerBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.floatingPlayerEnabled },
            set: { notchExtras = notchExtras.updating(floatingPlayerEnabled: $0) }
        )
    }

    private var notchExtrasAudioReactiveBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.audioReactiveWaveform },
            set: { notchExtras = notchExtras.updating(audioReactiveWaveform: $0) }
        )
    }

    private var notchExtrasLockScreenPlayerBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.lockScreenPlayerEnabled },
            set: { notchExtras = notchExtras.updating(lockScreenPlayerEnabled: $0) }
        )
    }

    // MARK: Kilit ekranı

    /// Kilit ekranı oynatıcısı ve altındaki widget çipleri; Görünüm sayfasında kendi kartında.
    @ViewBuilder
    private var lockScreenSettings: some View {
        settingRow(
            title: L10n.tr("Kilit ekranı oynatıcısı"),
            subtitle: L10n.tr("Bir şey çalarken kilit ekranında cam oynatıcı gösterir. Özel bir sistem API'si kullanır; macOS güncellemelerinden sonra çalışmayabilir.")
        ) {
            Toggle(L10n.tr("Kilit ekranı oynatıcısı"), isOn: notchExtrasLockScreenPlayerBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        lockScreenWidgetSettings
    }

    // MARK: Kilit ekranı widgetları

    private var lockScreenWidgetSettings: some View {
        let enabled = notchExtras.lockScreenWidgets
        let ordered = LockScreenWidgetKind.orderedForSettings(enabled: enabled)
        let isAvailable = notchExtras.lockScreenPlayerEnabled
        return VStack(spacing: 0) {
            settingRow(
                title: L10n.tr("Kilit ekranı widgetları"),
                subtitle: L10n.tr("Kilit ekranında cam çipler olarak görünür; açık türler sırayla dizilir (en çok 6). Yukarıdaki kilit ekranı oynatıcısı açık olmalıdır.")
            ) {
                EmptyView()
            }
            ForEach(ordered, id: \.self) { kind in
                let position = enabled.firstIndex(of: kind)
                settingRow(title: kind.title, subtitle: kind.summary) {
                    HStack(spacing: 8) {
                        if let position {
                            lockScreenWidgetMoveButton(
                                symbol: "chevron.up", label: L10n.tr("Yukarı taşı"), isEnabled: position > 0
                            ) { moveLockScreenWidget(kind, by: -1) }
                            lockScreenWidgetMoveButton(
                                symbol: "chevron.down", label: L10n.tr("Aşağı taşı"), isEnabled: position < enabled.count - 1
                            ) { moveLockScreenWidget(kind, by: 1) }
                        }
                        Toggle(kind.title, isOn: lockScreenWidgetBinding(kind))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .appInteractiveHover(scale: 1.012)
                    }
                }
            }
        }
        .disabled(!isAvailable)
        .opacity(isAvailable ? 1 : 0.5)
    }

    private func lockScreenWidgetMoveButton(
        symbol: String, label: String, isEnabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? primaryTextColor : secondaryTextColor.opacity(0.5))
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .help(label)
    }

    private func lockScreenWidgetBinding(_ kind: LockScreenWidgetKind) -> Binding<Bool> {
        Binding(
            get: { notchExtras.lockScreenWidgets.contains(kind) },
            set: { isOn in
                var kinds = notchExtras.lockScreenWidgets
                if isOn {
                    if !kinds.contains(kind) { kinds.append(kind) }
                } else {
                    kinds.removeAll { $0 == kind }
                }
                notchExtras = notchExtras.updating(lockScreenWidgets: kinds)
            }
        )
    }

    private func moveLockScreenWidget(_ kind: LockScreenWidgetKind, by offset: Int) {
        var kinds = notchExtras.lockScreenWidgets
        guard let index = kinds.firstIndex(of: kind) else { return }
        let target = index + offset
        guard kinds.indices.contains(target) else { return }
        kinds.swapAt(index, target)
        notchExtras = notchExtras.updating(lockScreenWidgets: kinds)
    }

    private func notchExtrasKindBinding(_ kind: LiveActivityKind) -> Binding<Bool> {
        Binding(
            get: { notchExtras.enabledLiveActivities.contains(kind) },
            set: { isOn in
                var kinds = notchExtras.enabledLiveActivities
                if isOn { kinds.insert(kind) } else { kinds.remove(kind) }
                notchExtras = notchExtras.updating(enabledLiveActivities: kinds)
            }
        )
    }

    private enum LiquidGlassFlag {
        case isEnabled, morph, cards, tint, solid, island
    }

    private func liquidGlassBinding(_ flag: LiquidGlassFlag) -> Binding<Bool> {
        Binding(
            get: {
                switch flag {
                case .isEnabled: return liquidGlass.isEnabled
                case .morph: return liquidGlass.usesMorphTransition
                case .cards: return liquidGlass.usesMinimalCards
                case .tint: return liquidGlass.usesMediaArtworkTint
                case .solid: return liquidGlass.usesSolidInLowPowerMode
                case .island: return liquidGlass.usesIslandLayout
                }
            },
            set: { newValue in
                let current = liquidGlass
                liquidGlass = LiquidGlassAppearance(
                    isEnabled: flag == .isEnabled ? newValue : current.isEnabled,
                    material: current.material,
                    usesMorphTransition: flag == .morph ? newValue : current.usesMorphTransition,
                    usesMinimalCards: flag == .cards ? newValue : current.usesMinimalCards,
                    usesMediaArtworkTint: flag == .tint ? newValue : current.usesMediaArtworkTint,
                    usesSolidInLowPowerMode: flag == .solid ? newValue : current.usesSolidInLowPowerMode,
                    usesIslandLayout: flag == .island ? newValue : current.usesIslandLayout,
                    panelTheme: current.panelTheme,
                    glassTint: current.glassTint
                )
            }
        )
    }

    private var liquidGlassMaterialPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Cam türü"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(liquidGlass.material.summary)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            HStack(spacing: 10) {
                ForEach(LiquidGlassMaterial.allCases, id: \.self) { material in
                    liquidGlassMaterialTile(material)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    /// Panel teması: koyu (varsayılan), açık veya sistem.
    private var liquidGlassPanelThemePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Panel teması"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(liquidGlass.material.isGlass
                     ? liquidGlass.panelTheme.summary
                     : L10n.tr("Düz Siyah seçiliyken cam olmadığı için panel teması uygulanmaz."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            Picker(L10n.tr("Panel teması"), selection: Binding(
                get: { liquidGlass.panelTheme },
                set: { liquidGlass = liquidGlass.withPanelTheme($0) }
            )) {
                ForEach(LiquidGlassPanelTheme.allCases, id: \.self) { theme in
                    Text(theme.title).tag(theme)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!liquidGlass.material.isGlass)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .opacity(liquidGlass.material.isGlass ? 1 : 0.55)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    private enum GlassTintKind: Hashable { case neutral, accent, custom }

    /// Cam tonu: nötr, vurgu rengini izle veya özel renk.
    private var liquidGlassTintPicker: some View {
        let isGlass = liquidGlass.material.isGlass
        let kind = Binding<GlassTintKind>(
            get: {
                switch liquidGlass.glassTint {
                case .neutral: return .neutral
                case .accent: return .accent
                case .custom: return .custom
                }
            },
            set: { newKind in
                switch newKind {
                case .neutral: liquidGlass = liquidGlass.withGlassTint(.neutral)
                case .accent: liquidGlass = liquidGlass.withGlassTint(.accent)
                case .custom:
                    if case .custom = liquidGlass.glassTint { return }
                    liquidGlass = liquidGlass.withGlassTint(.custom(dashboardButtonColor.appColorValue))
                }
            }
        )
        let customColor = Binding<Color>(
            get: {
                if case .custom(let color) = liquidGlass.glassTint { return color.swiftUIColor }
                return dashboardButtonColor
            },
            set: { liquidGlass = liquidGlass.withGlassTint(.custom($0.appColorValue)) }
        )
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Cam tonu"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(isGlass
                     ? L10n.tr("Camı hafifçe boyar; yazılar okunur kalsın diye ton otomatik kısılır. Medya kapak rengi yalnızca medya kontrollerini boyar.")
                     : L10n.tr("Düz Siyah seçiliyken cam olmadığı için cam tonu uygulanmaz."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            HStack(spacing: 12) {
                Picker(L10n.tr("Cam tonu"), selection: kind) {
                    Text(L10n.tr("Nötr")).tag(GlassTintKind.neutral)
                    Text(L10n.tr("Vurgu rengini izle")).tag(GlassTintKind.accent)
                    Text(L10n.tr("Özel renk")).tag(GlassTintKind.custom)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if case .custom = liquidGlass.glassTint {
                    ColorPicker(L10n.tr("Özel cam tonu"), selection: customColor, supportsOpacity: false)
                        .labelsHidden()
                        .appInteractiveHover()
                }
            }
            .disabled(!isGlass)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .opacity(isGlass ? 1 : 0.55)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    /// 12 hazır vurgu rengi.
    private var accentPalettePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Hazır renkler"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(L10n.tr("Bir renge tıklayarak vurgu rengini seç; Cam tonu \"Vurgu rengini izle\" ise cam da o renge boyanır."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }
            AccentSwatchRow(selection: $dashboardButtonColor, primaryText: primaryTextColor, separator: separatorColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    /// Menü çubuğu simgesi ve uygulama simgesi rengi; değişiklik hemen uygulanır.
    @ViewBuilder
    private var iconPersonalizationSettings: some View {
        let personalization = AppIconPersonalization.shared
        settingRow(
            title: L10n.tr("Menü çubuğu simgesi"),
            subtitle: L10n.tr("Ekranın üstündeki menü çubuğunda MacMaxxing için gösterilen simge")
        ) {
            StatusItemSymbolPicker(
                selection: iconPreferences.statusSymbol,
                accent: dashboardButtonColor,
                primaryText: primaryTextColor,
                separator: separatorColor
            ) { symbol in
                personalization.update { $0.statusSymbol = symbol }
                iconPreferences = personalization.preferences
            }
        }
        settingRow(
            title: L10n.tr("Uygulama simgesi rengi"),
            subtitle: L10n.tr("Uyarılarda, karşılama turunda ve uygulama içi pencerelerde görünür. Uygulama Dock'ta görünmez; Finder'daki dosya simgesi değişmez.")
        ) {
            AppIconVariantPicker(
                selection: iconPreferences.appIcon,
                accent: dashboardButtonColor,
                primaryText: primaryTextColor,
                separator: separatorColor,
                image: { personalization.previewImage(for: $0) }
            ) { variant in
                personalization.update { $0.appIcon = variant }
                iconPreferences = personalization.preferences
            }
        }
    }

    private func liquidGlassMaterialTile(_ material: LiquidGlassMaterial) -> some View {
        let isSelected = liquidGlass.material == material
        let accent = dashboardButtonColor
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                liquidGlass = liquidGlass.withMaterial(material)
            }
        } label: {
            VStack(spacing: 7) {
                let light = liquidGlass.isEnabled && previewUsesLightTheme
                let ink: Color = light ? Color(red: 0.06, green: 0.07, blue: 0.1) : .white
                ZStack {
                    glassPreviewWallpaper
                    glassPreviewFill(material, light: light)
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(ink.opacity(0.9)).frame(width: 62, height: 5)
                        Capsule().fill(ink.opacity(0.5)).frame(width: 40, height: 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                }
                .frame(height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(material == .clear ? 0.55 : 0.18), lineWidth: 1)
                )

                HStack(spacing: 5) {
                    Text(material.title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accent)
                    }
                }
                .foregroundStyle(primaryTextColor)
            }
            .padding(6)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? accent : separatorColor, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.015)
        .accessibilityLabel(material.title)
        .accessibilityHint(material.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(material.summary)
    }

    /// Çentik bağlantısı için önizlemeli stil seçici; her kutu gerçek panel şekliyle çizilir.
    private var notchConnectorStylePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.tr("Çentik bağlantısı stili"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(notchConnectorStyle.summary)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(2)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(DashboardNotchConnectorStyle.allCases, id: \.self) { style in
                    notchConnectorStyleTile(style)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(rowSurfaceColor)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(separatorColor)
                .frame(height: 1)
        }
    }

    private func notchConnectorStyleTile(_ style: DashboardNotchConnectorStyle) -> some View {
        let isSelected = notchConnectorStyle == style
        let accent = dashboardButtonColor
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                notchConnectorStyle = style
            }
        } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .top) {
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.42, blue: 0.62), Color(red: 0.2, green: 0.46, blue: 0.5)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    // Gerçek panel oranları küçük kutuya sığmaz; önizleme kendi ölçüsüyle
                    // çizilir ve genişlik ayarını aynı kuralla yansıtır.
                    let scale = Double(notchConnectorWidthPercentage) / 100
                    DashboardNotchPanelShape(
                        connectorMetrics: DashboardNotchConnectorMetrics(
                            height: 20,
                            bridgeWidth: max(44 * scale, 6),
                            shoulderWidth: 28 * scale
                        ),
                        cornerRadius: 12,
                        style: style
                    )
                    .fill(Color.black)
                    .frame(width: 200, height: 58)
                }
                .frame(height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 5) {
                    Text(style.title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(accent)
                    }
                }
                .foregroundStyle(primaryTextColor)
            }
            .padding(6)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? accent : separatorColor, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.015)
        .accessibilityLabel(style.title)
        .accessibilityHint(style.summary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(style.summary)
    }

    private var notchConnectorWidthControl: some View {
        let range = DashboardAppearance.notchConnectorWidthRange
        return HStack(spacing: 8) {
            Button {
                notchConnectorWidthPercentage = max(notchConnectorWidthPercentage - 5, range.lowerBound)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(notchConnectorWidthPercentage == range.lowerBound)
            .accessibilityLabel(L10n.tr("Çentik bağlantısını daralt"))

            Slider(
                value: Binding(
                    get: { Double(notchConnectorWidthPercentage) },
                    set: { notchConnectorWidthPercentage = Int(($0 / 5).rounded()) * 5 }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .frame(width: 150)
            .appInteractiveHover(scale: 1.006)

            Button {
                notchConnectorWidthPercentage = min(notchConnectorWidthPercentage + 5, range.upperBound)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(notchConnectorWidthPercentage == range.upperBound)
            .accessibilityLabel(L10n.tr("Çentik bağlantısını genişlet"))

            Text(verbatim: L10n.tr("%\(notchConnectorWidthPercentage)"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 40, alignment: .trailing)

            Button(L10n.tr("Sıfırla")) {
                notchConnectorWidthPercentage = 100
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .disabled(notchConnectorWidthPercentage == 100)
        }
    }

    private var topCapsuleSizeControl: some View {
        HStack(spacing: 8) {
            Button {
                topCapsuleSizePercentage = max(
                    topCapsuleSizePercentage - 5,
                    AppSettings.topCapsuleSizePercentageRange.lowerBound
                )
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleSizePercentage == AppSettings.topCapsuleSizePercentageRange.lowerBound)
            .accessibilityLabel(L10n.tr("Kapsülü küçült"))

            Slider(
                value: Binding(
                    get: { Double(topCapsuleSizePercentage) },
                    set: { topCapsuleSizePercentage = Int(($0 / 5).rounded()) * 5 }
                ),
                in: Double(AppSettings.topCapsuleSizePercentageRange.lowerBound)...Double(AppSettings.topCapsuleSizePercentageRange.upperBound)
            )
            .frame(width: 150)
            .appInteractiveHover(scale: 1.006)

            Button {
                topCapsuleSizePercentage = min(
                    topCapsuleSizePercentage + 5,
                    AppSettings.topCapsuleSizePercentageRange.upperBound
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleSizePercentage == AppSettings.topCapsuleSizePercentageRange.upperBound)
            .accessibilityLabel(L10n.tr("Kapsülü büyüt"))

            Button(L10n.tr("%\(topCapsuleSizePercentage)")) {
                topCapsuleSizePercentage = AppSettings.defaultTopCapsuleSizePercentage
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(secondaryTextColor)
            .frame(width: 48, alignment: .trailing)
            .help(L10n.tr("Varsayılan boyuta dön"))
        }
    }

    private var topCapsuleWidthControl: some View {
        HStack(spacing: 8) {
            Button {
                topCapsuleWidthAdjustment = max(
                    topCapsuleWidthAdjustment - 1,
                    AppSettings.topCapsuleWidthAdjustmentRange.lowerBound
                )
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleWidthAdjustment == AppSettings.topCapsuleWidthAdjustmentRange.lowerBound)
            .accessibilityLabel(L10n.tr("Kapsül genişliğini 1 piksel azalt"))

            Slider(
                value: Binding(
                    get: { Double(topCapsuleWidthAdjustment) },
                    set: { topCapsuleWidthAdjustment = Int($0.rounded()) }
                ),
                in: Double(AppSettings.topCapsuleWidthAdjustmentRange.lowerBound)...Double(AppSettings.topCapsuleWidthAdjustmentRange.upperBound)
            )
            .frame(width: 150)
            .appInteractiveHover(scale: 1.006)

            Button {
                topCapsuleWidthAdjustment = min(
                    topCapsuleWidthAdjustment + 1,
                    AppSettings.topCapsuleWidthAdjustmentRange.upperBound
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleWidthAdjustment == AppSettings.topCapsuleWidthAdjustmentRange.upperBound)
            .accessibilityLabel(L10n.tr("Kapsül genişliğini 1 piksel artır"))

            Button(L10n.tr("+\(topCapsuleWidthAdjustment) px")) {
                topCapsuleWidthAdjustment = AppSettings.defaultTopCapsuleWidthAdjustment
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(secondaryTextColor)
            .frame(width: 58, alignment: .trailing)
            .help(L10n.tr("Varsayılan genişliğe dön"))
        }
    }

    private var dashboardPagesWithCurrentDraft: [DashboardPage] {
        dashboardPages.map { page in
            guard page.id == activeDashboardPageID else { return page }
            return DashboardPage(
                id: page.id,
                name: page.name,
                nameKind: page.nameKind,
                visibleWidgets: visibleWidgets,
                widgetSizes: widgetSizes,
                widgetPlacements: widgetPlacements,
                canvasSize: WidgetCanvasSize(columns: canvasColumns, rows: canvasRows),
                dashboardTemplateID: dashboardTemplateID
            )
        }
    }

    private var activeDashboardPageNameBinding: Binding<String> {
        Binding(
            get: { dashboardPages.first(where: { $0.id == activeDashboardPageID })?.displayName ?? "" },
            set: { newName in
                guard let index = dashboardPages.firstIndex(where: { $0.id == activeDashboardPageID }) else { return }
                dashboardPages[index].name = newName
                dashboardPages[index].nameKind = .custom
            }
        )
    }

    private func switchDashboardPage(to pageID: UUID) {
        guard pageID != activeDashboardPageID,
              let page = dashboardPagesWithCurrentDraft.first(where: { $0.id == pageID }) else { return }
        dashboardPages = dashboardPagesWithCurrentDraft
        activeDashboardPageID = page.id
        loadDashboardPageDraft(page)
    }

    private func addDashboardPage() {
        guard dashboardPages.count < AppSettings.maximumDashboardPageCount else { return }
        dashboardPages = dashboardPagesWithCurrentDraft
        let page = DashboardPage(
            name: L10n.tr("Sayfa \(dashboardPages.count + 1)"),
            nameKind: .numbered(dashboardPages.count + 1),
            visibleWidgets: [],
            widgetSizes: [:],
            widgetPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: canvasColumns, rows: canvasRows)
        )
        dashboardPages.append(page)
        activeDashboardPageID = page.id
        loadDashboardPageDraft(page)
    }

    private func deleteActiveDashboardPage() {
        guard dashboardPages.count > 1,
              let index = dashboardPages.firstIndex(where: { $0.id == activeDashboardPageID }) else { return }
        let before = dashboardPagesWithCurrentDraft
        dashboardPages = before
        dashboardPages.remove(at: index)
        recordBundledPackageRemovals(before: before, after: dashboardPages)
        let nextIndex = min(index, dashboardPages.count - 1)
        let page = dashboardPages[nextIndex]
        activeDashboardPageID = page.id
        loadDashboardPageDraft(page)
    }

    private func loadDashboardPageDraft(_ page: DashboardPage) {
        visibleWidgets = page.visibleWidgets
        widgetSizes = page.widgetSizes
        widgetPlacements = page.widgetPlacements
        canvasColumns = page.canvasSize.columns
        canvasRows = page.canvasSize.rows
        dashboardTemplateID = page.dashboardTemplateID
        expandedPackageSettings = nil
    }

    private var availableDashboardTemplates: [DashboardLayoutTemplate] {
        DashboardLayoutTemplateCatalog.templates(
            for: WidgetCanvasSize(columns: canvasColumns, rows: canvasRows)
        )
    }

    private func discardTemplateIfCanvasChanged() {
        guard let template = DashboardLayoutTemplateCatalog.template(id: dashboardTemplateID),
              template.canvasSize == WidgetCanvasSize(columns: canvasColumns, rows: canvasRows) else {
            dashboardTemplateID = nil
            return
        }
    }

    private func title(for metric: CapsuleMetric) -> String {
        switch metric {
        case .incomingPower:
            return L10n.tr("Anlık watt")
        case .systemLoad:
            return L10n.tr("Harcanan watt")
        case .battery:
            return L10n.tr("Pil yüzdesi")
        case .chargeStatus:
            return L10n.tr("Şarj durumu")
        }
    }

    private func resetAppearanceColors() {
        let appearance = DashboardAppearance.default
        dashboardBackgroundColor = appearance.backgroundColor.swiftUIColor
        dashboardWidgetColor = appearance.widgetColor.swiftUIColor
        dashboardButtonColor = appearance.buttonColor.swiftUIColor
        dashboardBorderColor = appearance.borderColor.swiftUIColor
        dashboardUsesDarkOverlay = appearance.usesDarkOverlay
        liquidGlass = appearance.liquidGlass
        notchExtras = appearance.notchExtras
        AppIconPersonalization.shared.reset()
        iconPreferences = AppIconPersonalization.shared.preferences
    }

    // MARK: Package widgets

    private var packagePresentationChanges: AnyPublisher<Void, Never> {
        guard let packageHost else { return Empty().eraseToAnyPublisher() }
        // @Published emits before the change lands; deliver on the next turn so rows read the new value.
        return packageHost.$presentations.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).map { _ in () }.eraseToAnyPublisher()
    }

    /// Only explicit removals here (row removal, page delete) are recorded, so a bundled
    /// package the user took off every page is not reinstalled at the next launch.
    private func recordBundledPackageRemovals(before: [DashboardPage], after: [DashboardPage]) {
        removedBundledPackages = PackageWidgetHost.removedBundledPackages(
            previous: before,
            next: after,
            removed: removedBundledPackages,
            origin: { packageHost?.record(for: $0)?.origin }
        )
    }

    private func packageWidgetRow(_ id: WidgetPackageID) -> some View {
        let presentation = packageHost?.record(for: id)?.envelope.manifest.presentation
        let title = presentation?.title ?? L10n.tr("Paket widget'ı")
        return HStack(spacing: 10) {
            Button {
                let before = dashboardPagesWithCurrentDraft
                visibleWidgets.removeAll { $0 == .package(id) }
                if expandedPackageSettings == id { expandedPackageSettings = nil }
                recordBundledPackageRemovals(before: before, after: dashboardPagesWithCurrentDraft)
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(.plain)
            .appInteractiveHover()
            .foregroundStyle(Color.green)
            .accessibilityLabel(L10n.tr("\(title) görünürlüğü"))
            .help(L10n.tr("Widget'ı bu sayfadan kaldır"))

            Image(systemName: presentation?.systemImageName ?? "puzzlepiece.extension")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.green)
                .frame(width: 24, height: 24)
                .background(Circle().fill(controlSurfaceColor))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(presentation == nil ? L10n.tr("Widget kullanılamıyor") : L10n.tr("paket widget'ı - bu sayfada"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
            }

            Spacer(minLength: 0)

            // Also for a package that is not installed: its size and appearance stay editable.
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    expandedPackageSettings = expandedPackageSettings == id ? nil : id
                }
            } label: {
                Image(systemName: expandedPackageSettings == id ? "slider.horizontal.3" : "gearshape")
            }
            .buttonStyle(.plain)
            .appInteractiveHover()
            .foregroundStyle(primaryTextColor.opacity(0.76))
            .accessibilityLabel(L10n.tr("\(title) ayarları"))
            .help(L10n.tr("Bu widget'ı özelleştir"))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.green.opacity(0.22), lineWidth: 1)
        )
    }

    /// Edits the same `packageWidgetSettings` value as the right-click panel (through the draft,
    /// saved like every other setting here) and the shared appearance preferences under
    /// `widgetPreferences[.package(id)]`. "Varsayılana dön" drops both.
    private func packageWidgetEditor(_ id: WidgetPackageID) -> some View {
        let envelope = packageHost?.record(for: id)?.envelope
        let widget = DashboardWidgetID.package(id)
        let instance = WidgetInstanceID(pageID: activeDashboardPageID, widget: widget)
        let key = instance.storageKey
        let canvas = WidgetCanvasSize(columns: canvasColumns, rows: canvasRows)
        let size = widgetSizes[widget]
            ?? WidgetGridLayout.defaultSize(for: widget, packages: packageHost?.presentations ?? [:])
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: L10n.tr("Widget ayarları"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Spacer()
                Button(L10n.tr("Varsayılana dön")) {
                    packageWidgetSettings[key] = nil
                    widgetPreferences[widget] = nil
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(PackageWidgetSettingsSection.sections(isAvailable: envelope != nil), id: \.self) { item in
                    switch item {
                    case .size:
                        PackageWidgetSizePicker(
                            size: size,
                            allowedSizes: WidgetCatalog.allowedSizes(
                                for: widget,
                                canvasSize: canvas,
                                packages: packageHost?.presentations ?? [:]
                            ),
                            accent: dashboardButtonColor,
                            onSizeChanged: { widgetSizes[widget] = $0 }
                        )
                    case .appearance:
                        WidgetAppearanceSettingsSection(
                            preferences: packageAppearanceBinding(widget),
                            dashboardSurfaceColor: dashboardWidgetColor,
                            dashboardActionColor: dashboardButtonColor
                        )
                    case .content:
                        if let envelope {
                            packageContentSettings(envelope, instance: instance)
                        }
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.86)))
            .environment(\.colorScheme, .dark)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(rowSurfaceColor))
    }

    private func packageContentSettings(_ envelope: WidgetPackageEnvelope, instance: WidgetInstanceID) -> some View {
        let key = instance.storageKey
        let resolved = PackageWidgetSettings.resolved(manifest: envelope.manifest, stored: packageWidgetSettings[key])
        let model = PackageTileModel(
            title: PackageWidgetLocale.presentation(of: envelope).title,
            symbol: envelope.manifest.presentation.systemImageName,
            accent: PackageWidgetAccent.role(for: envelope.manifest.presentation),
            envelope: envelope,
            // The live script state when the instance runs, so recipes bound to it render here too.
            state: PackageWidgetSettings.mirroring(resolved, into: packageHost?.tiles[instance]?.state),
            status: .running,
            locale: PackageWidgetLocale.select(from: envelope.locales, languages: PackageWidgetLocale.currentLanguages)
        )
        return PackageWidgetTile(
            model: model,
            size: widgetSizes[instance.widget] ?? envelope.manifest.presentation.defaultSize,
            surface: .settings,
            onAction: { action, payload in
                guard let values = PackageWidgetSettings.applying(
                    action: action,
                    payload: payload,
                    to: packageWidgetSettings[key],
                    manifest: envelope.manifest
                ) else { return }
                packageWidgetSettings[key] = values
            },
            onOpenDetails: {}
        )
    }

    private func packageAppearanceBinding(_ widget: DashboardWidgetID) -> Binding<WidgetPreferences> {
        Binding(
            get: { widgetPreferences[widget] ?? WidgetPreferences() },
            set: { widgetPreferences[widget] = WidgetPreferences.sanitized($0) }
        )
    }

    /// The widgets the settings list: every package widget of the page being edited.
    /// "Tüm widgetlar": bütün dashboard sayfalarındaki ve ada ana ekranındaki paket widgetlar.
    private var manageableWidgets: [DashboardWidgetID] {
        Self.bulkAppearanceWidgets(pages: dashboardPagesWithCurrentDraft, islandHome: IslandModel.shared.homeLayout)
    }

    /// Toplu görünüm ayarlarının (opaklık, detay opaklığı) yazdığı paket widgetlar: önce sayfalar sırasıyla,
    /// sonra ada ana ekranı; her widget bir kez. Yerleşik widgetlar görünüm tercihi taşımadığından dışarıda kalır.
    static func bulkAppearanceWidgets(pages: [DashboardPage], islandHome: IslandHomeLayout) -> [DashboardWidgetID] {
        var seen = Set<DashboardWidgetID>()
        let fromPages = pages.flatMap(\.visibleWidgets)
        let fromHome = islandHome.packageIDs.map { DashboardWidgetID.package($0) }
        return (fromPages + fromHome).filter { $0.packageID != nil && seen.insert($0).inserted }
    }

    private var bulkWidgetOpacityValues: [Int] {
        manageableWidgets.map { widget in
            WidgetAppearancePreferences.opacityPercentage(in: widgetPreferences[widget] ?? WidgetPreferences())
        }
    }

    private var commonWidgetOpacityPercentage: Int? {
        guard let firstValue = bulkWidgetOpacityValues.first,
              bulkWidgetOpacityValues.allSatisfy({ $0 == firstValue }) else {
            return nil
        }
        return firstValue
    }

    private var bulkWidgetOpacityTitle: String {
        commonWidgetOpacityPercentage.map { "%\($0)" } ?? L10n.tr("Karışık")
    }

    private var bulkWidgetOpacityBinding: Binding<Double> {
        Binding(
            get: {
                if let commonWidgetOpacityPercentage {
                    return Double(commonWidgetOpacityPercentage)
                }
                let values = bulkWidgetOpacityValues
                guard !values.isEmpty else {
                    return Double(WidgetAppearancePreferences.defaultOpacityPercentage)
                }
                return Double(values.reduce(0, +)) / Double(values.count)
            },
            set: { opacity in
                let percentage = Int(opacity.rounded())
                for widget in manageableWidgets {
                    var preference = widgetPreferences[widget] ?? WidgetPreferences()
                    preference.integerOptions[WidgetAppearancePreferences.opacityPercentageKey] = percentage
                    widgetPreferences[widget] = preference
                }
            }
        )
    }

    private var bulkWidgetDetailOpacityValues: [Int] {
        manageableWidgets.map { widget in
            WidgetAppearancePreferences.detailOpacityPercentage(in: widgetPreferences[widget] ?? WidgetPreferences())
        }
    }

    private var commonWidgetDetailOpacityPercentage: Int? {
        guard let firstValue = bulkWidgetDetailOpacityValues.first,
              bulkWidgetDetailOpacityValues.allSatisfy({ $0 == firstValue }) else {
            return nil
        }
        return firstValue
    }

    private var bulkWidgetDetailOpacityTitle: String {
        commonWidgetDetailOpacityPercentage.map { "%\($0)" } ?? L10n.tr("Karışık")
    }

    private var bulkWidgetDetailOpacityBinding: Binding<Double> {
        Binding(
            get: {
                if let commonWidgetDetailOpacityPercentage {
                    return Double(commonWidgetDetailOpacityPercentage)
                }
                let values = bulkWidgetDetailOpacityValues
                guard !values.isEmpty else {
                    return Double(WidgetAppearancePreferences.defaultOpacityPercentage)
                }
                return Double(values.reduce(0, +)) / Double(values.count)
            },
            set: { opacity in
                let percentage = Int(opacity.rounded())
                for widget in manageableWidgets {
                    var preference = widgetPreferences[widget] ?? WidgetPreferences()
                    preference.integerOptions[WidgetAppearancePreferences.detailOpacityPercentageKey] = percentage
                    widgetPreferences[widget] = preference
                }
            }
        )
    }

    private func refreshPermissionStates() {
        guard !permissionsRefreshInProgress else { return }
        permissionsRefreshInProgress = true
        Task { @MainActor in
            defer { permissionsRefreshInProgress = false }
            let scan = await Task.detached(priority: .utility) { ScreenshotHistoryReader.read() }.value
            guard !Task.isCancelled else { return }
            refreshedPermissions = PermissionCenter.snapshot(screenshotStatus: scan.scanStatus)
        }
    }

    /// Asks every not-yet-requested permission one after another; each shows its own macOS prompt.
    private func requestAllPermissions(_ kinds: [PermissionKind]) {
        guard permissionInProgress == nil, let first = kinds.first else { return }
        permissionInProgress = first
        Task { @MainActor in
            defer { permissionInProgress = nil; refreshPermissionStates() }
            for kind in kinds {
                permissionInProgress = kind
                permissionFeedback[kind] = nil
                let granted = (try? await PermissionCenter.perform(.request, for: kind)) ?? false
                if !granted {
                    permissionFeedback[kind] = L10n.tr("İzin verilmedi. Yeniden izin vermek için Ayarları aç düğmesini kullanın.")
                }
            }
        }
    }

    private func runPermissionAction(_ action: PermissionCenter.Action, item: PermissionItem) {
        guard permissionInProgress == nil else { return }
        permissionInProgress = item.kind
        permissionFeedback[item.kind] = nil
        Task { @MainActor in
            defer { permissionInProgress = nil; refreshPermissionStates() }
            do {
                let completed = try await PermissionCenter.perform(action, for: item.kind)
                if completed, action == .chooseFolder {
                    permissionFeedback[item.kind] = L10n.tr("Klasör erişimi kaydedildi.")
                } else if completed, action == .openSettings {
                    permissionFeedback[item.kind] = L10n.tr("Sistem Ayarları’nda MacMaxxing anahtarını açın; geri döndüğünüzde durum güncellenir.")
                } else if !completed, action == .request {
                    permissionFeedback[item.kind] = L10n.tr("İzin verilmedi. Yeniden izin vermek için Ayarları aç düğmesini kullanın.")
                }
            } catch {
                let alert = AppThemedAlert()
                alert.messageText = item.kind.title
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func permissionRow(_ item: PermissionItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: item.kind.systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(color(for: item.level))
                .frame(width: 30, height: 30)
                .background(Circle().fill(color(for: item.level).opacity(0.12)))

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Text(item.kind.title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(primaryTextColor)
                    Spacer(minLength: 0)
                    Text(item.kind == .screenshotFolder && item.level == .allowed
                         ? L10n.tr("Okunabiliyor") : item.level.label)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(color(for: item.level))
                        .multilineTextAlignment(.trailing)
                }
                Text(item.detail)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
                    .fixedSize(horizontal: false, vertical: true)

                if item.kind == .screenshotFolder {
                    Text(ScreenshotHistoryReader.screenshotDirectory().path)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(secondaryTextColor)
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if let action = PermissionCenter.action(for: item) {
                    Button(action == .chooseFolder ? L10n.tr("Erişim Ver")
                           : action == .request ? L10n.tr("İzin iste") : L10n.tr("Ayarları aç")) {
                        runPermissionAction(action, item: item)
                    }
                    .buttonStyle(AppWindowButtonStyle())
                    .disabled(permissionInProgress != nil)
                    .accessibilityIdentifier("permission-action-\(item.kind)")
                }
                if let message = permissionFeedback[item.kind] {
                    Text(message)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(secondaryTextColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(rowSurfaceColor))
    }

    private func color(for level: PermissionLevel) -> Color {
        switch level {
        case .onUse, .notRequested: return .secondary
        case .allowed:
            return .green
        case .needsAction:
            return .orange
        case .unavailable:
            return .red
        }
    }
}

private struct SettingsWindowDragRegion: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        DraggableSettingsRegionView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class DraggableSettingsRegionView: NSView {
    private var initialMouseLocation: NSPoint?
    private var initialWindowOrigin: NSPoint?

    override var mouseDownCanMoveWindow: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        initialMouseLocation = NSEvent.mouseLocation
        initialWindowOrigin = window?.frame.origin
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let initialMouseLocation, let initialWindowOrigin else {
            return
        }

        let currentLocation = NSEvent.mouseLocation
        let delta = NSPoint(
            x: currentLocation.x - initialMouseLocation.x,
            y: currentLocation.y - initialMouseLocation.y
        )
        window.setFrameOrigin(
            NSPoint(
                x: initialWindowOrigin.x + delta.x,
                y: initialWindowOrigin.y + delta.y
            )
        )
    }

    override func mouseUp(with event: NSEvent) {
        initialMouseLocation = nil
        initialWindowOrigin = nil
    }
}

enum SettingsSection: CaseIterable {
    case general
    case panel
    case dynamicIsland
    case appearance
    case widgets
    case behavior
    case permissions
    case updates
    case logs
    case features

    var title: String {
        switch self {
        case .general:
            return L10n.text(.settingsSectionGeneral)
        case .panel:
            return L10n.text(.settingsSectionPanel)
        case .dynamicIsland:
            return L10n.tr("Dynamic Island")
        case .appearance:
            return L10n.text(.settingsSectionAppearance)
        case .widgets:
            return L10n.text(.settingsSectionWidgets)
        case .behavior:
            return L10n.text(.settingsSectionBehavior)
        case .permissions:
            return L10n.text(.settingsSectionPermissions)
        case .updates:
            return L10n.text(.settingsSectionUpdates)
        case .logs:
            return L10n.text(.settingsSectionLogs)
        case .features:
            return L10n.tr("Araçlar")
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape"
        case .panel:
            return "rectangle.topthird.inset.filled"
        case .dynamicIsland:
            return "capsule"
        case .appearance:
            return "paintpalette"
        case .widgets:
            return "square.grid.2x2"
        case .behavior:
            return "cursorarrow.motionlines"
        case .permissions:
            return "lock.shield"
        case .updates:
            return "arrow.down.circle"
        case .logs:
            return "doc.text.magnifyingglass"
        case .features:
            return "wrench.and.screwdriver"
        }
    }
}
