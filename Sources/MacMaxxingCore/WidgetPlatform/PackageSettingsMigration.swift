import Foundation

// MARK: - Preference ↔ package setting values

public extension PackageSettingMapping {
    /// The package setting value `preference` carries, or nil when the user never set it, so the
    /// package's own default applies. Row count and density count as set only when they differ
    /// from the built-in's defaults; the refresh interval is always carried (phase 1 behaviour).
    func value(from preference: WidgetPreferences, defaults: WidgetPreferences) -> JSONValue? {
        switch self {
        case .bool(let key, _):
            return preference.booleanOptions[key].map(JSONValue.bool)
        case .integer(let key, _):
            return preference.integerOptions[key].map { .number(Double($0)) }
        case .text(let key, _):
            return preference.textOptions[key].map(JSONValue.string)
        case .appList(let key, _):
            return preference.textOptions[key].map { .array(ProductivityPreferences.appIDs($0).sorted().map(JSONValue.string)) }
        case .orderedList(let key, _):
            return preference.textOptions[key].map { .array(Self.orderedIDs($0).map(JSONValue.string)) }
        case .maximumRows:
            return preference.maximumRows == defaults.maximumRows ? nil : .number(Double(preference.maximumRows))
        case .density:
            return preference.density == defaults.density ? nil : .string(preference.density.rawValue)
        case .refreshInterval:
            return .number(Double(preference.refreshIntervalSeconds))
        }
    }

    /// Writes a package setting back into the preference it came from; nil (package default)
    /// clears an option and restores the built-in default of a fixed field.
    func write(_ value: JSONValue?, into preference: inout WidgetPreferences, defaults: WidgetPreferences) {
        switch self {
        case .bool(let key, _):
            guard case .bool(let flag)? = value else { preference.booleanOptions[key] = nil; return }
            preference.booleanOptions[key] = flag
        case .integer(let key, _):
            preference.integerOptions[key] = value?.doubleValue.flatMap(Self.integer)
        case .text(let key, _):
            preference.textOptions[key] = value?.stringValue
        case .appList(let key, _):
            guard case .array(let items)? = value else { preference.textOptions[key] = nil; return }
            preference.textOptions[key] = items.compactMap(\.stringValue).joined(separator: ",")
        case .orderedList(let key, _):
            guard case .array(let items)? = value else { preference.textOptions[key] = nil; return }
            preference.textOptions[key] = items.compactMap(\.stringValue).joined(separator: ",")
        case .maximumRows:
            preference.maximumRows = value?.doubleValue.flatMap(Self.integer).map { min(max($0, 1), 100) } ?? defaults.maximumRows
        case .density:
            preference.density = value?.stringValue.flatMap(WidgetDisplayDensity.init(rawValue:)) ?? defaults.density
        case .refreshInterval:
            preference.refreshIntervalSeconds = value?.doubleValue.flatMap(Self.integer).map { min(max($0, 2), 3_600) }
                ?? defaults.refreshIntervalSeconds
        }
    }

    /// Ids in their stored order, without repeats.
    private static func orderedIDs(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func integer(_ value: Double) -> Int? {
        value.isFinite && value == value.rounded() && abs(value) <= 1_000_000_000 ? Int(value) : nil
    }
}

public extension PackageMigrationEntry {
    /// The package settings an old built-in's preferences carry.
    func packageSettings(from preference: WidgetPreferences) -> [String: JSONValue] {
        Self.values(settings, from: preference, defaults: defaultPreferences)
    }

    /// The capability config the old preferences carry, or nil when the entry has none.
    func capabilityConfigValue(from preference: WidgetPreferences) -> JSONValue? {
        guard let config = capabilityConfig else { return nil }
        return .object(Self.values(config.settings, from: preference, defaults: defaultPreferences))
    }

    /// `preference` updated with an instance's package settings for every mapped key.
    func preference(_ preference: WidgetPreferences, writingBack values: [String: JSONValue]) -> WidgetPreferences {
        var result = preference
        for mapping in settings { mapping.write(values[mapping.setting], into: &result, defaults: defaultPreferences) }
        return result
    }

    private static func values(
        _ mappings: [PackageSettingMapping],
        from preference: WidgetPreferences,
        defaults: WidgetPreferences
    ) -> [String: JSONValue] {
        var result: [String: JSONValue] = [:]
        for mapping in mappings {
            if let value = mapping.value(from: preference, defaults: defaults) { result[mapping.setting] = value }
        }
        return result
    }
}

// MARK: - Settings migration

public extension AppSettings {
    /// Applies `entries` to every page and the active-page mirror:
    /// - a `.package` entry replaces its built-in with the package, keeping size and placement,
    ///   re-keys its preferences to the package id (also when it is on no page) and fills each
    ///   placed instance's package settings from them (values already stored for the instance win);
    /// - a `.dropped` entry removes the tile, its size, placement and preferences, logging
    ///   `"MacMaxxing: dropped retired widget <raw> from page <id>"` for every page it was on.
    /// Running it again changes nothing.
    func migratingBuiltIns(_ entries: [PackageMigrationEntry], log: (String) -> Void) -> AppSettings {
        var pages = dashboardPages
        var visible = visibleWidgets
        var sizes = widgetSizes
        var placements = widgetPlacements
        var preferences = widgetPreferences
        var settings = packageWidgetSettings

        for entry in entries {
            guard let builtIn = entry.legacyWidget else { continue }
            switch entry.target {
            case .package(let id, _):
                let package = DashboardWidgetID.package(id)
                if let preference = preferences[builtIn] {
                    let copied = entry.packageSettings(from: preference)
                    for page in pages where page.visibleWidgets.contains(builtIn) {
                        let key = WidgetInstanceID(pageID: page.id, widget: package).storageKey
                        // Values already stored for the package instance are newer; they win.
                        settings[key] = copied.merging(settings[key] ?? [:]) { _, stored in stored }
                    }
                }
                pages = pages.map { page in
                    var page = page
                    page.visibleWidgets = Self.replacing(builtIn, with: package, in: page.visibleWidgets)
                    page.widgetSizes = Self.rekeying(builtIn, to: package, in: page.widgetSizes)
                    page.widgetPlacements = Self.rekeying(builtIn, to: package, in: page.widgetPlacements)
                    return page
                }
                visible = Self.replacing(builtIn, with: package, in: visible)
                sizes = Self.rekeying(builtIn, to: package, in: sizes)
                placements = Self.rekeying(builtIn, to: package, in: placements)
                preferences = Self.rekeying(builtIn, to: package, in: preferences)
            case .dropped:
                pages = pages.map { page in
                    guard page.visibleWidgets.contains(builtIn) || page.widgetSizes[builtIn] != nil
                        || page.widgetPlacements[builtIn] != nil else { return page }
                    if page.visibleWidgets.contains(builtIn) {
                        log("MacMaxxing: dropped retired widget \(entry.legacyRawValue) from page \(page.id.uuidString)")
                    }
                    var page = page
                    page.visibleWidgets.removeAll { $0 == builtIn }
                    page.widgetSizes[builtIn] = nil
                    page.widgetPlacements[builtIn] = nil
                    return page
                }
                visible.removeAll { $0 == builtIn }
                sizes[builtIn] = nil
                placements[builtIn] = nil
                preferences[builtIn] = nil
            }
        }

        return replacingLayout(
            visibleWidgets: visible,
            widgetSizes: sizes,
            widgetPlacements: placements,
            widgetPreferences: preferences,
            packageWidgetSettings: settings,
            dashboardPages: pages
        )
    }

    /// Keeps the package's old preferences (`widgetPreferences[.package(id)]`) equal to its
    /// last-saved instance settings, then starts a package instance newly placed in this change
    /// (re-added from the library, moved to another page, restored from a backup) and without
    /// settings of its own from them. So seeding uses the old built-in's preferences only while
    /// nothing newer was saved for the package (or an older app edited them since), an opt-in
    /// such as alerts is not silently reset, and a value the user changed later is not undone.
    /// Instances already placed in `previous` are left alone ("Varsayılana dön" sticks).
    func seedingNewMigratedPackageInstances(previous: AppSettings) -> AppSettings {
        var preferences = widgetPreferences
        var settings = packageWidgetSettings
        var placedBefore: Set<WidgetInstanceID> = []
        for page in previous.dashboardPages {
            for widget in page.visibleWidgets { placedBefore.insert(WidgetInstanceID(pageID: page.id, widget: widget)) }
        }

        for page in dashboardPages {
            for widget in page.visibleWidgets {
                guard let id = widget.packageID, let entry = PackageMigrationTable.entry(forPackage: id) else { continue }
                let key = WidgetInstanceID(pageID: page.id, widget: widget).storageKey
                guard placedBefore.contains(WidgetInstanceID(pageID: page.id, widget: widget)),
                      previous.packageWidgetSettings[key] != settings[key],
                      let preference = preferences[widget] else { continue }
                preferences[widget] = entry.preference(preference, writingBack: settings[key] ?? [:])
            }
        }
        for page in dashboardPages {
            for widget in page.visibleWidgets {
                guard let id = widget.packageID, let entry = PackageMigrationTable.entry(forPackage: id) else { continue }
                let instance = WidgetInstanceID(pageID: page.id, widget: widget)
                guard !placedBefore.contains(instance), settings[instance.storageKey] == nil,
                      let preference = preferences[widget] else { continue }
                settings[instance.storageKey] = entry.packageSettings(from: preference)
            }
        }

        guard preferences != widgetPreferences || settings != packageWidgetSettings else { return self }
        return replacingLayout(
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: preferences,
            packageWidgetSettings: settings,
            dashboardPages: dashboardPages
        )
    }

    /// Drops package settings of instances whose page no longer exists.
    func droppingOrphanPackageSettings() -> AppSettings {
        let pageIDs = Set(dashboardPages.map(\.id.uuidString))
        let kept = packageWidgetSettings.filter { key, _ in
            guard let separator = key.firstIndex(of: "|") else { return true }
            return pageIDs.contains(String(key[..<separator]))
        }
        return kept.count == packageWidgetSettings.count ? self : replacingPackageState(packageWidgetSettings: kept)
    }

    private static func replacing(_ old: DashboardWidgetID, with new: DashboardWidgetID, in widgets: [DashboardWidgetID]) -> [DashboardWidgetID] {
        var seen: Set<DashboardWidgetID> = []
        return widgets.map { $0 == old ? new : $0 }.filter { seen.insert($0).inserted }
    }

    private static func rekeying<Value>(
        _ old: DashboardWidgetID,
        to new: DashboardWidgetID,
        in dictionary: [DashboardWidgetID: Value]
    ) -> [DashboardWidgetID: Value] {
        var result = dictionary
        if let value = result.removeValue(forKey: old), result[new] == nil {
            result[new] = value
        }
        return result
    }

    private func replacingLayout(
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        widgetPlacements: [DashboardWidgetID: AppWidgetPlacement],
        widgetPreferences: [DashboardWidgetID: WidgetPreferences],
        packageWidgetSettings: [String: [String: JSONValue]],
        dashboardPages: [DashboardPage]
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
