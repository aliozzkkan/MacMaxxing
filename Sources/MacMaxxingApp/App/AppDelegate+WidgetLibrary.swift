import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func showWidgetLibrary(targetSlot: DashboardLayoutSlot? = nil) {
        widgetLibraryWindowController.show(
            settings: currentSettingsForEditing(),
            packages: libraryPackageItems,
            consentGate: packageConsentGate,
            onVisibilityChanged: { [weak self] widget, isVisible in
                self?.setWidget(widget, isVisible: isVisible)
            },
            onWidgetAdded: { [weak self] widget, size in
                self?.addLibraryWidget(widget, size: size) ?? false
            },
            targetSlot: targetSlot,
            onWidgetSelected: { [weak self] widget, slot in
                self?.addLibraryWidget(widget, size: slot.size, slot: slot) ?? false
            },
            catalogActions: widgetLibraryCatalogActions,
            fileInstaller: widgetFileInstaller,
            catalogState: libraryCatalogState,
            developerModeEnabled: WidgetMarketplacePreferences().developerModeEnabled,
            onOpenDeveloper: { [weak self] in
                self?.widgetDeveloperWindowController.show()
            },
            onPackagesChanged: { [weak self] in
                await self?.reloadPackageRecords()
            }
        )
        Task { [weak self] in await self?.refreshLibraryCatalog() }
    }

    /// Adds a library widget; a migration-set package is installed from the app first.
    func addLibraryWidget(_ widget: DashboardWidgetID, size: AppWidgetSize, slot: DashboardLayoutSlot? = nil) -> Bool {
        let place: @MainActor () -> Bool = { [weak self] in
            guard let self else { return false }
            if let slot { return self.setWidget(widget, in: slot) }
            return self.setWidget(widget, isVisible: true, insertionSize: size)
        }
        guard let id = widget.packageID,
              !packageRecords.contains(where: { $0.envelope.manifest.id == id }),
              migrationSetEnvelopes.contains(where: { $0.manifest.id == id }),
              let directory = BundledWidgetPackages.migrationDirectory else {
            return place()
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                try await BundledWidgetPackages.installFromMigrationSet(id, store: widgetPackageStore, directory: directory)
                await reloadPackageRecords()
                _ = place()
            } catch {
                logStore.record("Widget paketi kurulamadı: \(id.rawValue) \(error.localizedDescription)")
            }
        }
        return true
    }

    func refreshLibraryCatalog() async {
        libraryCatalogSnapshot = await widgetCatalogClient.snapshot()
        pushLibraryUpdate()
    }

    var libraryCatalogState: WidgetLibraryCatalogState {
        WidgetLibraryCatalogState(snapshot: libraryCatalogSnapshot)
    }

    func pushLibraryUpdate() {
        widgetLibraryWindowController.update(
            settings: currentSettingsForEditing(),
            packages: libraryPackageItems,
            catalogState: libraryCatalogState
        )
    }

    /// Empty until capability registration finished, so no package is placed before the
    /// consent gate knows which capabilities need a grant.
    var libraryPackageItems: [WidgetLibraryPackageItem] {
        guard packageConsentGate.isReady else { return [] }
        return WidgetLibraryPackageItem.items(
            from: packageRecords,
            migrationSet: migrationSetEnvelopes,
            catalog: libraryCatalogSnapshot,
            offers: widgetUpdateService.offers,
            revocation: { [widgetRevocationGate] id, version in widgetRevocationGate.revocation(for: id, version: version) }
        )
    }

    /// Ana sekmedeki paket widgetları için sahte bir sayfa: çalıştırıcı bu örnekleri de çalıştırır.
    func homeHostPages() -> [DashboardPage] {
        let widgets = IslandModel.shared.homeLayout.packageIDs.map { DashboardWidgetID.package($0) }
        guard !widgets.isEmpty else { return [] }
        return [DashboardPage(
            id: IslandHomeLayout.hostPageID,
            name: L10n.tr("Ana ekran"),
            visibleWidgets: widgets,
            widgetSizes: [:],
            widgetPlacements: [:],
            canvasSize: settings.canvasSize
        )]
    }

    func sanitizedForInstalledPackages(_ settings: AppSettings) -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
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
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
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
            packages: packagePresentations
        )
    }

    /// False when an added widget found no free cell (nothing changed).
    @discardableResult
    func setWidget(
        _ widget: DashboardWidgetID,
        isVisible: Bool,
        insertionSize: AppWidgetSize? = nil
    ) -> Bool {
        guard let updatedSettings = DashboardWidgetVisibilityEdit.apply(
            to: settings,
            widget: widget,
            isVisible: isVisible,
            insertionSize: insertionSize,
            packages: packagePresentations,
            origin: { [packageRecords] id in packageRecords.first { $0.envelope.manifest.id == id }?.origin }
        ) else {
            return false
        }
        apply(settings: updatedSettings)
        return true
    }

    func setWidget(_ widget: DashboardWidgetID, size: AppWidgetSize) {
        guard WidgetCatalog.isDashboardCanvasWidget(widget) else {
            return
        }
        guard WidgetCatalog.allowedSizes(for: widget, canvasSize: settings.canvasSize, packages: packagePresentations)
            .contains(size) else {
            return
        }

        var widgetSizes = settings.widgetSizes
        widgetSizes[widget] = size
        let updatedSettings = AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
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
            widgetSizes: widgetSizes,
            widgetPlacements: settings.widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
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
            preferredWidget: widget,
            packages: packagePresentations
        )
        apply(settings: updatedSettings)
    }

    /// Puts `widget` into a locked template's slot, replacing whatever stands there.
    /// False when the template or slot is gone or the widget has no matching size (nothing changed).
    @discardableResult
    func setWidget(_ widget: DashboardWidgetID, in slot: DashboardLayoutSlot) -> Bool {
        guard let template = DashboardLayoutTemplateCatalog.template(id: settings.dashboardTemplateID),
              template.slots.contains(slot),
              WidgetCatalog.allowedSizes(for: widget, packages: packagePresentations).contains(slot.size) else {
            return false
        }

        var visibleWidgets = settings.visibleWidgets
        var widgetSizes = settings.widgetSizes
        var widgetPlacements = settings.widgetPlacements

        if let replacedWidget = visibleWidgets.first(where: {
            $0 != widget && widgetPlacements[$0] == slot.placement
        }) {
            visibleWidgets.removeAll { $0 == replacedWidget }
            widgetPlacements.removeValue(forKey: replacedWidget)
        }
        if !visibleWidgets.contains(widget) {
            visibleWidgets.append(widget)
        }
        widgetSizes[widget] = slot.size
        widgetPlacements[widget] = slot.placement

        let updatedSettings = AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: template.id,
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
            preferredWidget: widget,
            packages: packagePresentations
        )
        apply(settings: updatedSettings)
        return true
    }

    func setWidget(_ widget: DashboardWidgetID, placements: [DashboardWidgetID: AppWidgetPlacement]) {
        let updatedSettings = AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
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
            widgetPlacements: placements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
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
            preferredWidget: widget,
            packages: packagePresentations
        )
        apply(settings: updatedSettings)
    }
}
