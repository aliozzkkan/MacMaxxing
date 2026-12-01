import Foundation

/// Built-in widgets that became packages, and how the legacy (pre-package) settings keys
/// keep showing them to an older app version.
///
/// The legacy keys only understand `AppWidget`. After a widget moved to its package, the
/// package entry is written back to those keys as the built-in it replaced (same size,
/// placement and preferences), and a legacy built-in entry is read as the package again.
/// The pairs come from `PackageMigrationTable`. Reading legacy entries forward (built-in →
/// package, retired built-in → removed) applies only to raw values whose migration already ran
/// (`migrated`, `SettingsStore.migratedLegacyWidgets`); writing back always maps.
public enum LegacyPackageMapping {
    public static let systemHealthPackageID = WidgetPackageID(rawValue: "app.macmaxxing.system-health")

    private static let pairs: [(legacyRawValue: String, package: WidgetPackageID)] = PackageMigrationTable.entries.compactMap { entry in
        entry.packageID.map { (entry.legacyRawValue, $0) }
    }

    /// The package that replaced the built-in `legacyRawValue`, if any.
    public static func packageID(replacing legacyRawValue: String) -> WidgetPackageID? {
        pairs.first { $0.legacyRawValue == legacyRawValue }?.package
    }

    /// The legacy raw value an older app shows for `packageID`, if any.
    public static func legacyRawValue(for packageID: WidgetPackageID) -> String? {
        pairs.first { $0.package == packageID }?.legacyRawValue
    }

    /// True for a package that is written to the legacy keys as a built-in.
    public static func isMapped(_ widget: DashboardWidgetID) -> Bool {
        widget.packageID.map { legacyRawValue(for: $0) != nil } ?? false
    }

    /// The raw value as the legacy keys store it: built-ins as is, mapped packages as their
    /// built-in, every other package nil (an older app cannot show it).
    public static func legacyRawValue(_ widget: DashboardWidgetID) -> String? {
        switch widget {
        case .legacy(let rawValue): return rawValue
        case .package(let id): return legacyRawValue(for: id)
        }
    }

    /// The id a legacy built-in entry stands for: its package once its migration ran, nil for a
    /// retired built-in whose migration ran, else unchanged.
    public static func modernID(_ widget: DashboardWidgetID, migrated: Set<String>) -> DashboardWidgetID? {
        guard let rawValue = widget.legacyRawValue, migrated.contains(rawValue),
              let entry = PackageMigrationTable.entry(forLegacy: rawValue) else { return widget }
        return entry.packageID.map(DashboardWidgetID.package)
    }

    /// Re-keys a dictionary for the legacy keys. When a built-in and its package are both
    /// present, the package's value wins (it is the one the user sees).
    public static func legacyDictionary<Value>(_ dictionary: [DashboardWidgetID: Value]) -> [String: Value] {
        var result: [String: Value] = [:]
        for (widget, value) in dictionary {
            guard let legacy = legacyRawValue(widget) else { continue }
            if result[legacy] != nil, widget.packageID == nil { continue }
            result[legacy] = value
        }
        return result
    }

    /// Legacy raw values in order without duplicates.
    public static func legacyWidgets(_ widgets: [DashboardWidgetID]) -> [String] {
        var seen: Set<String> = []
        return widgets.compactMap(legacyRawValue).filter { seen.insert($0).inserted }
    }

    /// Re-keys a dictionary read from the legacy keys to the migrated ids. When a built-in and
    /// its package are both present, the package's own value wins. Retired built-ins are dropped.
    public static func modernDictionary<Value>(
        _ dictionary: [DashboardWidgetID: Value],
        migrated: Set<String>
    ) -> [DashboardWidgetID: Value] {
        var result = dictionary.filter { modernID($0.key, migrated: migrated) == $0.key }
        for (widget, value) in dictionary {
            guard let modern = modernID(widget, migrated: migrated), modern != widget, result[modern] == nil else { continue }
            result[modern] = value
        }
        return result
    }

    /// Ids read from the legacy keys, mapped to the migrated ids, in order without duplicates.
    public static func modernWidgets(_ widgets: [DashboardWidgetID], migrated: Set<String>) -> [DashboardWidgetID] {
        var seen: Set<DashboardWidgetID> = []
        return widgets.compactMap { modernID($0, migrated: migrated) }.filter { seen.insert($0).inserted }
    }
}

public extension DashboardPage {
    /// What the legacy keys hold for this page: built-ins plus mapped packages as their built-in.
    var legacyProjection: DashboardPage {
        var page = self
        page.visibleWidgets = LegacyPackageMapping.legacyWidgets(visibleWidgets).map(DashboardWidgetID.legacy)
        page.widgetSizes = Self.legacyKeyed(LegacyPackageMapping.legacyDictionary(widgetSizes))
        page.widgetPlacements = Self.legacyKeyed(LegacyPackageMapping.legacyDictionary(widgetPlacements))
        return page
    }

    /// A page read from the legacy keys with migrated built-ins replaced by their packages and
    /// retired ones removed (only raw values in `migrated`).
    func modernized(migrated: Set<String>) -> DashboardPage {
        var page = self
        page.visibleWidgets = LegacyPackageMapping.modernWidgets(visibleWidgets, migrated: migrated)
        page.widgetSizes = LegacyPackageMapping.modernDictionary(widgetSizes, migrated: migrated)
        page.widgetPlacements = LegacyPackageMapping.modernDictionary(widgetPlacements, migrated: migrated)
        return page
    }

    private static func legacyKeyed<Value>(_ dictionary: [String: Value]) -> [DashboardWidgetID: Value] {
        Dictionary(uniqueKeysWithValues: dictionary.map { (DashboardWidgetID.legacy($0.key), $0.value) })
    }
}
