import Foundation

public struct AppSettings: Equatable, Sendable {
    public let refreshIntervalSeconds: Int
    public let showsTopBarHandle: Bool
    public let keepsMediaPlayerVisible: Bool
    public let topCapsuleOffsetX: Int
    public let topCapsuleOffsetY: Int
    public let topCapsuleSizePercentage: Int
    public let topCapsuleWidthAdjustment: Int
    public let mediaPlayerOpacity: Double
    public let theme: AppTheme
    public let dashboardOpacity: Double
    public let detailPanelOpacity: Double
    public let dashboardOffsetX: Int
    public let dashboardOffsetY: Int
    public let dashboardOpeningAnimation: DashboardOpeningAnimation
    public let dashboardAppearance: DashboardAppearance
    public let notchHiderEnabled: Bool
    public let launchAtLogin: Bool
    public let visibleWidgets: [DashboardWidgetID]
    public let widgetSizes: [DashboardWidgetID: AppWidgetSize]
    public let widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
    public let widgetPreferences: [DashboardWidgetID: WidgetPreferences]
    /// Per-instance package settings, keyed by `WidgetInstanceID.storageKey`.
    public let packageWidgetSettings: [String: [String: JSONValue]]
    /// Bundled packages the user removed; they are not reinstalled at launch.
    public let removedBundledPackages: Set<WidgetPackageID>
    public let canvasSize: WidgetCanvasSize
    public let dashboardTemplateID: String?
    public let dashboardPages: [DashboardPage]
    public let activeDashboardPageID: UUID
    public let dashboardPageTransitionAxis: DashboardPageTransitionAxis
    public let capsuleMetric: CapsuleMetric
    public let widgetHoverEffect: WidgetHoverEffect
    public let hoverOpenDelayMilliseconds: Int
    public let hoverCloseDelayMilliseconds: Int
    public let browserMediaControlsEnabled: Bool
    public let screenshotShelfEnabled: Bool
    public let screenshotShelfReplacesSystemThumbnail: Bool

    public static let allowedRefreshIntervals = [5, 10, 30, 60]
    public static let allowedHoverOpenDelays = [120, 220, 350, 500]
    public static let allowedHoverCloseDelays = [180, 320, 500, 750]
    public static let allowedCanvasSizes = WidgetCanvasSize.allowed
    public static let defaultCanvasSize = WidgetCanvasSize.default
    /// The first-launch home page: the seven bundled packages in the cells the first-launch
    /// profile (`FirstLaunchPreferences.plist`) gives them.
    public static let defaultVisibleWidgets: [DashboardWidgetID] = PackageMigrationTable.firstLaunchHomeLayout.map { .package($0.id) }
    public static let defaultCapsuleMetric: CapsuleMetric = .incomingPower
    public static let defaultWidgetHoverEffect: WidgetHoverEffect = .frame
    public static let defaultHoverOpenDelayMilliseconds = 220
    public static let defaultHoverCloseDelayMilliseconds = 320
    public static let defaultBrowserMediaControlsEnabled = true
    public static let defaultKeepsMediaPlayerVisible = true
    public static let defaultTopCapsuleOffsetX = 0
    public static let defaultTopCapsuleOffsetY = 0
    public static let defaultTopCapsuleSizePercentage = 100
    public static let defaultTopCapsuleWidthAdjustment = 0
    public static let defaultMediaPlayerOpacity = 1.0
    public static let topCapsuleOffsetRange = -500...500
    public static let topCapsuleSizePercentageRange = 60...180
    public static let topCapsuleWidthAdjustmentRange = 0...600
    public static let mediaPlayerOpacityRange = 0.0...1.0
    public static let defaultScreenshotShelfEnabled = false
    public static let defaultScreenshotShelfReplacesSystemThumbnail = false
    public static let defaultDashboardOpacity = 0.82
    public static let dashboardOpacityRange = 0.0...1.0
    public static let defaultDetailPanelOpacity = 1.0
    public static let detailPanelOpacityRange = 0.0...1.0
    public static let defaultDashboardOffsetX = 0
    public static let defaultDashboardOffsetY = 2
    public static let defaultDashboardOpeningAnimation: DashboardOpeningAnimation = .dynamicIsland
    public static let defaultNotchHiderEnabled = true
    public static let dashboardOffsetRange = -500...500
    public static let defaultDashboardPageID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let defaultDashboardPageTransitionAxis: DashboardPageTransitionAxis = .horizontal
    public static let maximumDashboardPageCount = 8
    public static let defaultWidgetSizes: [DashboardWidgetID: AppWidgetSize] = Dictionary(
        uniqueKeysWithValues: PackageMigrationTable.firstLaunchHomeLayout.map { (DashboardWidgetID.package($0.id), $0.size) }
    )
    public static let defaultWidgetPlacements: [DashboardWidgetID: AppWidgetPlacement] = Dictionary(
        uniqueKeysWithValues: PackageMigrationTable.firstLaunchHomeLayout.map { (DashboardWidgetID.package($0.id), $0.placement) }
    )
    public static let `default` = AppSettings(
        refreshIntervalSeconds: 10,
        showsTopBarHandle: true,
        keepsMediaPlayerVisible: defaultKeepsMediaPlayerVisible,
        topCapsuleOffsetX: defaultTopCapsuleOffsetX,
        topCapsuleOffsetY: defaultTopCapsuleOffsetY,
        topCapsuleSizePercentage: defaultTopCapsuleSizePercentage,
        topCapsuleWidthAdjustment: defaultTopCapsuleWidthAdjustment,
        mediaPlayerOpacity: defaultMediaPlayerOpacity,
        theme: .dark,
        dashboardOpacity: defaultDashboardOpacity,
        detailPanelOpacity: defaultDetailPanelOpacity,
        dashboardOffsetX: defaultDashboardOffsetX,
        dashboardOffsetY: defaultDashboardOffsetY,
        dashboardOpeningAnimation: defaultDashboardOpeningAnimation,
        dashboardAppearance: .default,
        notchHiderEnabled: defaultNotchHiderEnabled,
        launchAtLogin: false,
        visibleWidgets: defaultVisibleWidgets,
        widgetSizes: defaultWidgetSizes,
        widgetPlacements: defaultWidgetPlacements,
        widgetPreferences: [:],
        packageWidgetSettings: [:],
        removedBundledPackages: [],
        canvasSize: defaultCanvasSize,
        dashboardTemplateID: nil,
        dashboardPages: nil,
        activeDashboardPageID: defaultDashboardPageID,
        dashboardPageTransitionAxis: defaultDashboardPageTransitionAxis,
        capsuleMetric: defaultCapsuleMetric,
        widgetHoverEffect: defaultWidgetHoverEffect,
        hoverOpenDelayMilliseconds: defaultHoverOpenDelayMilliseconds,
        hoverCloseDelayMilliseconds: defaultHoverCloseDelayMilliseconds,
        browserMediaControlsEnabled: defaultBrowserMediaControlsEnabled,
        screenshotShelfEnabled: defaultScreenshotShelfEnabled,
        screenshotShelfReplacesSystemThumbnail: defaultScreenshotShelfReplacesSystemThumbnail
    )

    public init(
        refreshIntervalSeconds: Int,
        showsTopBarHandle: Bool,
        keepsMediaPlayerVisible: Bool = Self.defaultKeepsMediaPlayerVisible,
        topCapsuleOffsetX: Int = Self.defaultTopCapsuleOffsetX,
        topCapsuleOffsetY: Int = Self.defaultTopCapsuleOffsetY,
        topCapsuleSizePercentage: Int = Self.defaultTopCapsuleSizePercentage,
        topCapsuleWidthAdjustment: Int = Self.defaultTopCapsuleWidthAdjustment,
        mediaPlayerOpacity: Double = Self.defaultMediaPlayerOpacity,
        theme: AppTheme,
        dashboardOpacity: Double = Self.defaultDashboardOpacity,
        detailPanelOpacity: Double = Self.defaultDetailPanelOpacity,
        dashboardOffsetX: Int = Self.defaultDashboardOffsetX,
        dashboardOffsetY: Int = Self.defaultDashboardOffsetY,
        dashboardOpeningAnimation: DashboardOpeningAnimation = Self.defaultDashboardOpeningAnimation,
        dashboardAppearance: DashboardAppearance = .default,
        notchHiderEnabled: Bool = Self.defaultNotchHiderEnabled,
        launchAtLogin: Bool = false,
        visibleWidgets: [DashboardWidgetID] = Self.defaultVisibleWidgets,
        widgetSizes: [DashboardWidgetID: AppWidgetSize] = Self.defaultWidgetSizes,
        widgetPlacements: [DashboardWidgetID: AppWidgetPlacement] = Self.defaultWidgetPlacements,
        widgetPreferences: [DashboardWidgetID: WidgetPreferences] = [:],
        packageWidgetSettings: [String: [String: JSONValue]] = [:],
        removedBundledPackages: Set<WidgetPackageID> = [],
        canvasSize: WidgetCanvasSize = Self.defaultCanvasSize,
        dashboardTemplateID: String? = nil,
        dashboardPages: [DashboardPage]? = nil,
        activeDashboardPageID: UUID? = nil,
        dashboardPageTransitionAxis: DashboardPageTransitionAxis = Self.defaultDashboardPageTransitionAxis,
        capsuleMetric: CapsuleMetric = Self.defaultCapsuleMetric,
        widgetHoverEffect: WidgetHoverEffect = Self.defaultWidgetHoverEffect,
        hoverOpenDelayMilliseconds: Int = Self.defaultHoverOpenDelayMilliseconds,
        hoverCloseDelayMilliseconds: Int = Self.defaultHoverCloseDelayMilliseconds,
        browserMediaControlsEnabled: Bool = Self.defaultBrowserMediaControlsEnabled,
        screenshotShelfEnabled: Bool = Self.defaultScreenshotShelfEnabled,
        screenshotShelfReplacesSystemThumbnail: Bool = Self.defaultScreenshotShelfReplacesSystemThumbnail
    ) {
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.showsTopBarHandle = showsTopBarHandle
        self.keepsMediaPlayerVisible = keepsMediaPlayerVisible
        self.topCapsuleOffsetX = topCapsuleOffsetX
        self.topCapsuleOffsetY = topCapsuleOffsetY
        self.topCapsuleSizePercentage = topCapsuleSizePercentage
        self.topCapsuleWidthAdjustment = topCapsuleWidthAdjustment
        self.mediaPlayerOpacity = mediaPlayerOpacity
        self.theme = theme
        self.dashboardOpacity = dashboardOpacity
        self.detailPanelOpacity = detailPanelOpacity
        self.dashboardOffsetX = dashboardOffsetX
        self.dashboardOffsetY = dashboardOffsetY
        self.dashboardOpeningAnimation = dashboardOpeningAnimation
        self.dashboardAppearance = dashboardAppearance
        self.notchHiderEnabled = notchHiderEnabled
        self.launchAtLogin = launchAtLogin
        self.visibleWidgets = visibleWidgets
        self.widgetSizes = widgetSizes
        self.widgetPlacements = widgetPlacements
        self.widgetPreferences = widgetPreferences
        self.packageWidgetSettings = packageWidgetSettings
        self.removedBundledPackages = removedBundledPackages
        self.canvasSize = canvasSize
        self.dashboardTemplateID = dashboardTemplateID
        let fallbackPageID = activeDashboardPageID ?? Self.defaultDashboardPageID
        self.dashboardPages = dashboardPages?.isEmpty == false ? dashboardPages! : [DashboardPage(
            id: fallbackPageID,
            name: L10n.tr("Ana Sayfa"),
            nameKind: .home,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            canvasSize: canvasSize,
            dashboardTemplateID: dashboardTemplateID
        )]
        self.activeDashboardPageID = self.dashboardPages.contains(where: { $0.id == fallbackPageID })
            ? fallbackPageID
            : self.dashboardPages[0].id
        self.dashboardPageTransitionAxis = dashboardPageTransitionAxis
        self.capsuleMetric = capsuleMetric
        self.widgetHoverEffect = widgetHoverEffect
        self.hoverOpenDelayMilliseconds = hoverOpenDelayMilliseconds
        self.hoverCloseDelayMilliseconds = hoverCloseDelayMilliseconds
        self.browserMediaControlsEnabled = browserMediaControlsEnabled
        self.screenshotShelfEnabled = screenshotShelfEnabled
        self.screenshotShelfReplacesSystemThumbnail = screenshotShelfReplacesSystemThumbnail
    }

    /// A copy with new package widget settings and/or bundled-removal record. Neither value
    /// takes part in layout sanitizing, so the rest of the settings is kept as is.
    public func replacingPackageState(
        packageWidgetSettings: [String: [String: JSONValue]]? = nil,
        removedBundledPackages: Set<WidgetPackageID>? = nil
    ) -> AppSettings {
        AppSettings(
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
            dashboardAppearance: dashboardAppearance,
            notchHiderEnabled: notchHiderEnabled,
            launchAtLogin: launchAtLogin,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: widgetPreferences,
            packageWidgetSettings: packageWidgetSettings ?? self.packageWidgetSettings,
            removedBundledPackages: removedBundledPackages ?? self.removedBundledPackages,
            canvasSize: canvasSize,
            dashboardTemplateID: dashboardTemplateID,
            dashboardPages: dashboardPages,
            activeDashboardPageID: activeDashboardPageID,
            dashboardPageTransitionAxis: dashboardPageTransitionAxis,
            capsuleMetric: capsuleMetric,
            widgetHoverEffect: widgetHoverEffect,
            hoverOpenDelayMilliseconds: hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: browserMediaControlsEnabled,
            screenshotShelfEnabled: screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: screenshotShelfReplacesSystemThumbnail
        )
    }

    public static func sanitized(
        refreshIntervalSeconds: Int,
        showsTopBarHandle: Bool,
        keepsMediaPlayerVisible: Bool = Self.defaultKeepsMediaPlayerVisible,
        topCapsuleOffsetX: Int = Self.defaultTopCapsuleOffsetX,
        topCapsuleOffsetY: Int = Self.defaultTopCapsuleOffsetY,
        topCapsuleSizePercentage: Int = Self.defaultTopCapsuleSizePercentage,
        topCapsuleWidthAdjustment: Int = Self.defaultTopCapsuleWidthAdjustment,
        mediaPlayerOpacity: Double = Self.defaultMediaPlayerOpacity,
        theme: AppTheme,
        dashboardOpacity: Double = Self.defaultDashboardOpacity,
        detailPanelOpacity: Double = Self.defaultDetailPanelOpacity,
        dashboardOffsetX: Int = Self.defaultDashboardOffsetX,
        dashboardOffsetY: Int = Self.defaultDashboardOffsetY,
        dashboardOpeningAnimation: DashboardOpeningAnimation = Self.defaultDashboardOpeningAnimation,
        dashboardAppearance: DashboardAppearance = .default,
        notchHiderEnabled: Bool = Self.defaultNotchHiderEnabled,
        launchAtLogin: Bool = false,
        visibleWidgets: [DashboardWidgetID] = Self.defaultVisibleWidgets,
        widgetSizes: [DashboardWidgetID: AppWidgetSize] = Self.defaultWidgetSizes,
        widgetPlacements: [DashboardWidgetID: AppWidgetPlacement] = Self.defaultWidgetPlacements,
        widgetPreferences: [DashboardWidgetID: WidgetPreferences] = [:],
        packageWidgetSettings: [String: [String: JSONValue]] = [:],
        removedBundledPackages: Set<WidgetPackageID> = [],
        canvasSize: WidgetCanvasSize = Self.defaultCanvasSize,
        dashboardTemplateID: String? = nil,
        dashboardPages: [DashboardPage]? = nil,
        activeDashboardPageID: UUID? = nil,
        dashboardPageTransitionAxis: DashboardPageTransitionAxis = Self.defaultDashboardPageTransitionAxis,
        capsuleMetric: CapsuleMetric = Self.defaultCapsuleMetric,
        widgetHoverEffect: WidgetHoverEffect = Self.defaultWidgetHoverEffect,
        hoverOpenDelayMilliseconds: Int = Self.defaultHoverOpenDelayMilliseconds,
        hoverCloseDelayMilliseconds: Int = Self.defaultHoverCloseDelayMilliseconds,
        browserMediaControlsEnabled: Bool = Self.defaultBrowserMediaControlsEnabled,
        screenshotShelfEnabled: Bool = Self.defaultScreenshotShelfEnabled,
        screenshotShelfReplacesSystemThumbnail: Bool = Self.defaultScreenshotShelfReplacesSystemThumbnail,
        preferredWidget: DashboardWidgetID? = nil,
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> AppSettings {
        let interval = allowedRefreshIntervals.contains(refreshIntervalSeconds) ? refreshIntervalSeconds : Self.default.refreshIntervalSeconds
        let openDelay = allowedHoverOpenDelays.contains(hoverOpenDelayMilliseconds) ? hoverOpenDelayMilliseconds : Self.default.hoverOpenDelayMilliseconds
        let closeDelay = allowedHoverCloseDelays.contains(hoverCloseDelayMilliseconds) ? hoverCloseDelayMilliseconds : Self.default.hoverCloseDelayMilliseconds
        let sanitizedDashboardOpacity = dashboardOpacity.isFinite
            ? min(max(dashboardOpacity, dashboardOpacityRange.lowerBound), dashboardOpacityRange.upperBound)
            : defaultDashboardOpacity
        let sanitizedDetailPanelOpacity = detailPanelOpacity.isFinite
            ? min(max(detailPanelOpacity, detailPanelOpacityRange.lowerBound), detailPanelOpacityRange.upperBound)
            : defaultDetailPanelOpacity
        let sanitizedDashboardOffsetX = min(max(dashboardOffsetX, dashboardOffsetRange.lowerBound), dashboardOffsetRange.upperBound)
        let sanitizedDashboardOffsetY = min(max(dashboardOffsetY, dashboardOffsetRange.lowerBound), dashboardOffsetRange.upperBound)
        let sanitizedTopCapsuleOffsetX = min(max(topCapsuleOffsetX, topCapsuleOffsetRange.lowerBound), topCapsuleOffsetRange.upperBound)
        let sanitizedTopCapsuleOffsetY = min(max(topCapsuleOffsetY, topCapsuleOffsetRange.lowerBound), topCapsuleOffsetRange.upperBound)
        let sanitizedTopCapsuleSizePercentage = min(
            max(topCapsuleSizePercentage, topCapsuleSizePercentageRange.lowerBound),
            topCapsuleSizePercentageRange.upperBound
        )
        let sanitizedTopCapsuleWidthAdjustment = min(
            max(topCapsuleWidthAdjustment, topCapsuleWidthAdjustmentRange.lowerBound),
            topCapsuleWidthAdjustmentRange.upperBound
        )
        let sanitizedMediaPlayerOpacity = mediaPlayerOpacity.isFinite
            ? min(max(mediaPlayerOpacity, mediaPlayerOpacityRange.lowerBound), mediaPlayerOpacityRange.upperBound)
            : defaultMediaPlayerOpacity
        let sanitizedCanvasSize = WidgetCanvasSize.sanitized(canvasSize)
        var seenWidgets: Set<DashboardWidgetID> = []
        // Package ids are kept even when the package is not installed (yet):
        // removing them here would silently delete the user's placement.
        let sanitizedWidgets = visibleWidgets.filter { widget in
            guard !seenWidgets.contains(widget) else {
                return false
            }
            seenWidgets.insert(widget)
            return true
        }
        // Boş liste geçerli bir kullanıcı tercihidir: kullanıcı dashboard'daki
        // tüm isteğe bağlı widget'ları kaldırmış olabilir. Varsayılan widget'lar
        // yalnızca hiç kayıt yokken çağıran katman tarafından sağlanır.
        let visible = sanitizedWidgets
        var sanitizedSizes = widgetSizes.reduce(into: [DashboardWidgetID: AppWidgetSize]()) { result, entry in
            let (widget, requestedSize) = entry
            guard WidgetCatalog.allowedSizes(for: widget, canvasSize: sanitizedCanvasSize, packages: packages)
                    .contains(requestedSize) else {
                return
            }
            result[widget] = requestedSize
        }
        for widget in visible where sanitizedSizes[widget] == nil {
            let allowedSizes = WidgetCatalog.allowedSizes(for: widget, canvasSize: sanitizedCanvasSize, packages: packages)
            let defaultSize = WidgetGridLayout.defaultSize(for: widget, packages: packages)
            sanitizedSizes[widget] = allowedSizes.contains(defaultSize) ? defaultSize : allowedSizes[0]
        }
        let selectedTemplate = DashboardLayoutTemplateCatalog.template(id: dashboardTemplateID)
            .flatMap { $0.canvasSize == sanitizedCanvasSize ? $0 : nil }
        let canvasVisibleWidgets = visible.filter(WidgetCatalog.isDashboardCanvasWidget)
        let fittedLayout = selectedTemplate.map { template in
            lockedTemplateLayout(
                visibleWidgets: canvasVisibleWidgets,
                widgetSizes: sanitizedSizes,
                requestedPlacements: widgetPlacements,
                template: template,
                preferredWidget: preferredWidget,
                packages: packages
            )
        } ?? fittedCanvasLayout(
            visibleWidgets: canvasVisibleWidgets,
            widgetSizes: sanitizedSizes,
            requestedPlacements: widgetPlacements,
            canvasSize: sanitizedCanvasSize,
            preferredWidget: preferredWidget,
            packages: packages
        )
        let finalVisibleWidgets = selectedTemplate == nil
            ? visible
            : visible.filter { !WidgetCatalog.isDashboardCanvasWidget($0) || fittedLayout.widgetPlacements[$0] != nil }
        let sanitizedPreferences = widgetPreferences.reduce(into: [DashboardWidgetID: WidgetPreferences]()) { result, entry in
            result[entry.key] = WidgetPreferences.sanitized(entry.value)
        }
        let requestedActivePageID = activeDashboardPageID.flatMap { candidate in
            dashboardPages?.contains(where: { $0.id == candidate }) == true ? candidate : nil
        } ?? dashboardPages?.first?.id ?? Self.defaultDashboardPageID
        let activePage = DashboardPage(
            id: requestedActivePageID,
            name: dashboardPages?.first(where: { $0.id == requestedActivePageID })?.name ?? L10n.tr("Ana Sayfa"),
            nameKind: dashboardPages?.first(where: { $0.id == requestedActivePageID })?.nameKind ?? .home,
            visibleWidgets: finalVisibleWidgets,
            widgetSizes: fittedLayout.widgetSizes,
            widgetPlacements: fittedLayout.widgetPlacements,
            canvasSize: fittedLayout.canvasSize,
            dashboardTemplateID: selectedTemplate?.id
        )
        var sanitizedPages: [DashboardPage]
        if let dashboardPages, !dashboardPages.isEmpty {
            var seenPageIDs: Set<UUID> = []
            sanitizedPages = dashboardPages.prefix(Self.maximumDashboardPageCount).compactMap { page in
                guard seenPageIDs.insert(page.id).inserted else { return nil }
                if page.id == requestedActivePageID { return activePage }
                let sanitizedPageSettings = AppSettings.sanitized(
                    refreshIntervalSeconds: interval,
                    showsTopBarHandle: showsTopBarHandle,
                    theme: theme,
                    visibleWidgets: page.visibleWidgets,
                    widgetSizes: page.widgetSizes,
                    widgetPlacements: page.widgetPlacements,
                    canvasSize: page.canvasSize,
                    dashboardTemplateID: page.dashboardTemplateID,
                    packages: packages
                )
                return DashboardPage(
                    id: page.id,
                    name: Self.sanitizedDashboardPageName(page.name, fallbackIndex: seenPageIDs.count),
                    nameKind: page.nameKind,
                    visibleWidgets: sanitizedPageSettings.visibleWidgets,
                    widgetSizes: sanitizedPageSettings.widgetSizes,
                    widgetPlacements: sanitizedPageSettings.widgetPlacements,
                    canvasSize: sanitizedPageSettings.canvasSize,
                    dashboardTemplateID: sanitizedPageSettings.dashboardTemplateID
                )
            }
            if !sanitizedPages.contains(where: { $0.id == requestedActivePageID }) {
                sanitizedPages.insert(activePage, at: 0)
            }
        } else {
            sanitizedPages = [activePage]
        }
        if let activeIndex = sanitizedPages.firstIndex(where: { $0.id == requestedActivePageID }) {
            sanitizedPages[activeIndex].name = Self.sanitizedDashboardPageName(
                sanitizedPages[activeIndex].name,
                fallbackIndex: activeIndex + 1
            )
        }

        return AppSettings(
            refreshIntervalSeconds: interval,
            showsTopBarHandle: showsTopBarHandle,
            keepsMediaPlayerVisible: keepsMediaPlayerVisible,
            topCapsuleOffsetX: sanitizedTopCapsuleOffsetX,
            topCapsuleOffsetY: sanitizedTopCapsuleOffsetY,
            topCapsuleSizePercentage: sanitizedTopCapsuleSizePercentage,
            topCapsuleWidthAdjustment: sanitizedTopCapsuleWidthAdjustment,
            mediaPlayerOpacity: sanitizedMediaPlayerOpacity,
            theme: theme,
            dashboardOpacity: sanitizedDashboardOpacity,
            detailPanelOpacity: sanitizedDetailPanelOpacity,
            dashboardOffsetX: sanitizedDashboardOffsetX,
            dashboardOffsetY: sanitizedDashboardOffsetY,
            dashboardOpeningAnimation: dashboardOpeningAnimation,
            dashboardAppearance: dashboardAppearance,
            notchHiderEnabled: notchHiderEnabled,
            launchAtLogin: launchAtLogin,
            visibleWidgets: finalVisibleWidgets,
            widgetSizes: fittedLayout.widgetSizes,
            widgetPlacements: fittedLayout.widgetPlacements,
            widgetPreferences: sanitizedPreferences,
            packageWidgetSettings: packageWidgetSettings,
            removedBundledPackages: removedBundledPackages,
            canvasSize: fittedLayout.canvasSize,
            dashboardTemplateID: selectedTemplate?.id,
            dashboardPages: sanitizedPages,
            activeDashboardPageID: requestedActivePageID,
            dashboardPageTransitionAxis: dashboardPageTransitionAxis,
            capsuleMetric: capsuleMetric,
            widgetHoverEffect: widgetHoverEffect,
            hoverOpenDelayMilliseconds: openDelay,
            hoverCloseDelayMilliseconds: closeDelay,
            browserMediaControlsEnabled: browserMediaControlsEnabled,
            screenshotShelfEnabled: screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: screenshotShelfReplacesSystemThumbnail
        )
    }

    private static func sanitizedDashboardPageName(_ name: String, fallbackIndex: Int) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L10n.tr("Sayfa \(fallbackIndex)") : String(trimmed.prefix(32))
    }

    private static func lockedTemplateLayout(
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        requestedPlacements: [DashboardWidgetID: AppWidgetPlacement],
        template: DashboardLayoutTemplate,
        preferredWidget: DashboardWidgetID?,
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> FittedCanvasLayout {
        var fittedSizes = widgetSizes
        var fittedPlacements: [DashboardWidgetID: AppWidgetPlacement] = [:]
        var occupiedSlotIDs: Set<String> = []
        let orderedWidgets: [DashboardWidgetID]
        if let preferredWidget, visibleWidgets.contains(preferredWidget) {
            orderedWidgets = [preferredWidget] + visibleWidgets.filter { $0 != preferredWidget }
        } else {
            orderedWidgets = visibleWidgets
        }

        // Önce kullanıcının halen aynı slota bağlı widgetlarını koru.
        for widget in orderedWidgets {
            guard let requestedPlacement = requestedPlacements[widget],
                  let slot = template.slots.first(where: {
                      $0.placement == requestedPlacement
                          && !occupiedSlotIDs.contains($0.id)
                          && WidgetCatalog.allowedSizes(for: widget, packages: packages).contains($0.size)
                  }) else {
                continue
            }
            fittedPlacements[widget] = slot.placement
            fittedSizes[widget] = slot.size
            occupiedSlotIDs.insert(slot.id)
        }

        // Yeni veya eski konumu artık geçerli olmayan widgetları ilk uyumlu
        // boş slota yerleştir. Slotların konumu ve boyutu hiçbir zaman değişmez.
        for widget in orderedWidgets where fittedPlacements[widget] == nil {
            guard let slot = template.slots.first(where: {
                !occupiedSlotIDs.contains($0.id)
                    && WidgetCatalog.allowedSizes(for: widget, packages: packages).contains($0.size)
            }) else {
                continue
            }
            fittedPlacements[widget] = slot.placement
            fittedSizes[widget] = slot.size
            occupiedSlotIDs.insert(slot.id)
        }

        return FittedCanvasLayout(
            widgetSizes: fittedSizes,
            widgetPlacements: fittedPlacements,
            canvasSize: template.canvasSize
        )
    }

    private static func fittedCanvasLayout(
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        requestedPlacements: [DashboardWidgetID: AppWidgetPlacement],
        canvasSize: WidgetCanvasSize,
        preferredWidget: DashboardWidgetID?,
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> FittedCanvasLayout {
        var fittedSizes = widgetSizes
        var fittedPlacements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: visibleWidgets,
            widgetSizes: fittedSizes,
            requestedPlacements: requestedPlacements,
            canvasSize: canvasSize,
            preferredWidget: preferredWidget,
            packages: packages
        )

        while fittedPlacements.count < visibleWidgets.count {
            let widgetToReduce: DashboardWidgetID?
            if let preferredWidget,
               visibleWidgets.contains(preferredWidget),
               nextSmallerSize(
                   than: fittedSizes[preferredWidget] ?? WidgetGridLayout.defaultSize(for: preferredWidget, packages: packages),
                   widget: preferredWidget,
                   canvasSize: canvasSize,
                   packages: packages
               ) != nil {
                widgetToReduce = preferredWidget
            } else {
                widgetToReduce = visibleWidgets.enumerated()
                    .compactMap { index, widget -> (index: Int, widget: DashboardWidgetID, area: Int)? in
                        let size = fittedSizes[widget] ?? WidgetGridLayout.defaultSize(for: widget, packages: packages)
                        guard nextSmallerSize(than: size, widget: widget, canvasSize: canvasSize, packages: packages) != nil else {
                            return nil
                        }
                        return (index, widget, widgetArea(for: size))
                    }
                    .sorted { lhs, rhs in
                        lhs.area == rhs.area ? lhs.index < rhs.index : lhs.area > rhs.area
                    }
                    .first?.widget
            }

            guard let widgetToReduce,
                  let smallerSize = nextSmallerSize(
                      than: fittedSizes[widgetToReduce] ?? WidgetGridLayout.defaultSize(for: widgetToReduce, packages: packages),
                      widget: widgetToReduce,
                      canvasSize: canvasSize,
                      packages: packages
                  ) else {
                break
            }

            fittedSizes[widgetToReduce] = smallerSize
            fittedPlacements = WidgetGridLayout.sanitizedPlacements(
                visibleWidgets: visibleWidgets,
                widgetSizes: fittedSizes,
                requestedPlacements: requestedPlacements,
                canvasSize: canvasSize,
                preferredWidget: preferredWidget,
                packages: packages
            )
        }

        if fittedPlacements.count < visibleWidgets.count {
            let expandedCanvasSizes = WidgetCanvasSize.allowed
                .filter { $0.columns >= canvasSize.columns && $0.rows >= canvasSize.rows }
                .sorted { lhs, rhs in
                    let lhsArea = lhs.columns * lhs.rows
                    let rhsArea = rhs.columns * rhs.rows
                    if lhsArea != rhsArea {
                        return lhsArea < rhsArea
                    }
                    let lhsGrowth = lhs.columns - canvasSize.columns + lhs.rows - canvasSize.rows
                    let rhsGrowth = rhs.columns - canvasSize.columns + rhs.rows - canvasSize.rows
                    return lhsGrowth < rhsGrowth
                }

            for expandedCanvasSize in expandedCanvasSizes where expandedCanvasSize != canvasSize {
                let expandedPlacements = WidgetGridLayout.sanitizedPlacements(
                    visibleWidgets: visibleWidgets,
                    widgetSizes: fittedSizes,
                    requestedPlacements: requestedPlacements,
                    canvasSize: expandedCanvasSize,
                    preferredWidget: preferredWidget,
                    packages: packages
                )
                guard expandedPlacements.count == visibleWidgets.count else {
                    continue
                }

                return FittedCanvasLayout(
                    widgetSizes: fittedSizes,
                    widgetPlacements: expandedPlacements,
                    canvasSize: expandedCanvasSize
                )
            }
        }

        return FittedCanvasLayout(
            widgetSizes: fittedSizes,
            widgetPlacements: fittedPlacements,
            canvasSize: canvasSize
        )
    }

    private static func nextSmallerSize(
        than currentSize: AppWidgetSize,
        widget: DashboardWidgetID,
        canvasSize: WidgetCanvasSize,
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> AppWidgetSize? {
        let currentSpan = WidgetGridLayout.span(for: currentSize)
        let currentArea = currentSpan.columns * currentSpan.rows

        return WidgetCatalog.allowedSizes(for: widget, canvasSize: canvasSize, packages: packages)
            .filter { widgetArea(for: $0) < currentArea }
            .sorted { lhs, rhs in
                let lhsArea = widgetArea(for: lhs)
                let rhsArea = widgetArea(for: rhs)
                if lhsArea != rhsArea {
                    return lhsArea > rhsArea
                }

                let lhsSpan = WidgetGridLayout.span(for: lhs)
                let rhsSpan = WidgetGridLayout.span(for: rhs)
                let lhsDistance = abs(lhsSpan.columns - currentSpan.columns) + abs(lhsSpan.rows - currentSpan.rows)
                let rhsDistance = abs(rhsSpan.columns - currentSpan.columns) + abs(rhsSpan.rows - currentSpan.rows)
                return lhsDistance == rhsDistance ? lhs.rawValue < rhs.rawValue : lhsDistance < rhsDistance
            }
            .first
    }

    private static func widgetArea(for size: AppWidgetSize) -> Int {
        let span = WidgetGridLayout.span(for: size)
        return span.columns * span.rows
    }

    private struct FittedCanvasLayout {
        let widgetSizes: [DashboardWidgetID: AppWidgetSize]
        let widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
        let canvasSize: WidgetCanvasSize
    }
}
