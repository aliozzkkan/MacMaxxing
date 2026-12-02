import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

struct SettingsPanelView: View {
    let launchAtLoginUpdates: AnyPublisher<LaunchAtLoginStatusUpdate, Never>
    let flushRequests: AnyPublisher<Void, Never>
    @ObservedObject var language = AppLanguageStore.shared
    @Environment(\.colorScheme) var systemColorScheme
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
    let packageHost: PackageWidgetHost?

    @State var permissionsRefreshInProgress = false
    @State var refreshedPermissions: [PermissionItem]?
    @State var permissionInProgress: PermissionKind?
    @State var permissionFeedback: [PermissionKind: String] = [:]

    @State var selectedSection: SettingsSection
    @State var refreshIntervalSeconds: Int
    @State var showsTopBarHandle: Bool
    @AppStorage(IslandTextSize.defaultsKey) var interfaceTextSize = IslandTextSize.normal.rawValue
    @AppStorage(IslandGesturePreferences.opensOnScrollKey) var gestureOpensOnScroll = true
    @AppStorage(IslandGesturePreferences.switchesTabsKey) var gestureSwitchesTabs = true
    @AppStorage(IslandGesturePreferences.skipsTracksKey) var gestureSkipsTracks = true
    @AppStorage(OutsideClickPreferences.closesOnOutsideClickKey) var closesOnOutsideClick = true
    @State var keepsMediaPlayerVisible: Bool
    @State var topCapsuleOffsetX: Int
    @State var topCapsuleOffsetY: Int
    @State var topCapsuleSizePercentage: Int
    @State var topCapsuleWidthAdjustment: Int
    @State var mediaPlayerOpacity: Double
    @State var theme: AppTheme
    @State var dashboardOpacity: Double
    @State var detailPanelOpacity: Double
    @State var dashboardOffsetX: Int
    @State var dashboardOffsetY: Int
    @State var dashboardOpeningAnimation: DashboardOpeningAnimation
    @State var notchHiderEnabled: Bool
    @State var dashboardBackgroundColor: Color
    @State var dashboardWidgetColor: Color
    @State var dashboardButtonColor: Color
    @State var dashboardBorderColor: Color
    @State var dashboardUsesDarkOverlay: Bool
    @State var notchConnectorStyle: DashboardNotchConnectorStyle
    @State var notchConnectorWidthPercentage: Int
    @State var liquidGlass: LiquidGlassAppearance
    @State var iconPreferences = AppIconPersonalization.shared.preferences
    @State var notchExtras: NotchExtrasPreferences
    @ObservedObject var audioLevelStatus = AudioLevelStatusModel.shared
    @State var launchAtLogin: Bool
    @State var visibleWidgets: [DashboardWidgetID]
    @State var widgetSizes: [DashboardWidgetID: AppWidgetSize]
    @State var widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
    @State var widgetPreferences: [DashboardWidgetID: WidgetPreferences]
    @State var packageWidgetSettings: [String: [String: JSONValue]]
    @State var removedBundledPackages: Set<WidgetPackageID>
    @State var expandedPackageSettings: WidgetPackageID?
    /// Bumped when installed package presentations change, so package rows refresh when records load.
    @State var hostRevision = 0
    @State var canvasColumns: Int
    @State var canvasRows: Int
    @State var dashboardTemplateID: String?
    @State var dashboardPages: [DashboardPage]
    @State var activeDashboardPageID: UUID
    @State var dashboardPageTransitionAxis: DashboardPageTransitionAxis
    @State var capsuleMetric: CapsuleMetric
    @State var widgetHoverEffect: WidgetHoverEffect
    @State var hoverOpenDelayMilliseconds: Int
    @State var hoverCloseDelayMilliseconds: Int
    @State var browserMediaControlsEnabled: Bool
    @State var screenshotShelfEnabled: Bool
    @State var screenshotShelfReplacesSystemThumbnail: Bool
    @State var pendingSaveTask: Task<Void, Never>?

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

    var header: some View {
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

    var sidebar: some View {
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

    var sidebarContent: some View {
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
    var selectedContent: some View {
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
        case .shortcuts:
            ShortcutsSettingsView(colorScheme: resolvedColorScheme)
        }
    }

    var footer: some View {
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

    var settingsSummary: some View {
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

    var systemIsDark: Bool {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    func summaryLine(_ value: String, _ label: String) -> some View {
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

    var settingsBackground: some View {
        AppSettingsSurfaceBackground(colorScheme: resolvedColorScheme)
    }

    var resolvedColorScheme: ColorScheme {
        theme == .system ? systemColorScheme : (theme == .dark ? .dark : .light)
    }

    var primaryTextColor: Color {
        resolvedColorScheme == .dark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15)
    }

    var secondaryTextColor: Color {
        primaryTextColor.opacity(0.52)
    }

    var tertiaryTextColor: Color {
        primaryTextColor.opacity(0.32)
    }

    var controlSurfaceColor: Color {
        primaryTextColor.opacity(0.075)
    }

    var selectedSurfaceColor: Color {
        primaryTextColor.opacity(0.13)
    }

    var rowSurfaceColor: Color {
        primaryTextColor.opacity(0.070)
    }

    var separatorColor: Color {
        primaryTextColor.opacity(0.12)
    }

    var currentSettings: AppSettings {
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

    func scheduleSave(_ settings: AppSettings) {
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

    func flushPendingSave() {
        guard pendingSaveTask != nil else { return }
        pendingSaveTask?.cancel()
        pendingSaveTask = nil
        onSave(currentSettings)
    }

    func closeSettings() {
        flushPendingSave()
        onClose()
    }
}
