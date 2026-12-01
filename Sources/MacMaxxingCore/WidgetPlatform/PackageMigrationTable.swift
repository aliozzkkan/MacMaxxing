import Foundation

/// How one value of an old built-in's `WidgetPreferences` becomes a package setting.
/// `preference` is the key in the old option dictionaries, `setting` the package setting key.
public enum PackageSettingMapping: Sendable, Equatable {
    case bool(preference: String, setting: String)
    case integer(preference: String, setting: String)
    case text(preference: String, setting: String)
    /// A comma/space separated app list (`ProductivityPreferences.appIDs`) → sorted JSON array.
    case appList(preference: String, setting: String)
    /// A comma separated id list whose order matters (for example the AI providers a card shows)
    /// → JSON array in the stored order.
    case orderedList(preference: String, setting: String)
    case maximumRows(setting: String)
    case density(setting: String)
    case refreshInterval(setting: String)

    /// The package setting key this mapping writes.
    public var setting: String {
        switch self {
        case .bool(_, let setting), .integer(_, let setting), .text(_, let setting), .appList(_, let setting),
             .orderedList(_, let setting), .maximumRows(let setting), .density(let setting), .refreshInterval(let setting):
            return setting
        }
    }
}

/// One built-in widget of the pre-package app: the package that replaces it (or that it is
/// dropped) and how its preferences become package settings.
public struct PackageMigrationEntry: Sendable {
    public enum Target: Sendable, Equatable {
        /// `bundled`: shipped in `BundledWidgets` (installed at launch); otherwise in `MigrationWidgets`.
        case package(WidgetPackageID, bundled: Bool)
        /// Retired: the tile, its sizes, placements and preferences are removed.
        case dropped
    }

    /// The built-in's raw value as the legacy settings keys store it (`LegacyWidgetRawValue`).
    public let legacyRawValue: String
    public let target: Target
    /// The built-in's own default preferences: what "never changed" means for the fixed fields
    /// (rows, density, refresh interval) that `settings` carry.
    public let defaultPreferences: WidgetPreferences
    /// Per-instance package settings filled from the old preferences.
    public let settings: [PackageSettingMapping]
    /// Service settings that outlive the widget (plan decision 8): filled once into
    /// `capability.<name>.config` from the old preferences.
    public let capabilityConfig: (capability: String, settings: [PackageSettingMapping])?

    public init(
        legacyRawValue: String,
        target: Target,
        defaultPreferences: WidgetPreferences = WidgetPreferences(),
        settings: [PackageSettingMapping] = [],
        capabilityConfig: (capability: String, settings: [PackageSettingMapping])? = nil
    ) {
        self.legacyRawValue = legacyRawValue
        self.target = target
        self.defaultPreferences = defaultPreferences
        self.settings = settings
        self.capabilityConfig = capabilityConfig
    }

    public var packageID: WidgetPackageID? {
        if case .package(let id, _) = target { return id }
        return nil
    }

    public var isDropped: Bool { target == .dropped }

    /// The id the legacy keys use for this entry.
    public var legacyWidget: DashboardWidgetID? {
        LegacyWidgetRawValue.all.contains(legacyRawValue) ? .legacy(legacyRawValue) : nil
    }
}

/// The 30 raw values of the former built-in `AppWidget` enum. They stay strings: the legacy
/// settings keys (read and written for downgrade, v1.2.x) store exactly these.
public enum LegacyWidgetRawValue {
    public static let all: [String] = [
        "powerCenter", "appPower", "clipboardHistory", "screenshots", "nowPlaying", "calendar",
        "reminders", "fileShelf", "videoDownloader", "mirror", "systemControls", "sonyHeadphones",
        "awakeControl", "notchHider", "teleprompter", "aiUsage", "nextMeeting", "deviceBatteries",
        "githubCenter", "internetHealth", "timeMachine", "localServers", "systemHealth", "googleHealth",
        "quickTranslate", "refreshCommand", "permissionsCommand", "widgetLibraryCommand",
        "settingsCommand", "quitCommand"
    ]
}

public extension WidgetPackageID {
    /// Official packages carry this reverse-domain prefix; every other id is a community package.
    static let officialPrefix = "app.macmaxxing."
    /// The package the tile's "paste link" menu entry and the clipboard hand-off address.
    static let videoDownloader = WidgetPackageID(rawValue: "app.macmaxxing.video-downloader")
}

/// Every built-in widget that became a package or was retired. Widget tasks add their rows here;
/// `LegacyPackageMapping` derives its built-in ↔ package pairs from it.
public enum PackageMigrationTable {
    /// Keep Awake preferences → package setting / capability config keys (same names both ways).
    private static let awakeSettings: [PackageSettingMapping] = [
        .bool(preference: "allowsDisplaySleep", setting: "allowsDisplaySleep"),
        .bool(preference: "keepsAwakeWithLidClosed", setting: "keepsAwakeWithLidClosed"),
        .bool(preference: "lowBatteryProtection", setting: "lowBatteryProtection"),
        .bool(preference: "notificationsEnabled", setting: "notificationsEnabled"),
        .integer(preference: "lowBatteryThreshold", setting: "lowBatteryThreshold"),
        .bool(preference: ProductivityPreferences.awakePower, setting: "automaticAwakePower"),
        .bool(preference: ProductivityPreferences.awakeDisplay, setting: "automaticAwakeDisplay"),
        .appList(preference: ProductivityPreferences.awakeApps, setting: "automaticAwakeApps")
    ]

    /// The seven bundled packages of the first-launch home page, in the cells and sizes the
    /// first-launch profile gives them.
    public static let firstLaunchHomeLayout: [(id: WidgetPackageID, size: AppWidgetSize, placement: AppWidgetPlacement)] = [
        (WidgetPackageID(rawValue: "app.macmaxxing.keep-awake"), .twoByThree, AppWidgetPlacement(column: 0, row: 0)),
        (WidgetPackageID(rawValue: "app.macmaxxing.current-power"), .twoByThree, AppWidgetPlacement(column: 6, row: 0)),
        (WidgetPackageID(rawValue: "app.macmaxxing.system-health"), .twoByThree, AppWidgetPlacement(column: 8, row: 0)),
        (WidgetPackageID(rawValue: "app.macmaxxing.file-shelf"), .twoByThree, AppWidgetPlacement(column: 12, row: 0)),
        (WidgetPackageID(rawValue: "app.macmaxxing.clipboard-history"), .threeByOne, AppWidgetPlacement(column: 2, row: 0)),
        (WidgetPackageID(rawValue: "app.macmaxxing.screenshot-shelf"), .threeByOne, AppWidgetPlacement(column: 2, row: 1))
    ]

    public static let entries: [PackageMigrationEntry] = [
        PackageMigrationEntry(
            legacyRawValue: "systemHealth",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.system-health"), bundled: true),
            defaultPreferences: WidgetPreferences(refreshIntervalSeconds: 5, maximumRows: 8, density: .detailed),
            settings: [
                .bool(preference: ProductivityPreferences.systemHealthAlerts, setting: "alerts"),
                .bool(preference: "showCPU", setting: "showCPU"),
                .bool(preference: "showMemory", setting: "showMemory"),
                .bool(preference: "showGPU", setting: "showGPU"),
                .bool(preference: "showDisk", setting: "showDisk"),
                .bool(preference: "showNetwork", setting: "showNetwork"),
                .bool(preference: "showThermal", setting: "showThermal"),
                .bool(preference: "showUptime", setting: "showUptime"),
                .refreshInterval(setting: "refreshIntervalSeconds")
            ]
        ),
        PackageMigrationEntry(legacyRawValue: "notchHider", target: .dropped),
        PackageMigrationEntry(legacyRawValue: "googleHealth", target: .dropped),
        PackageMigrationEntry(legacyRawValue: "quickTranslate", target: .dropped),
        // Task 5: command widgets.
        PackageMigrationEntry(legacyRawValue: "refreshCommand", target: .package(WidgetPackageID(rawValue: "app.macmaxxing.refresh"), bundled: false)),
        PackageMigrationEntry(legacyRawValue: "permissionsCommand", target: .package(WidgetPackageID(rawValue: "app.macmaxxing.permissions"), bundled: false)),
        PackageMigrationEntry(legacyRawValue: "widgetLibraryCommand", target: .package(WidgetPackageID(rawValue: "app.macmaxxing.widget-library"), bundled: false)),
        PackageMigrationEntry(legacyRawValue: "settingsCommand", target: .package(WidgetPackageID(rawValue: "app.macmaxxing.settings"), bundled: false)),
        PackageMigrationEntry(legacyRawValue: "quitCommand", target: .package(WidgetPackageID(rawValue: "app.macmaxxing.quit"), bundled: false)),
        // Task 6: power family.
        PackageMigrationEntry(
            legacyRawValue: "powerCenter",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.current-power"), bundled: true),
            settings: [.density(setting: "density"), .refreshInterval(setting: "refreshIntervalSeconds")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "appPower",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.app-power"), bundled: false),
            settings: [.maximumRows(setting: "maximumRows"), .density(setting: "density")]
        ),
        // Task 7: Keep Awake and system controls. The Keep Awake options also live in the
        // `system.awake` capability config (they outlive the widget); the instance settings mirror them.
        PackageMigrationEntry(
            legacyRawValue: "awakeControl",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.keep-awake"), bundled: true),
            settings: awakeSettings,
            capabilityConfig: (capability: "system.awake", settings: awakeSettings)
        ),
        PackageMigrationEntry(
            legacyRawValue: "systemControls",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.system-controls"), bundled: false)
        ),
        // Task 13: Camera and Teleprompter (the windows stay in the host).
        PackageMigrationEntry(
            legacyRawValue: "mirror",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.camera"), bundled: false)
        ),
        PackageMigrationEntry(
            legacyRawValue: "teleprompter",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.teleprompter"), bundled: false)
        ),
        // Task 14: Video Downloader.
        PackageMigrationEntry(
            legacyRawValue: "videoDownloader",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.video-downloader"), bundled: false),
            defaultPreferences: WidgetPreferences(maximumRows: 5),
            settings: [
                .text(preference: "videoFormat", setting: "videoFormat"),
                .integer(preference: "maximumVideoHeight", setting: "maximumVideoHeight"),
                .maximumRows(setting: "maximumRows")
            ]
        ),
        // Task 15: Sony Headphones. The fileShelf → secure-shelf row follows after the merge.
        PackageMigrationEntry(
            legacyRawValue: "sonyHeadphones",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.sony-headphones"), bundled: false)
        ),
        // Task 8: Clipboard History and Screenshot Shelf (bundled).
        PackageMigrationEntry(
            legacyRawValue: "clipboardHistory",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.clipboard-history"), bundled: true),
            defaultPreferences: WidgetPreferences(refreshIntervalSeconds: 2, maximumRows: 20),
            settings: [
                .bool(preference: "showSearch", setting: "showSearch"),
                .maximumRows(setting: "maximumRows"),
                .refreshInterval(setting: "refreshIntervalSeconds"),
                .bool(preference: "captureText", setting: "captureText"),
                .bool(preference: "captureFiles", setting: "captureFiles"),
                .bool(preference: "captureImages", setting: "captureImages"),
                .bool(preference: "ignoreConcealed", setting: "ignoreConcealed"),
                .integer(preference: ProductivityPreferences.clipboardRetention, setting: "clipboardRetentionHours"),
                .integer(preference: ProductivityPreferences.clipboardAutoClearMinutes, setting: "clipboardAutoClearMinutes"),
                .appList(preference: ProductivityPreferences.ignoredClipboardApps, setting: "ignoredClipboardApps")
            ],
            capabilityConfig: (capability: "clipboard.history", settings: [
                .bool(preference: "captureText", setting: "captureText"),
                .bool(preference: "captureFiles", setting: "captureFiles"),
                .bool(preference: "captureImages", setting: "captureImages"),
                .bool(preference: "ignoreConcealed", setting: "ignoreConcealed"),
                .integer(preference: ProductivityPreferences.clipboardRetention, setting: "retentionHours"),
                .integer(preference: ProductivityPreferences.clipboardAutoClearMinutes, setting: "autoClearMinutes"),
                .appList(preference: ProductivityPreferences.ignoredClipboardApps, setting: "ignoredApps"),
                .maximumRows(setting: "capacity")
            ])
        ),
        PackageMigrationEntry(
            legacyRawValue: "screenshots",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.screenshot-shelf"), bundled: true),
            settings: [.maximumRows(setting: "maximumRows")]
        ),
        // Task 9: Media (bundled, up to 8x4).
        PackageMigrationEntry(
            legacyRawValue: "nowPlaying",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.media"), bundled: true),
            settings: [.density(setting: "density")]
        ),
        // Plan decision 3: every placed File Shelf tile becomes Secure Shelf at the same page/cell/size.
        PackageMigrationEntry(
            legacyRawValue: "fileShelf",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.secure-shelf"), bundled: false)
        ),
        // Planning family (Task 11).
        PackageMigrationEntry(
            legacyRawValue: "calendar",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.calendar"), bundled: false),
            settings: [.maximumRows(setting: "maximumRows"), .refreshInterval(setting: "refreshIntervalSeconds")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "reminders",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.reminders"), bundled: false),
            settings: [.maximumRows(setting: "maximumRows"), .refreshInterval(setting: "refreshIntervalSeconds")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "nextMeeting",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.next-meeting"), bundled: false),
            defaultPreferences: WidgetPreferences(refreshIntervalSeconds: 30, maximumRows: 5),
            settings: [
                .bool(preference: "showEnded", setting: "showEnded"),
                .bool(preference: "showMeetingService", setting: "showMeetingService"),
                .bool(preference: "oneClickJoin", setting: "oneClickJoin"),
                .integer(preference: "lookAheadHours", setting: "lookAheadHours"),
                .integer(preference: "joinEarlyMinutes", setting: "joinEarlyMinutes"),
                .maximumRows(setting: "maximumRows"),
                .refreshInterval(setting: "refreshIntervalSeconds")
            ]
        ),
        // Official status family (Task 12): the v1 official ids are reused (plan decision 1).
        PackageMigrationEntry(
            legacyRawValue: "deviceBatteries",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.device-batteries"), bundled: false),
            settings: [.refreshInterval(setting: "refreshIntervalSeconds")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "timeMachine",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.time-machine"), bundled: false),
            settings: [.refreshInterval(setting: "refreshIntervalSeconds")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "localServers",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.local-servers"), bundled: false),
            defaultPreferences: WidgetPreferences(refreshIntervalSeconds: 10, maximumRows: 8, density: .detailed),
            settings: [
                .maximumRows(setting: "maximumRows"),
                .density(setting: "density"),
                .refreshInterval(setting: "refreshIntervalSeconds")
            ]
        ),
        PackageMigrationEntry(
            legacyRawValue: "internetHealth",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.internet-health"), bundled: false),
            settings: [.refreshInterval(setting: "refreshIntervalSeconds")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "githubCenter",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.github-center"), bundled: false),
            settings: [.refreshInterval(setting: "refreshIntervalSeconds")]
        ),
        PackageMigrationEntry(
            legacyRawValue: "aiUsage",
            target: .package(WidgetPackageID(rawValue: "app.macmaxxing.ai-usage"), bundled: false),
            defaultPreferences: WidgetPreferences(maximumRows: 4),
            settings: [.orderedList(preference: "selectedProviders", setting: "providers")]
        )
    ]

    /// Text preferences whose value may leave the machine in a settings backup. Any other
    /// text preference is free text (scripts, server settings, ...) and stays out of exports.
    public static let exportableTextPreferenceKeys: Set<String> = [
        WidgetAppearancePreferences.surfaceColorKey, WidgetAppearancePreferences.actionColorKey,
        WidgetResizePreferences.sizeSelectorStyleKey, "videoFormat",
        ProductivityPreferences.awakeApps, ProductivityPreferences.ignoredClipboardApps
    ]

    /// Package setting keys that `.text` / `.appList` mappings fill from a text preference that is
    /// not exportable; a backup drops these values from `packageWidgetSettings`.
    public static func nonExportableSettingKeys(in entries: [PackageMigrationEntry] = entries) -> Set<String> {
        var keys: Set<String> = []
        for entry in entries {
            let mappings = entry.settings + (entry.capabilityConfig?.settings ?? [])
            for mapping in mappings {
                switch mapping {
                case .text(let preference, let setting), .appList(let preference, let setting):
                    if !exportableTextPreferenceKeys.contains(preference) { keys.insert(setting) }
                default: break
                }
            }
        }
        return keys
    }

    public static func entry(forLegacy rawValue: String) -> PackageMigrationEntry? {
        entries.first { $0.legacyRawValue == rawValue }
    }

    public static func entry(forPackage id: WidgetPackageID) -> PackageMigrationEntry? {
        entries.first { $0.packageID == id }
    }
}
