import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// Launch-time migration of built-in widgets to packages, row by row from
/// `PackageMigrationTable`. Runs after `BundledWidgetPackages.installMissing` and before the
/// package host binds, and again after a settings backup was imported.
@MainActor
enum PackageMigrationRunner {
    /// Legacy raw values with a table row that are placed on any page or have preferences,
    /// minus those already migrated.
    static func pendingLegacyRawValues(
        in settings: AppSettings,
        migrated: Set<String>,
        entries: [PackageMigrationEntry] = PackageMigrationTable.entries
    ) -> Set<String> {
        let used = Set(placedWidgets(in: settings)).union(settings.widgetPreferences.keys)
        return Set(entries.filter { entry in
            guard let legacy = entry.legacyWidget else { return false }
            return used.contains(legacy)
        }.map(\.legacyRawValue)).subtracting(migrated)
    }

    /// 1. collects the pending raw values;
    /// 2. installs the package of every placed `.package` row (bundled ones were installed by
    ///    `installMissing`; the others come from `migrationDirectory`, which also replaces an older
    ///    record such as a v1 official one); a row with only preferences is re-keyed without an
    ///    install (spec §8), though an installed older record is still upgraded;
    /// 3. grants every capability and host such a placed package declares (plan decision 4);
    /// 4. applies `migratingBuiltIns` for the rows whose package is installed plus every dropped
    ///    row, and drops package settings of deleted pages;
    /// 5. fills each row's `capabilityConfig` once (plan decision 8);
    /// 6. saves, then marks only the rows that succeeded. A failed install is logged and leaves
    ///    its tile a built-in, so the next launch retries it.
    static func run(
        settings: AppSettings,
        store: SettingsStore,
        packageStore: WidgetPackageStore,
        permissions: WidgetPermissionStore,
        migrationDirectory: URL,
        capabilityConfigs: CapabilityConfigStore,
        entries: [PackageMigrationEntry] = PackageMigrationTable.entries,
        log: (String) -> Void = { NSLog("%@", $0) }
    ) async -> AppSettings {
        let pending = pendingLegacyRawValues(in: settings, migrated: store.migratedLegacyWidgets, entries: entries)
        let placed = Set(placedWidgets(in: settings))
        var succeeded: [PackageMigrationEntry] = []

        for entry in entries where pending.contains(entry.legacyRawValue) {
            guard let legacy = entry.legacyWidget else { continue }
            guard case .package(let id, let bundled) = entry.target else {
                succeeded.append(entry)
                continue
            }
            let isPlaced = placed.contains(legacy)
            do {
                let record = try await installedRecord(
                    id, bundled: bundled, required: isPlaced, packageStore: packageStore, directory: migrationDirectory
                )
                if isPlaced, let manifest = record?.envelope.manifest {
                    grantDeclaredAccess(of: manifest, in: permissions)
                }
                succeeded.append(entry)
            } catch {
                if isPlaced {
                    log("MacMaxxing: \(entry.legacyRawValue) could not migrate to \(id.rawValue), kept as built-in until next launch: \(error)")
                } else {
                    // Nothing is placed: the preferences are re-keyed anyway; only the upgrade failed.
                    log("MacMaxxing: \(id.rawValue) could not be upgraded from the migration set: \(error)")
                    succeeded.append(entry)
                }
            }
        }

        let migrated = settings.migratingBuiltIns(succeeded, log: log).droppingOrphanPackageSettings()
        for entry in succeeded {
            guard let config = entry.capabilityConfig, capabilityConfigs.config(for: config.capability) == nil,
                  let legacy = entry.legacyWidget, let preference = settings.widgetPreferences[legacy],
                  let value = entry.capabilityConfigValue(from: preference) else { continue }
            capabilityConfigs.setConfig(value, for: config.capability)
        }
        guard migrated != settings || !succeeded.isEmpty else { return settings }
        store.save(migrated)
        store.markMigrated(Set(succeeded.map(\.legacyRawValue)))
        return migrated
    }

    private static func placedWidgets(in settings: AppSettings) -> [DashboardWidgetID] {
        settings.dashboardPages.flatMap(\.visibleWidgets) + settings.visibleWidgets
    }

    /// The package's installed record after installing or upgrading it as needed. Throws when a
    /// `required` package is not installed and cannot be.
    private static func installedRecord(
        _ id: WidgetPackageID,
        bundled: Bool,
        required: Bool,
        packageStore: WidgetPackageStore,
        directory: URL
    ) async throws -> InstalledPackageRecord? {
        let current = try await packageStore.installedEnvelopes().first { $0.envelope.manifest.id == id }
        if bundled {
            // `installMissing` installs and upgrades bundled packages at launch.
            guard current != nil || !required else { throw BundledWidgetPackages.MigrationSetError.missing(id) }
            return current
        }
        guard required || current != nil else { return nil }
        return try await BundledWidgetPackages.installFromMigrationSet(id, store: packageStore, directory: directory)
    }

    /// The user already had this widget, so the package starts with everything it declares granted.
    private static func grantDeclaredAccess(of manifest: WidgetPackageV2Manifest, in permissions: WidgetPermissionStore) {
        let existing = permissions.grant(for: manifest.id)
        permissions.save(WidgetPackageGrant(
            packageID: manifest.id,
            version: manifest.version,
            capabilities: Set(manifest.capabilities.map(\.name)).union(existing?.capabilities ?? []),
            networkHosts: Set(manifest.allowedNetworkHosts).union(existing?.networkHosts ?? []),
            grantedAt: Date()
        ))
    }
}
