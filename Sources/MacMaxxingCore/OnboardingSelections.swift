import Foundation

/// Karşılama turunda yapılan görünüm ve çentik seçimleri. Ayar modeline yalnızca
/// bu seçimlerin dokunduğu alanları yazar; geri kalan her ayar korunur.
public struct OnboardingSelections: Equatable, Sendable {
    public var usesLiquidGlass: Bool
    public var material: LiquidGlassMaterial
    public var liveActivitiesEnabled: Bool
    public var systemHUDEnabled: Bool

    public init(
        usesLiquidGlass: Bool = true,
        material: LiquidGlassMaterial = .deep,
        liveActivitiesEnabled: Bool = true,
        systemHUDEnabled: Bool = true
    ) {
        self.usesLiquidGlass = usesLiquidGlass
        self.material = material
        self.liveActivitiesEnabled = liveActivitiesEnabled
        self.systemHUDEnabled = systemHUDEnabled
    }

    public init(settings: AppSettings) {
        let appearance = settings.dashboardAppearance
        self.init(
            usesLiquidGlass: appearance.liquidGlass.isEnabled,
            material: appearance.liquidGlass.material,
            liveActivitiesEnabled: appearance.notchExtras.liveActivitiesEnabled,
            systemHUDEnabled: appearance.notchExtras.systemHUDEnabled
        )
    }

    /// Seçimleri uygulanmış yeni ayarları döndürür.
    public func applying(to settings: AppSettings) -> AppSettings {
        let current = settings.dashboardAppearance
        let glass = current.liquidGlass
        let extras = current.notchExtras
        let appearance = DashboardAppearance(
            backgroundColor: current.backgroundColor,
            widgetColor: current.widgetColor,
            buttonColor: current.buttonColor,
            borderColor: current.borderColor,
            usesDarkOverlay: current.usesDarkOverlay,
            notchConnectorStyle: current.notchConnectorStyle,
            notchConnectorWidthPercentage: current.notchConnectorWidthPercentage,
            liquidGlass: LiquidGlassAppearance(
                isEnabled: usesLiquidGlass,
                material: material,
                usesMorphTransition: glass.usesMorphTransition,
                usesMinimalCards: glass.usesMinimalCards,
                usesMediaArtworkTint: glass.usesMediaArtworkTint,
                usesSolidInLowPowerMode: glass.usesSolidInLowPowerMode,
                usesIslandLayout: glass.usesIslandLayout,
                panelTheme: glass.panelTheme,
                glassTint: glass.glassTint
            ),
            // Turun dokunmadığı alanlar (yüzen oynatıcı, kilit ekranı, dalga formu) korunur.
            notchExtras: extras.updating(
                liveActivitiesEnabled: liveActivitiesEnabled,
                systemHUDEnabled: systemHUDEnabled
            )
        )
        return settings.replacingDashboardAppearance(appearance)
    }
}

extension AppSettings {
    /// Yalnızca panel görünümü değişen kopya; diğer ayarlar olduğu gibi kalır.
    public func replacingDashboardAppearance(_ appearance: DashboardAppearance) -> AppSettings {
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
            dashboardAppearance: appearance,
            notchHiderEnabled: notchHiderEnabled,
            launchAtLogin: launchAtLogin,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: widgetPreferences,
            packageWidgetSettings: packageWidgetSettings,
            removedBundledPackages: removedBundledPackages,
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
}
