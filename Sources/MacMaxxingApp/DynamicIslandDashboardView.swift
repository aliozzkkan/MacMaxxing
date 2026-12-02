import AppKit
import Charts
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct DynamicIslandDashboardView: View {
    @ObservedObject private var language = AppLanguageStore.shared
    let settings: AppSettings
    let dashboardPanelWidth: CGFloat
    let onWidgetVisibilityChanged: (DashboardWidgetID, Bool) -> Void
    let onWidgetSizeChanged: (DashboardWidgetID, AppWidgetSize) -> Void
    let onWidgetPlacementChanged: (DashboardWidgetID, [DashboardWidgetID: AppWidgetPlacement]) -> Void
    let onOpenWidgetLibrary: (DashboardLayoutSlot?) -> Void
    let onSettingsSave: (AppSettings) -> Void
    @Binding var fileDropTargeted: Bool
    let onFilesDropped: ([URL]) -> Void

    @Environment(\.packageWidgetHost) private var packageHost
    @Environment(\.widgetCardSurfaceStyle) private var cardSurfaceStyle
    @Environment(\.widgetPanelIsLight) private var panelIsLight
    @Environment(\.widgetSurfaceColor) private var cardSurfaceColor
    @Environment(\.widgetActionColor) private var cardActionColor
    @State private var popup: IslandPopup?
    @State private var draggedWidget: DashboardWidgetID?
    @StateObject private var layoutInteraction = DashboardLayoutInteraction()
    @State private var pageSwipeWasBlocked = false
    @State private var pageMoveDirection = 1

    private var availableWidth: CGFloat {
        max(1, dashboardPanelWidth - CGFloat(NotchPanelLayout.dashboardHorizontalPadding))
    }

    private var widgetCanvasWidth: CGFloat {
        availableWidth
    }

    private var dashboardCanvasHeight: CGFloat {
        IslandDashboardCanvasMetrics.height(
            availableWidth: widgetCanvasWidth,
            for: settings.canvasSize
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                dashboardPageContent
                    .id(settings.activeDashboardPageID)
                    .transition(pageTransition)
            }
            .frame(width: widgetCanvasWidth, height: dashboardCanvasHeight, alignment: .leading)
            .clipped() // Page transitions stay above the reserved navigation area.

            if settings.dashboardPages.count > 1 {
                pageIndicator
                    .disabled(layoutInteraction.isEditing)
                    .opacity(layoutInteraction.isEditing ? 0.3 : 1)
                    .padding(.top, CGFloat(NotchPanelLayout.dashboardPageIndicatorGap))
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(pageSwipeGesture)
        .onReceive(IslandModel.shared.$pendingPackageDetail) { instance in
            guard let instance else { return }
            IslandModel.shared.pendingPackageDetail = nil
            popup = .packageDetail(instance)
        }
        .background {
            ZStack {
                if settings.dashboardPages.count > 1 {
                    DashboardPageScrollEventReader(
                        interaction: layoutInteraction,
                        isPopupOpen: popup != nil,
                        preferredAxis: settings.dashboardPageTransitionAxis,
                        onPageOffset: switchDashboardPage(offset:)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                FloatingWidgetDetailPresenter(
                    popup: popup,
                    size: CGSize(
                        width: popup.map { popupWidth(for: $0) } ?? 600,
                        height: CGFloat(NotchPanelLayout.dashboardPopupHeight)
                    ),
                    opacity: settings.detailPanelOpacity,
                    surfaceOpacity: popup.map(detailSurfaceOpacity(for:)) ?? 1,
                    glassIsLight: cardSurfaceStyle == .glass ? panelIsLight : nil,
                    content: {
                        guard let popup else {
                            return AnyView(EmptyView())
                        }
                        // The popup lives in its own panel: pass the package host along.
                        return AnyView(
                            popupView(popup)
                                .frame(
                                    width: popupWidth(for: popup),
                                    height: CGFloat(NotchPanelLayout.dashboardPopupHeight)
                                )
                                .environment(\.packageWidgetHost, packageHost)
                                // Detay kendi NSPanel'inde yaşar; ada ortamı otomatik geçmez.
                                .environment(\.widgetCardSurfaceStyle, cardSurfaceStyle)
                                .environment(\.widgetPanelIsLight, panelIsLight)
                                .environment(\.colorScheme, panelIsLight ? .light : .dark)
                                .environment(\.widgetSurfaceColor, cardSurfaceColor)
                                .environment(\.widgetActionColor, cardActionColor)
                                .modifier(DetailGlassEntrance())
                            )
                    }
                )
                .frame(width: 0, height: 0)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.88), value: settings.activeDashboardPageID)
        .animation(.spring(response: 0.24, dampingFraction: 0.9), value: popup)
        .onReceive(NotificationCenter.default.publisher(for: .macMaxxingOpenWidget)) { notification in
            // The command palette opens a package widget's details.
            guard let instance = notification.object as? WidgetInstanceID else { return }
            popup = .packageDetail(instance)
        }
    }

    private var dashboardPageContent: some View {
        ZStack {
            IslandWidgetCanvas(
                interaction: layoutInteraction,
                settings: settings,
                availableWidth: widgetCanvasWidth,
                onWidgetSizeChanged: onWidgetSizeChanged,
                onWidgetVisibilityChanged: onWidgetVisibilityChanged,
                draggedWidget: $draggedWidget,
                onPlacementChanged: onWidgetPlacementChanged,
                onOpenWidgetLibraryAtSlot: { onOpenWidgetLibrary($0) },
                onWidgetSettings: { widgetID in
                    popup = .packageSettings(WidgetInstanceID(pageID: settings.activeDashboardPageID, widget: widgetID))
                },
                fileDropTargeted: $fileDropTargeted,
                onOpenPackageDetails: { instance in
                    popup = .packageDetail(instance)
                }
            )

            if !settings.visibleWidgets.contains(where: { $0.packageID != nil }) {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 26, weight: .medium))
                    Text(verbatim: L10n.tr("Bu dashboard sayfası boş"))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Button(L10n.tr("Widget ekle")) {
                        onOpenWidgetLibrary(nil)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .foregroundStyle(Color.white.opacity(0.72))
            }
        }
        .frame(width: widgetCanvasWidth, height: dashboardCanvasHeight, alignment: .leading)
    }

    private var pageIndicator: some View {
        DashboardPageIndicator(
            pages: settings.dashboardPages,
            selectedID: settings.activeDashboardPageID,
            onSelect: switchDashboardPage(to:)
        )
    }

    private var pageTransition: AnyTransition {
        let insertionEdge: Edge
        let removalEdge: Edge
        switch settings.dashboardPageTransitionAxis {
        case .horizontal:
            insertionEdge = pageMoveDirection > 0 ? .trailing : .leading
            removalEdge = pageMoveDirection > 0 ? .leading : .trailing
        case .vertical:
            insertionEdge = pageMoveDirection > 0 ? .bottom : .top
            removalEdge = pageMoveDirection > 0 ? .top : .bottom
        }
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    private var pageSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 28)
            .onChanged { _ in
                if !layoutInteraction.allowsPageNavigation || draggedWidget != nil || popup != nil {
                    pageSwipeWasBlocked = true
                }
            }
            .onEnded { value in
                let wasBlocked = pageSwipeWasBlocked
                pageSwipeWasBlocked = false
                guard !wasBlocked, layoutInteraction.allowsPageNavigation,
                      draggedWidget == nil, popup == nil else { return }
                guard settings.dashboardPages.count > 1 else { return }
                let primaryDistance: CGFloat
                let crossDistance: CGFloat
                switch settings.dashboardPageTransitionAxis {
                case .horizontal:
                    primaryDistance = value.translation.width
                    crossDistance = value.translation.height
                case .vertical:
                    primaryDistance = value.translation.height
                    crossDistance = value.translation.width
                }
                guard abs(primaryDistance) > 54, abs(primaryDistance) > abs(crossDistance) * 1.15 else { return }
                switchDashboardPage(offset: primaryDistance < 0 ? 1 : -1)
            }
    }

    private func switchDashboardPage(offset: Int) {
        guard layoutInteraction.allowsPageNavigation, popup == nil else { return }
        guard let currentIndex = settings.dashboardPages.firstIndex(where: { $0.id == settings.activeDashboardPageID }) else { return }
        let targetIndex = currentIndex + offset
        guard settings.dashboardPages.indices.contains(targetIndex) else { return }
        pageMoveDirection = offset
        switchDashboardPage(to: settings.dashboardPages[targetIndex].id)
    }

    private func switchDashboardPage(to pageID: UUID) {
        guard layoutInteraction.allowsPageNavigation else { return }
        guard let targetIndex = settings.dashboardPages.firstIndex(where: { $0.id == pageID }),
              let currentIndex = settings.dashboardPages.firstIndex(where: { $0.id == settings.activeDashboardPageID }),
              targetIndex != currentIndex else { return }
        pageMoveDirection = targetIndex > currentIndex ? 1 : -1
        let page = settings.dashboardPages[targetIndex]
        popup = nil
        draggedWidget = nil
        onSettingsSave(AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: page.visibleWidgets,
            widgetSizes: page.widgetSizes,
            widgetPlacements: page.widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: page.canvasSize,
            dashboardTemplateID: page.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: page.id,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            packages: packageHost?.presentations ?? [:]
        ))
    }

    @ViewBuilder
    private func popupView(_ popup: IslandPopup) -> some View {
        switch popup {
        case .packageDetail(let instance):
            PackageWidgetDetailPopup(
                instance: instance,
                appearance: settings.widgetPreferences[instance.widget] ?? WidgetPreferences(),
                size: settings.widgetSizes[instance.widget]
                    ?? WidgetGridLayout.defaultSize(for: instance.widget, packages: packageHost?.presentations ?? [:]),
                onClose: { self.popup = nil }
            )
            .frame(width: popupWidth(for: popup), height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
        case .packageSettings(let instance):
            PackageWidgetSettingsPopup(
                instance: instance,
                size: settings.widgetSizes[instance.widget]
                    ?? WidgetGridLayout.defaultSize(for: instance.widget, packages: packageHost?.presentations ?? [:]),
                canvasSize: settings.canvasSize,
                preferences: settings.widgetPreferences[instance.widget] ?? WidgetPreferences(),
                onPreferencesChanged: { savePreferences($0, for: instance.widget) },
                onReset: { resetPackageWidget(instance) },
                onClose: { self.popup = nil },
                onSizeChanged: { onWidgetSizeChanged(instance.widget, $0) }
            )
            .frame(width: popupWidth(for: popup), height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
        }
    }

    private func popupWidth(for popup: IslandPopup) -> CGFloat {
        switch popup {
        case .packageDetail:
            // Detay penceresi dashboarddan bağımsızdır; veri grafikleri ve ölçüm
            // ayrıntıları dar dashboard genişliği yüzünden sıkıştırılmamalıdır.
            return 600
        case .packageSettings:
            return min(600, max(320, dashboardPanelWidth - 92))
        }
    }

    private func detailSurfaceOpacity(for popup: IslandPopup) -> Double {
        switch popup {
        case .packageSettings:
            return 1
        case .packageDetail(let instance):
            let preferences = settings.widgetPreferences[instance.widget] ?? WidgetPreferences()
            return Double(WidgetAppearancePreferences.detailOpacityPercentage(in: preferences)) / 100
        }
    }

    private func savePreferences(_ preferences: WidgetPreferences, for widget: DashboardWidgetID) {
        var updatedPreferences = settings.widgetPreferences
        updatedPreferences[widget] = WidgetPreferences.sanitized(preferences)
        save(widgetPreferences: updatedPreferences, packageWidgetSettings: settings.packageWidgetSettings)
    }

    /// One save that drops the package instance's settings and appearance preferences.
    private func resetPackageWidget(_ instance: WidgetInstanceID) {
        var preferences = settings.widgetPreferences
        var packageSettings = settings.packageWidgetSettings
        PackageWidgetSettings.resetting(instance, preferences: &preferences, settings: &packageSettings)
        save(widgetPreferences: preferences, packageWidgetSettings: packageSettings)
    }

    private func save(
        widgetPreferences updatedPreferences: [DashboardWidgetID: WidgetPreferences],
        packageWidgetSettings: [String: [String: JSONValue]]
    ) {
        onSettingsSave(AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: settings.visibleWidgets,
            widgetSizes: settings.widgetSizes,
            widgetPlacements: settings.widgetPlacements,
            widgetPreferences: updatedPreferences,
            packageWidgetSettings: packageWidgetSettings,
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
            packages: packageHost?.presentations ?? [:]
        ))
    }

}

enum IslandPopup: Equatable {
    case packageDetail(WidgetInstanceID)
    case packageSettings(WidgetInstanceID)
}

/// Dedicated footer; its hit targets never overlap the widget canvas.
struct DashboardPageIndicator: View {
    let pages: [DashboardPage]
    let selectedID: UUID
    let onSelect: (UUID) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(pages) { page in
                Button { onSelect(page.id) } label: {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(page.id == selectedID ? 0.85 : 0.3))
                        .frame(width: page.id == selectedID ? 18 : 6, height: 6)
                        .frame(width: 24, height: CGFloat(NotchPanelLayout.dashboardPageIndicatorHeight))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(page.displayName)
                .accessibilityLabel(page.displayName)
                .accessibilityAddTraits(page.id == selectedID ? [.isSelected] : [])
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: CGFloat(NotchPanelLayout.dashboardPageIndicatorHeight))
    }
}
