import Foundation
import MacMaxxingCore

@MainActor
final class SettingsStore {
    private enum Key {
        static let refreshIntervalSeconds = "refreshIntervalSeconds"
        static let showsTopBarHandle = "showsTopBarHandle"
        static let keepsMediaPlayerVisible = "keepsMediaPlayerVisible"
        static let topCapsuleOffsetX = "topCapsuleOffsetX"
        static let topCapsuleOffsetY = "topCapsuleOffsetY"
        static let topCapsuleSizePercentage = "topCapsuleSizePercentage"
        static let topCapsuleWidthAdjustment = "topCapsuleWidthAdjustment"
        static let mediaPlayerOpacity = "mediaPlayerOpacity"
        static let theme = "theme"
        static let dashboardOpacity = "dashboardOpacity"
        static let detailPanelOpacity = "detailPanelOpacity"
        static let dashboardOffsetX = "dashboardOffsetX"
        static let dashboardOffsetY = "dashboardOffsetY"
        static let dashboardOpeningAnimation = "dashboardOpeningAnimation"
        static let notchHiderEnabled = "notchHiderEnabled"
        static let dashboardBackgroundColor = "dashboardBackgroundColor"
        static let dashboardWidgetColor = "dashboardWidgetColor"
        static let dashboardButtonColor = "dashboardButtonColor"
        static let dashboardBorderColor = "dashboardBorderColor"
        static let dashboardUsesDarkOverlay = "dashboardUsesDarkOverlay"
        static let dashboardNotchConnectorStyle = "dashboardNotchConnectorStyle"
        static let dashboardNotchConnectorWidth = "dashboardNotchConnectorWidth"
        static let liquidGlassEnabled = "liquidGlassEnabled"
        static let liquidGlassMaterial = "liquidGlassMaterial"
        static let liquidGlassMorphTransition = "liquidGlassMorphTransition"
        static let liquidGlassMinimalCards = "liquidGlassMinimalCards"
        static let liquidGlassMediaArtworkTint = "liquidGlassMediaArtworkTint"
        static let liquidGlassSolidInLowPower = "liquidGlassSolidInLowPower"
        static let liquidGlassIslandLayout = "liquidGlassIslandLayout"
        static let liquidGlassPanelTheme = "liquidGlassPanelTheme"
        static let liquidGlassTint = "liquidGlassTint"
        static let liveActivitiesEnabled = "liveActivitiesEnabled"
        static let enabledLiveActivities = "enabledLiveActivities"
        static let disabledLiveActivities = "disabledLiveActivities"
        static let systemHUDEnabled = "systemHUDEnabled"
        static let floatingPlayerEnabled = "floatingPlayerEnabled"
        static let lockScreenPlayerEnabled = "lockScreenPlayerEnabled"
        static let lockScreenWidgets = "lockScreenWidgets"
        static let audioReactiveWaveform = "audioReactiveWaveform"
        static let launchAtLogin = "launchAtLogin"
        static let visibleWidgets = "visibleWidgets"
        static let widgetSizes = "widgetSizes"
        static let widgetPlacements = "widgetPlacements"
        static let widgetPreferencePrefix = "widget.preference."
        static let canvasSize = "canvasSize"
        static let dashboardTemplateID = "dashboardTemplateID"
        /// Built-in widgets only, in the pre-package format the shipped app reads.
        static let dashboardPages = "dashboardPages"
        /// Every widget including packages, keyed by `DashboardWidgetID.storedValue`.
        static let dashboardPagesV2 = "dashboardPagesV2"
        /// Unreadable V2 data, kept once so a later version can recover it.
        static let dashboardPagesV2Corrupt = "dashboardPagesV2Corrupt"
        static let packageWidgetPreferences = "packageWidgetPreferences"
        static let packageWidgetSettings = "packageWidgetSettings"
        /// Unreadable package preference/setting data, kept once so a later save cannot discard it.
        static let packageWidgetPreferencesCorrupt = "packageWidgetPreferencesCorrupt"
        static let packageWidgetSettingsCorrupt = "packageWidgetSettingsCorrupt"
        static let removedBundledPackages = "removedBundledPackages"
        static let activeDashboardPageID = "activeDashboardPageID"
        static let dashboardPageTransitionAxis = "dashboardPageTransitionAxis"
        static let capsuleMetric = "capsuleMetric"
        static let widgetHoverEffect = "widgetHoverEffect"
        static let hoverOpenDelayMilliseconds = "hoverOpenDelayMilliseconds"
        static let hoverCloseDelayMilliseconds = "hoverCloseDelayMilliseconds"
        static let browserMediaControlsEnabled = "browserMediaControlsEnabled"
        static let screenshotShelfEnabled = "screenshotShelfEnabled"
        static let screenshotShelfReplacesSystemThumbnail = "screenshotShelfReplacesSystemThumbnail"
        static let islandHomeLayout = "islandHomeLayout"
        /// One-time upgrade flags of the 1.1.x app. This version no longer reads them, but it keeps
        /// writing them (`save`) so an older app sharing the defaults does not re-add widgets.
        static let olderAppUpgradeFlags = [
            "hasMigratedHistoryWidgets", "hasMigratedAwakeControlWidget", "hasMigratedTeleprompterWidget",
            "hasMigratedCompactDashboardLayout", "hasMigratedFittedWidgetCards"
        ]
        static let hasMigratedDashboardOffsetYToTwo = "hasMigratedDashboardOffsetYToTwo"
        static let hasMigratedDetailPanelOpacityToFull = "hasMigratedDetailPanelOpacityToFull"
        static let hasMigratedUnifiedWidgetSurfaceColor = "hasMigratedUnifiedWidgetSurfaceColor"
        /// Phase 1's System Health flag; it counts as that built-in's migration in `migratedLegacyWidgets`.
        static let didMigrateSystemHealthPackage = "didMigrateSystemHealthPackage"
        /// Legacy raw values whose package migration (or retirement) already ran. From then on
        /// their legacy-key entries are read as the package or dropped (`LegacyPackageMapping`).
        static let migratedLegacyWidgets = "migratedLegacyWidgets"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
    }

    /// Raw values `PackageMigrationRunner` already migrated; phase 1's System Health flag counts.
    var migratedLegacyWidgets: Set<String> {
        var result = Set(defaults.stringArray(forKey: Key.migratedLegacyWidgets) ?? [])
        if defaults.bool(forKey: Key.didMigrateSystemHealthPackage),
           let rawValue = LegacyPackageMapping.legacyRawValue(for: LegacyPackageMapping.systemHealthPackageID) {
            result.insert(rawValue)
        }
        return result
    }

    /// Adds `rawValues`; the stored list also takes over phase 1's System Health flag.
    func markMigrated(_ rawValues: Set<String>) {
        let stored = defaults.stringArray(forKey: Key.migratedLegacyWidgets)
        let updated = migratedLegacyWidgets.union(rawValues)
        guard stored.map(Set.init) != updated else { return }
        defaults.set(updated.sorted(), forKey: Key.migratedLegacyWidgets)
    }

    /// Ana sekmenin öğe listesi; kayıt yoksa ya da bozuksa bugünkü düzen.
    func loadHomeLayout() -> IslandHomeLayout {
        IslandHomeLayout.decoded(from: defaults.data(forKey: Key.islandHomeLayout))
    }

    func saveHomeLayout(_ layout: IslandHomeLayout) {
        if layout.isDefault {
            defaults.removeObject(forKey: Key.islandHomeLayout)
        } else if let data = layout.encoded() {
            defaults.set(data, forKey: Key.islandHomeLayout)
        }
    }

    func load() -> AppSettings {
        GlassBackdrop.solidInLowPower = defaults.object(forKey: Key.liquidGlassSolidInLowPower) as? Bool ?? true
        let interval = defaults.object(forKey: Key.refreshIntervalSeconds) as? Int ?? AppSettings.default.refreshIntervalSeconds
        let showsHandle = defaults.object(forKey: Key.showsTopBarHandle) as? Bool ?? AppSettings.default.showsTopBarHandle
        let keepsMediaPlayerVisible = defaults.object(forKey: Key.keepsMediaPlayerVisible) as? Bool
            ?? AppSettings.default.keepsMediaPlayerVisible
        let topCapsuleOffsetX = defaults.object(forKey: Key.topCapsuleOffsetX) as? Int
            ?? AppSettings.default.topCapsuleOffsetX
        let topCapsuleOffsetY = defaults.object(forKey: Key.topCapsuleOffsetY) as? Int
            ?? AppSettings.default.topCapsuleOffsetY
        let topCapsuleSizePercentage = defaults.object(forKey: Key.topCapsuleSizePercentage) as? Int
            ?? AppSettings.default.topCapsuleSizePercentage
        let topCapsuleWidthAdjustment = defaults.object(forKey: Key.topCapsuleWidthAdjustment) as? Int
            ?? AppSettings.default.topCapsuleWidthAdjustment
        let mediaPlayerOpacity = defaults.object(forKey: Key.mediaPlayerOpacity) as? Double
            ?? AppSettings.default.mediaPlayerOpacity
        let theme = AppTheme(rawValue: defaults.string(forKey: Key.theme) ?? "") ?? AppSettings.default.theme
        let dashboardOpacity = defaults.object(forKey: Key.dashboardOpacity) as? Double ?? AppSettings.default.dashboardOpacity
        var detailPanelOpacity = defaults.object(forKey: Key.detailPanelOpacity) as? Double ?? AppSettings.default.detailPanelOpacity
        let dashboardOffsetX = defaults.object(forKey: Key.dashboardOffsetX) as? Int ?? AppSettings.default.dashboardOffsetX
        var dashboardOffsetY = defaults.object(forKey: Key.dashboardOffsetY) as? Int ?? AppSettings.default.dashboardOffsetY
        if !defaults.bool(forKey: Key.hasMigratedDashboardOffsetYToTwo) {
            if dashboardOffsetY == 0 {
                dashboardOffsetY = AppSettings.defaultDashboardOffsetY
                defaults.set(dashboardOffsetY, forKey: Key.dashboardOffsetY)
            }
            defaults.set(true, forKey: Key.hasMigratedDashboardOffsetYToTwo)
        }
        if !defaults.bool(forKey: Key.hasMigratedDetailPanelOpacityToFull) {
            if abs(detailPanelOpacity - 0.82) < 0.000_001 {
                detailPanelOpacity = AppSettings.defaultDetailPanelOpacity
                defaults.set(detailPanelOpacity, forKey: Key.detailPanelOpacity)
            }
            defaults.set(true, forKey: Key.hasMigratedDetailPanelOpacityToFull)
        }
        let dashboardOpeningAnimation = DashboardOpeningAnimation(
            rawValue: defaults.string(forKey: Key.dashboardOpeningAnimation) ?? ""
        ) ?? AppSettings.defaultDashboardOpeningAnimation
        let notchHiderEnabled = defaults.object(forKey: Key.notchHiderEnabled) as? Bool
            ?? AppSettings.defaultNotchHiderEnabled
        let defaultAppearance = DashboardAppearance.default
        let storedBackgroundColor = defaults.string(forKey: Key.dashboardBackgroundColor)
        let backgroundColor: AppColorValue
        if storedBackgroundColor?.uppercased() == "090A0A" {
            // Önceki sürümün varsayılan koyu tonu kullanıcı tercihi sayılmaz;
            // fiziksel notch ile birleşmesi için yeni saf siyah varsayılana taşınır.
            backgroundColor = defaultAppearance.backgroundColor
            defaults.set(backgroundColor.rawValue, forKey: Key.dashboardBackgroundColor)
        } else {
            backgroundColor = AppColorValue(rawValue: storedBackgroundColor ?? "") ?? defaultAppearance.backgroundColor
        }
        let storedWidgetColor = defaults.string(forKey: Key.dashboardWidgetColor)
        let widgetColor: AppColorValue
        if !defaults.bool(forKey: Key.hasMigratedUnifiedWidgetSurfaceColor) {
            // Önceki varsayılan renk kullanıcı tercihi sayılmaz. Yeni ortak yüzey,
            // Anlık Güç kartının mevcut görünümündeki koyu tonu temel alır.
            if storedWidgetColor == nil || storedWidgetColor?.uppercased() == "1E2021" {
                widgetColor = defaultAppearance.widgetColor
                defaults.set(widgetColor.rawValue, forKey: Key.dashboardWidgetColor)
            } else {
                widgetColor = AppColorValue(rawValue: storedWidgetColor ?? "") ?? defaultAppearance.widgetColor
            }
            defaults.set(true, forKey: Key.hasMigratedUnifiedWidgetSurfaceColor)
        } else {
            widgetColor = AppColorValue(rawValue: storedWidgetColor ?? "") ?? defaultAppearance.widgetColor
        }
        let dashboardAppearance = DashboardAppearance(
            backgroundColor: backgroundColor,
            widgetColor: widgetColor,
            buttonColor: AppColorValue(rawValue: defaults.string(forKey: Key.dashboardButtonColor) ?? "") ?? defaultAppearance.buttonColor,
            borderColor: AppColorValue(rawValue: defaults.string(forKey: Key.dashboardBorderColor) ?? "") ?? defaultAppearance.borderColor,
            usesDarkOverlay: defaults.object(forKey: Key.dashboardUsesDarkOverlay) as? Bool
                ?? defaultAppearance.usesDarkOverlay,
            notchConnectorStyle: defaults.string(forKey: Key.dashboardNotchConnectorStyle)
                .flatMap(DashboardNotchConnectorStyle.init(rawValue:)) ?? defaultAppearance.notchConnectorStyle,
            notchConnectorWidthPercentage: defaults.object(forKey: Key.dashboardNotchConnectorWidth) as? Int
                ?? defaultAppearance.notchConnectorWidthPercentage,
            liquidGlass: LiquidGlassAppearance(
                isEnabled: defaults.object(forKey: Key.liquidGlassEnabled) as? Bool
                    ?? defaultAppearance.liquidGlass.isEnabled,
                material: defaults.string(forKey: Key.liquidGlassMaterial)
                    .flatMap(LiquidGlassMaterial.init(rawValue:)) ?? defaultAppearance.liquidGlass.material,
                usesMorphTransition: defaults.object(forKey: Key.liquidGlassMorphTransition) as? Bool
                    ?? defaultAppearance.liquidGlass.usesMorphTransition,
                usesMinimalCards: defaults.object(forKey: Key.liquidGlassMinimalCards) as? Bool
                    ?? defaultAppearance.liquidGlass.usesMinimalCards,
                usesMediaArtworkTint: defaults.object(forKey: Key.liquidGlassMediaArtworkTint) as? Bool
                    ?? defaultAppearance.liquidGlass.usesMediaArtworkTint,
                usesSolidInLowPowerMode: defaults.object(forKey: Key.liquidGlassSolidInLowPower) as? Bool
                    ?? defaultAppearance.liquidGlass.usesSolidInLowPowerMode,
                usesIslandLayout: defaults.object(forKey: Key.liquidGlassIslandLayout) as? Bool
                    ?? defaultAppearance.liquidGlass.usesIslandLayout,
                panelTheme: defaults.string(forKey: Key.liquidGlassPanelTheme)
                    .flatMap(LiquidGlassPanelTheme.init(rawValue:)) ?? defaultAppearance.liquidGlass.panelTheme,
                glassTint: LiquidGlassTint(storageValue: defaults.string(forKey: Key.liquidGlassTint))
            ),
            notchExtras: NotchExtrasPreferences(
                liveActivitiesEnabled: defaults.object(forKey: Key.liveActivitiesEnabled) as? Bool
                    ?? defaultAppearance.notchExtras.liveActivitiesEnabled,
                enabledLiveActivities: LiveActivityKind.enabledKinds(
                    storedDisabled: defaults.stringArray(forKey: Key.disabledLiveActivities),
                    legacyStoredEnabled: defaults.stringArray(forKey: Key.enabledLiveActivities)
                ) ?? defaultAppearance.notchExtras.enabledLiveActivities,
                systemHUDEnabled: defaults.object(forKey: Key.systemHUDEnabled) as? Bool
                    ?? defaultAppearance.notchExtras.systemHUDEnabled,
                floatingPlayerEnabled: defaults.object(forKey: Key.floatingPlayerEnabled) as? Bool
                    ?? defaultAppearance.notchExtras.floatingPlayerEnabled,
                lockScreenPlayerEnabled: defaults.object(forKey: Key.lockScreenPlayerEnabled) as? Bool
                    ?? defaultAppearance.notchExtras.lockScreenPlayerEnabled,
                lockScreenWidgets: LockScreenWidgetKind.enabledKinds(
                    stored: defaults.stringArray(forKey: Key.lockScreenWidgets)
                ),
                audioReactiveWaveform: defaults.object(forKey: Key.audioReactiveWaveform) as? Bool
                    ?? defaultAppearance.notchExtras.audioReactiveWaveform
            )
        )
        let launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool ?? AppSettings.default.launchAtLogin
        let storedWidgetRawValues = defaults.stringArray(forKey: Key.visibleWidgets)
        let visibleWidgets = storedWidgetRawValues.map { $0.compactMap(DashboardWidgetID.init(storedValue:)) }
            ?? AppSettings.defaultVisibleWidgets
        let storedWidgetSizes = defaults.dictionary(forKey: Key.widgetSizes) as? [String: String] ?? [:]
        var widgetSizes = storedWidgetSizes.reduce(into: [DashboardWidgetID: AppWidgetSize]()) { result, pair in
            guard let widget = DashboardWidgetID(storedValue: pair.key),
                  let size = AppWidgetSize(storedRawValue: pair.value) else {
                return
            }
            result[widget] = size
        }
        let storedWidgetPlacements = defaults.dictionary(forKey: Key.widgetPlacements) as? [String: String] ?? [:]
        var widgetPlacements = storedWidgetPlacements.reduce(into: [DashboardWidgetID: AppWidgetPlacement]()) { result, pair in
            guard let widget = DashboardWidgetID(storedValue: pair.key),
                  let placement = Self.decodePlacement(pair.value) else {
                return
            }
            result[widget] = placement
        }
        // Yeni semada her widget kendi anahtarinda tutulur. Bir widgetin bozuk
        // tercihi diger widgetlarin boyut ve konum verisini etkileyemez.
        for rawValue in LegacyWidgetRawValue.all {
            let widget = DashboardWidgetID.legacy(rawValue)
            if let size = defaults.string(forKey: Self.scopedSizeKey(for: rawValue)).flatMap(AppWidgetSize.init(storedRawValue:)) {
                widgetSizes[widget] = size
            }
            if let placement = defaults.string(forKey: Self.scopedPlacementKey(for: rawValue)).flatMap(Self.decodePlacement) {
                widgetPlacements[widget] = placement
            }
        }
        let canvasSize = defaults.string(forKey: Key.canvasSize).flatMap(WidgetCanvasSize.init(rawValue:)) ?? AppSettings.defaultCanvasSize
        let dashboardTemplateID = defaults.string(forKey: Key.dashboardTemplateID)
        let capsuleMetric = CapsuleMetric(rawValue: defaults.string(forKey: Key.capsuleMetric) ?? "") ?? AppSettings.default.capsuleMetric
        let widgetHoverEffect = WidgetHoverEffect(rawValue: defaults.string(forKey: Key.widgetHoverEffect) ?? "")
            ?? AppSettings.default.widgetHoverEffect
        let openDelay = defaults.object(forKey: Key.hoverOpenDelayMilliseconds) as? Int ?? AppSettings.default.hoverOpenDelayMilliseconds
        let closeDelay = defaults.object(forKey: Key.hoverCloseDelayMilliseconds) as? Int ?? AppSettings.default.hoverCloseDelayMilliseconds
        let browserMediaControlsEnabled = defaults.object(forKey: Key.browserMediaControlsEnabled) as? Bool ?? AppSettings.default.browserMediaControlsEnabled
        let screenshotShelfEnabled = defaults.object(forKey: Key.screenshotShelfEnabled) as? Bool
            ?? AppSettings.default.screenshotShelfEnabled
        let screenshotShelfReplacesSystemThumbnail = defaults.object(forKey: Key.screenshotShelfReplacesSystemThumbnail) as? Bool
            ?? AppSettings.default.screenshotShelfReplacesSystemThumbnail
        let decoder = JSONDecoder()
        let activeDashboardPageID = defaults.string(forKey: Key.activeDashboardPageID).flatMap(UUID.init(uuidString:))
        let migrated = migratedLegacyWidgets
        let layout = Self.reconciledDashboardLayout(
            legacyPages: defaults.data(forKey: Key.dashboardPages)
                .flatMap { try? decoder.decode([DashboardPage].self, from: $0) },
            fullPages: loadFullDashboardPages(decoder: decoder),
            legacyActivePage: DashboardActivePageContent(
                visibleWidgets: visibleWidgets,
                widgetSizes: widgetSizes.isEmpty && storedWidgetRawValues == nil ? AppSettings.defaultWidgetSizes : widgetSizes,
                widgetPlacements: widgetPlacements.isEmpty && storedWidgetRawValues == nil
                    ? AppSettings.defaultWidgetPlacements : widgetPlacements
            ),
            activePageID: activeDashboardPageID,
            migratedLegacyWidgets: migrated
        )
        let dashboardPages = layout.pages
        let visibleWidgetIDs = layout.activePage.visibleWidgets
        let widgetSizeIDs = layout.activePage.widgetSizes
        let widgetPlacementIDs = layout.activePage.widgetPlacements
        let dashboardPageTransitionAxis = DashboardPageTransitionAxis(
            rawValue: defaults.string(forKey: Key.dashboardPageTransitionAxis) ?? ""
        ) ?? AppSettings.defaultDashboardPageTransitionAxis
        var widgetPreferences: [DashboardWidgetID: WidgetPreferences] = [:]
        let packagePreferences: [String: WidgetPreferences] = loadLossyDictionary(
            forKey: Key.packageWidgetPreferences, corruptKey: Key.packageWidgetPreferencesCorrupt, decoder: decoder
        )
        for (storedValue, preference) in packagePreferences {
            guard let widget = DashboardWidgetID(storedValue: storedValue), widget.packageID != nil else { continue }
            widgetPreferences[widget] = preference
        }
        // The legacy content key also carries a migrated package's preferences, and an older
        // app may have edited it since, so it wins over the copy in the package key.
        for rawValue in LegacyWidgetRawValue.all {
            guard let data = defaults.data(forKey: Self.scopedContentKey(for: rawValue)),
                  let preference = try? decoder.decode(WidgetPreferences.self, from: data) else {
                continue
            }
            // A retired widget's preferences are gone once its migration ran.
            guard let id = LegacyPackageMapping.modernID(.legacy(rawValue), migrated: migrated) else { continue }
            widgetPreferences[id] = preference
        }
        let packageWidgetSettings: [String: [String: JSONValue]] = loadLossyDictionary(
            forKey: Key.packageWidgetSettings, corruptKey: Key.packageWidgetSettingsCorrupt, decoder: decoder
        )
        let removedBundledPackages = Set((defaults.stringArray(forKey: Key.removedBundledPackages) ?? []).map(WidgetPackageID.init(rawValue:)))
        return AppSettings.sanitized(
            refreshIntervalSeconds: interval,
            showsTopBarHandle: showsHandle,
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
            visibleWidgets: visibleWidgetIDs,
            widgetSizes: widgetSizeIDs.isEmpty && dashboardPages == nil ? AppSettings.defaultWidgetSizes : widgetSizeIDs,
            widgetPlacements: widgetPlacementIDs.isEmpty && dashboardPages == nil ? AppSettings.defaultWidgetPlacements : widgetPlacementIDs,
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
            hoverOpenDelayMilliseconds: openDelay,
            hoverCloseDelayMilliseconds: closeDelay,
            browserMediaControlsEnabled: browserMediaControlsEnabled,
            screenshotShelfEnabled: screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: screenshotShelfReplacesSystemThumbnail
        )
    }

    func save(_ settings: AppSettings) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        setIfChanged(settings.refreshIntervalSeconds, forKey: Key.refreshIntervalSeconds)
        setIfChanged(settings.showsTopBarHandle, forKey: Key.showsTopBarHandle)
        setIfChanged(settings.keepsMediaPlayerVisible, forKey: Key.keepsMediaPlayerVisible)
        setIfChanged(settings.topCapsuleOffsetX, forKey: Key.topCapsuleOffsetX)
        setIfChanged(settings.topCapsuleOffsetY, forKey: Key.topCapsuleOffsetY)
        setIfChanged(settings.topCapsuleSizePercentage, forKey: Key.topCapsuleSizePercentage)
        setIfChanged(settings.topCapsuleWidthAdjustment, forKey: Key.topCapsuleWidthAdjustment)
        setIfChanged(settings.mediaPlayerOpacity, forKey: Key.mediaPlayerOpacity)
        setIfChanged(settings.theme.rawValue, forKey: Key.theme)
        setIfChanged(settings.dashboardOpacity, forKey: Key.dashboardOpacity)
        setIfChanged(settings.detailPanelOpacity, forKey: Key.detailPanelOpacity)
        setIfChanged(settings.dashboardOffsetX, forKey: Key.dashboardOffsetX)
        setIfChanged(settings.dashboardOffsetY, forKey: Key.dashboardOffsetY)
        setIfChanged(settings.dashboardOpeningAnimation.rawValue, forKey: Key.dashboardOpeningAnimation)
        setIfChanged(settings.notchHiderEnabled, forKey: Key.notchHiderEnabled)
        setIfChanged(settings.dashboardAppearance.backgroundColor.rawValue, forKey: Key.dashboardBackgroundColor)
        setIfChanged(settings.dashboardAppearance.widgetColor.rawValue, forKey: Key.dashboardWidgetColor)
        setIfChanged(settings.dashboardAppearance.buttonColor.rawValue, forKey: Key.dashboardButtonColor)
        setIfChanged(settings.dashboardAppearance.borderColor.rawValue, forKey: Key.dashboardBorderColor)
        setIfChanged(settings.dashboardAppearance.usesDarkOverlay, forKey: Key.dashboardUsesDarkOverlay)
        setIfChanged(settings.dashboardAppearance.notchConnectorStyle.rawValue, forKey: Key.dashboardNotchConnectorStyle)
        setIfChanged(settings.dashboardAppearance.notchConnectorWidthPercentage, forKey: Key.dashboardNotchConnectorWidth)
        let liquidGlass = settings.dashboardAppearance.liquidGlass
        setIfChanged(liquidGlass.isEnabled, forKey: Key.liquidGlassEnabled)
        setIfChanged(liquidGlass.material.rawValue, forKey: Key.liquidGlassMaterial)
        setIfChanged(liquidGlass.usesMorphTransition, forKey: Key.liquidGlassMorphTransition)
        setIfChanged(liquidGlass.usesMinimalCards, forKey: Key.liquidGlassMinimalCards)
        setIfChanged(liquidGlass.usesMediaArtworkTint, forKey: Key.liquidGlassMediaArtworkTint)
        setIfChanged(liquidGlass.usesSolidInLowPowerMode, forKey: Key.liquidGlassSolidInLowPower)
        GlassBackdrop.solidInLowPower = liquidGlass.usesSolidInLowPowerMode
        setIfChanged(liquidGlass.usesIslandLayout, forKey: Key.liquidGlassIslandLayout)
        setIfChanged(liquidGlass.panelTheme.rawValue, forKey: Key.liquidGlassPanelTheme)
        setIfChanged(liquidGlass.glassTint.storageValue, forKey: Key.liquidGlassTint)
        let notchExtras = settings.dashboardAppearance.notchExtras
        setIfChanged(notchExtras.liveActivitiesEnabled, forKey: Key.liveActivitiesEnabled)
        setIfChanged(notchExtras.enabledLiveActivities.map(\.rawValue).sorted(), forKey: Key.enabledLiveActivities)
        // Kapatılanlar saklanır; sonradan eklenen bir tür açık gelir.
        setIfChanged(
            Set(LiveActivityKind.allCases).subtracting(notchExtras.enabledLiveActivities).map(\.rawValue).sorted(),
            forKey: Key.disabledLiveActivities
        )
        setIfChanged(notchExtras.systemHUDEnabled, forKey: Key.systemHUDEnabled)
        setIfChanged(notchExtras.floatingPlayerEnabled, forKey: Key.floatingPlayerEnabled)
        setIfChanged(notchExtras.lockScreenPlayerEnabled, forKey: Key.lockScreenPlayerEnabled)
        setIfChanged(notchExtras.lockScreenWidgets.map(\.rawValue), forKey: Key.lockScreenWidgets)
        setIfChanged(notchExtras.audioReactiveWaveform, forKey: Key.audioReactiveWaveform)
        setIfChanged(settings.launchAtLogin, forKey: Key.launchAtLogin)
        // Legacy keys keep exactly their old shape and only built-in widgets, so
        // an older app version sharing this defaults domain reads a valid layout.
        // Packages that replaced a built-in are written as that built-in (`LegacyPackageMapping`).
        let legacySizes = LegacyPackageMapping.legacyDictionary(settings.widgetSizes)
        let legacyPlacements = LegacyPackageMapping.legacyDictionary(settings.widgetPlacements)
        let legacyPreferences = LegacyPackageMapping.legacyDictionary(settings.widgetPreferences)
        setIfChanged(LegacyPackageMapping.legacyWidgets(settings.visibleWidgets), forKey: Key.visibleWidgets)
        setIfChanged(legacySizes.mapValues(\.rawValue), forKey: Key.widgetSizes)
        setIfChanged(legacyPlacements.mapValues(Self.encodePlacement), forKey: Key.widgetPlacements)
        for widget in LegacyWidgetRawValue.all {
            if let size = legacySizes[widget] {
                setIfChanged(size.rawValue, forKey: Self.scopedSizeKey(for: widget))
            } else {
                removeIfPresent(forKey: Self.scopedSizeKey(for: widget))
            }
            if let placement = legacyPlacements[widget] {
                setIfChanged(Self.encodePlacement(placement), forKey: Self.scopedPlacementKey(for: widget))
            } else {
                removeIfPresent(forKey: Self.scopedPlacementKey(for: widget))
            }
            if let preference = legacyPreferences[widget],
               let data = try? encoder.encode(preference) {
                setIfChanged(data, forKey: Self.scopedContentKey(for: widget))
            } else {
                removeIfPresent(forKey: Self.scopedContentKey(for: widget))
            }
        }
        setIfChanged(settings.canvasSize.rawValue, forKey: Key.canvasSize)
        if let dashboardTemplateID = settings.dashboardTemplateID {
            setIfChanged(dashboardTemplateID, forKey: Key.dashboardTemplateID)
        } else {
            removeIfPresent(forKey: Key.dashboardTemplateID)
        }
        if let pagesData = try? encoder.encode(settings.dashboardPages.map(\.legacyBuiltInRepresentation)) {
            setIfChanged(pagesData, forKey: Key.dashboardPages)
        }
        if let pagesData = try? encoder.encode(settings.dashboardPages) {
            setIfChanged(pagesData, forKey: Key.dashboardPagesV2)
        }
        let packagePreferences = settings.widgetPreferences.reduce(into: [String: WidgetPreferences]()) { result, entry in
            guard entry.key.packageID != nil else { return }
            result[entry.key.storedValue] = entry.value
        }
        if let data = try? encoder.encode(packagePreferences) {
            setIfChanged(data, forKey: Key.packageWidgetPreferences)
        }
        if let data = try? encoder.encode(settings.packageWidgetSettings) {
            setIfChanged(data, forKey: Key.packageWidgetSettings)
        }
        setIfChanged(settings.removedBundledPackages.map(\.rawValue).sorted(), forKey: Key.removedBundledPackages)
        setIfChanged(settings.activeDashboardPageID.uuidString, forKey: Key.activeDashboardPageID)
        setIfChanged(settings.dashboardPageTransitionAxis.rawValue, forKey: Key.dashboardPageTransitionAxis)
        setIfChanged(settings.capsuleMetric.rawValue, forKey: Key.capsuleMetric)
        setIfChanged(settings.widgetHoverEffect.rawValue, forKey: Key.widgetHoverEffect)
        setIfChanged(settings.hoverOpenDelayMilliseconds, forKey: Key.hoverOpenDelayMilliseconds)
        setIfChanged(settings.hoverCloseDelayMilliseconds, forKey: Key.hoverCloseDelayMilliseconds)
        setIfChanged(settings.browserMediaControlsEnabled, forKey: Key.browserMediaControlsEnabled)
        setIfChanged(settings.screenshotShelfEnabled, forKey: Key.screenshotShelfEnabled)
        setIfChanged(settings.screenshotShelfReplacesSystemThumbnail, forKey: Key.screenshotShelfReplacesSystemThumbnail)

        // Bu sürüm tarafından kaydedilen widget seçimi artık güncel şemadadır.
        // Aksi halde ilk kayıttan sonraki açılışta eski sürüm migrasyonları,
        // kullanıcının özellikle kapattığı widget'ları yeniden ekleyebilir.
        for flag in Key.olderAppUpgradeFlags { setIfChanged(true, forKey: flag) }
    }

    private func setIfChanged(_ value: Any, forKey key: String) {
        if let current = defaults.object(forKey: key) as? NSObject,
           current.isEqual(value) { return }
        defaults.set(value, forKey: key)
    }

    private func removeIfPresent(forKey key: String) {
        guard defaults.object(forKey: key) != nil else { return }
        defaults.removeObject(forKey: key)
    }

    private struct LossyEntry<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws {
            value = try? decoder.singleValueContainer().decode(Value.self)
        }
    }

    /// Decodes a `[String: Value]` blob entry by entry so one unreadable entry does not drop the
    /// rest. The original bytes are kept once under `corruptKey` whenever the blob or any entry
    /// could not be read, so the next save cannot silently discard them.
    private func loadLossyDictionary<Value: Decodable>(
        forKey key: String, corruptKey: String, decoder: JSONDecoder
    ) -> [String: Value] {
        guard let data = defaults.data(forKey: key) else { return [:] }
        func keepBackup() {
            if defaults.object(forKey: corruptKey) == nil { defaults.set(data, forKey: corruptKey) }
            NSLog("MacMaxxing: %@ okunamadı ya da bazı girdileri bozuk; ham veri %@ anahtarında saklandı", key, corruptKey)
        }
        guard let entries = try? decoder.decode([String: LossyEntry<Value>].self, from: data) else {
            keepBackup()
            if defaults.data(forKey: corruptKey) == data { defaults.removeObject(forKey: key) }
            return [:]
        }
        var result: [String: Value] = [:]
        for (entryKey, entry) in entries {
            if let value = entry.value { result[entryKey] = value }
        }
        if result.count != entries.count { keepBackup() }
        return result
    }

    /// Decodes the full layout. Unreadable data is kept once under a separate key
    /// before falling back, so the next save cannot silently discard it.
    private func loadFullDashboardPages(decoder: JSONDecoder) -> [DashboardPage]? {
        guard let data = defaults.data(forKey: Key.dashboardPagesV2) else { return nil }
        if let pages = try? decoder.decode([DashboardPage].self, from: data) { return pages }
        if defaults.object(forKey: Key.dashboardPagesV2Corrupt) == nil {
            defaults.set(data, forKey: Key.dashboardPagesV2Corrupt)
        }
        NSLog("MacMaxxing: dashboardPagesV2 okunamadı; ham veri %@ anahtarında saklandı, eski sayfalar kullanılıyor", Key.dashboardPagesV2Corrupt)
        // Once its bytes are kept, the unreadable copy is cleared, so the next load (before any
        // save rewrites it) neither logs again nor reads it.
        if defaults.data(forKey: Key.dashboardPagesV2Corrupt) == data {
            defaults.removeObject(forKey: Key.dashboardPagesV2)
        }
        return nil
    }

    struct DashboardActivePageContent: Equatable {
        var visibleWidgets: [DashboardWidgetID]
        var widgetSizes: [DashboardWidgetID: AppWidgetSize]
        var widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]

        init(
            visibleWidgets: [DashboardWidgetID],
            widgetSizes: [DashboardWidgetID: AppWidgetSize],
            widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
        ) {
            self.visibleWidgets = visibleWidgets
            self.widgetSizes = widgetSizes
            self.widgetPlacements = widgetPlacements
        }

        init(_ page: DashboardPage) {
            self.init(visibleWidgets: page.visibleWidgets, widgetSizes: page.widgetSizes, widgetPlacements: page.widgetPlacements)
        }

        /// What the legacy keys hold for this content (`DashboardPage.legacyProjection`).
        var legacyProjection: DashboardActivePageContent {
            let page = DashboardPage(
                name: "",
                visibleWidgets: visibleWidgets,
                widgetSizes: widgetSizes,
                widgetPlacements: widgetPlacements,
                canvasSize: .default
            ).legacyProjection
            return DashboardActivePageContent(page)
        }

        func modernized(migrated: Set<String>) -> DashboardActivePageContent {
            DashboardActivePageContent(
                visibleWidgets: LegacyPackageMapping.modernWidgets(visibleWidgets, migrated: migrated),
                widgetSizes: LegacyPackageMapping.modernDictionary(widgetSizes, migrated: migrated),
                widgetPlacements: LegacyPackageMapping.modernDictionary(widgetPlacements, migrated: migrated)
            )
        }

        /// Appends `source`'s package widgets, keeping their size and placement.
        /// Sanitization relocates a package whose cells a built-in now occupies.
        /// Packages the legacy keys carry as a built-in come from the legacy side only, so a
        /// removal or move made by an older app is not undone.
        mutating func addPackageWidgets(from source: DashboardActivePageContent) {
            for widget in source.visibleWidgets
            where widget.packageID != nil && !LegacyPackageMapping.isMapped(widget) && !visibleWidgets.contains(widget) {
                visibleWidgets.append(widget)
                widgetSizes[widget] = source.widgetSizes[widget]
                widgetPlacements[widget] = source.widgetPlacements[widget]
            }
        }
    }

    /// Chooses between the full layout (V2) and the legacy built-in-only keys.
    /// An older app version only updates the legacy keys, so when their content
    /// no longer matches V2's legacy projection, legacy wins for built-ins and
    /// pages, and V2 only contributes its package widgets.
    ///
    /// `migratedLegacyWidgets`: raw values whose package migration ran, so their legacy entries
    /// are read as the package, or removed for a retired widget (`LegacyPackageMapping`, through
    /// `PackageMigrationTable`).
    static func reconciledDashboardLayout(
        legacyPages rawLegacyPages: [DashboardPage]?,
        fullPages: [DashboardPage]?,
        legacyActivePage rawLegacyActivePage: DashboardActivePageContent,
        activePageID: UUID?,
        migratedLegacyWidgets migrated: Set<String> = []
    ) -> (pages: [DashboardPage]?, activePage: DashboardActivePageContent) {
        let legacyPages = rawLegacyPages?.map { $0.modernized(migrated: migrated) }
        let legacyActivePage = rawLegacyActivePage.modernized(migrated: migrated)
        // A full layout written before a migration ran (or by a phase 1 build) can still hold a
        // replaced or retired built-in; it is read through the table too.
        let fullPages = fullPages?.map { $0.modernized(migrated: migrated) }
        guard let fullPages else { return (legacyPages, legacyActivePage) }
        let fullActivePage = fullPages.first(where: { $0.id == activePageID }) ?? fullPages.first
        guard let legacyPages, let rawLegacyPages else {
            return (fullPages, fullActivePage.map(DashboardActivePageContent.init) ?? legacyActivePage)
        }
        let legacyMatches = fullPages.map(\.legacyProjection) == rawLegacyPages
            && fullActivePage.map { DashboardActivePageContent($0).legacyProjection } == rawLegacyActivePage
        if legacyMatches, let fullActivePage {
            return (fullPages, DashboardActivePageContent(fullActivePage))
        }

        let fullPagesByID = Dictionary(fullPages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let mergedPages = legacyPages.map { legacyPage -> DashboardPage in
            guard let fullPage = fullPagesByID[legacyPage.id] else { return legacyPage }
            var content = DashboardActivePageContent(legacyPage)
            content.addPackageWidgets(from: DashboardActivePageContent(fullPage))
            var page = legacyPage
            page.visibleWidgets = content.visibleWidgets
            page.widgetSizes = content.widgetSizes
            page.widgetPlacements = content.widgetPlacements
            return page
        }
        let legacyPageIDs = Set(legacyPages.map(\.id))
        for page in fullPages where !legacyPageIDs.contains(page.id) {
            let packages = page.visibleWidgets.filter { $0.packageID != nil }
            guard !packages.isEmpty else { continue }
            NSLog(
                "MacMaxxing: eski sürümde silinen dashboard sayfası %@ ile paket widgetları kaldırıldı: %@",
                page.id.uuidString,
                packages.map(\.storedValue).joined(separator: ", ")
            )
        }
        // The legacy top-level keys describe the page an older app had active.
        let legacyActivePageID = activePageID.flatMap { id in legacyPages.contains { $0.id == id } ? id : nil }
            ?? legacyPages.first?.id
        var activePage = legacyActivePage
        if let fullActive = fullPages.first(where: { $0.id == legacyActivePageID }) {
            activePage.addPackageWidgets(from: DashboardActivePageContent(fullActive))
        }
        return (mergedPages, activePage)
    }

    private static func scopedSizeKey(for rawValue: String) -> String {
        "\(Key.widgetPreferencePrefix)\(rawValue).size"
    }

    private static func scopedPlacementKey(for rawValue: String) -> String {
        "\(Key.widgetPreferencePrefix)\(rawValue).placement"
    }

    private static func scopedContentKey(for rawValue: String) -> String {
        "\(Key.widgetPreferencePrefix)\(rawValue).content"
    }

    private static func encodePlacement(_ placement: AppWidgetPlacement) -> String {
        "\(placement.column),\(placement.row)"
    }

    private static func decodePlacement(_ rawValue: String) -> AppWidgetPlacement? {
        let parts = rawValue.split(separator: ",")
        guard parts.count == 2,
              let column = Int(parts[0]),
              let row = Int(parts[1]) else {
            return nil
        }

        return AppWidgetPlacement(column: column, row: row)
    }
}
