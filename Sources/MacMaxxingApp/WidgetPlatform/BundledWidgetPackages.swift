import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// Packages shipped inside the app (`Contents/Resources/BundledWidgets/*.mxwidget`).
/// Installed offline on first launch; never reinstalled after the user removed them and never
/// replace an installed version that is equal or newer. A package that is placed on a page
/// (`placedPackages`) is never treated as removed, whatever `removedByUser` still says.
///
/// `Contents/Resources/MigrationWidgets/<id>.mxwidget` holds the migration set (plan decision 2):
/// installed only when the launch migration finds the widget on a page, or when the user adds it
/// from the library.
enum BundledWidgetPackages {
    static var defaultDirectory: URL? {
        Bundle.main.url(forResource: "BundledWidgets", withExtension: nil)
    }

    static var migrationDirectory: URL? {
        Bundle.main.url(forResource: "MigrationWidgets", withExtension: nil)
    }

    enum MigrationSetError: Error, Equatable {
        case missing(WidgetPackageID)
        case identifierMismatch(WidgetPackageID)
    }

    /// The readable packages of the migration set, sorted by id.
    static func migrationSet(directory: URL) -> [WidgetPackageEnvelope] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return files
            .filter { $0.pathExtension == "mxwidget" }
            .compactMap { try? WidgetPackageDocument.decode(BoundedFileReader.read($0, maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes)) }
            .map { $0.upgradedEnvelope() }
            .sorted { $0.manifest.id.rawValue < $1.manifest.id.rawValue }
    }

    /// Installs `id` from the migration set (`<directory>/<id>.mxwidget`) unless an equal or newer
    /// version is installed; an older record (a v1 official one included) is replaced.
    @discardableResult
    static func installFromMigrationSet(
        _ id: WidgetPackageID,
        store: WidgetPackageStore,
        directory: URL
    ) async throws -> InstalledPackageRecord {
        let file = directory.appendingPathComponent(id.rawValue).appendingPathExtension("mxwidget")
        guard FileManager.default.fileExists(atPath: file.path) else { throw MigrationSetError.missing(id) }
        let data = try BoundedFileReader.read(file, maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes)
        let manifest = try WidgetPackageDocument.decode(data).upgradedEnvelope().manifest
        guard manifest.id == id else { throw MigrationSetError.identifierMismatch(id) }
        if let current = try await store.installedEnvelopes().first(where: { $0.envelope.manifest.id == id }),
           !VersionComparator.is(manifest.version, newerThan: current.envelope.manifest.version) {
            return current
        }
        return try await store.installEnvelope(data: data, origin: .bundled, expectedSHA256: nil)
    }

    /// Returns the ids that were installed or updated.
    @discardableResult
    static func installMissing(
        store: WidgetPackageStore,
        removedByUser: Set<WidgetPackageID>,
        placedPackages: Set<WidgetPackageID> = [],
        directory: URL,
        upgradeOnly: Bool = false,
        approvingFirstInstallsIn grants: WidgetPermissionStore? = nil
    ) async -> [WidgetPackageID] {
        let files = ((try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? [])
        .filter { $0.pathExtension == "mxwidget" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        let records: [InstalledPackageRecord]
        do {
            records = try await store.installedEnvelopes()
        } catch {
            NSLog("MacMaxxing: bundled widget install skipped, could not read installed packages: \(error)")
            return []
        }
        let installed = Dictionary(
            records.map { ($0.envelope.manifest.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let removed = removedByUser.subtracting(placedPackages)
        var result: [WidgetPackageID] = []
        for file in files {
            guard let data = try? BoundedFileReader.read(file, maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes),
                  let document = try? WidgetPackageDocument.decode(data) else { continue }
            let manifest = document.upgradedEnvelope().manifest
            guard !removed.contains(manifest.id) else { continue }
            // The migration set only refreshes packages that are already installed.
            if upgradeOnly && installed[manifest.id] == nil { continue }
            if let current = installed[manifest.id] {
                if !VersionComparator.is(manifest.version, newerThan: current.envelope.manifest.version) { continue }
                // A user rollback sticks until the bundled version is newer than the one rolled back from.
                if let rolledBack = current.rolledBackFrom,
                   !VersionComparator.is(manifest.version, newerThan: rolledBack) { continue }
            }
            do {
                try await store.installEnvelope(data: data, origin: .bundled, expectedSHA256: nil)
                result.append(manifest.id)
                // Packages shipped inside the app come approved on their first install: the user
                // installed the app that carries them. Updates still ask for anything new.
                if let grants, installed[manifest.id] == nil, grants.grant(for: manifest.id) == nil {
                    grants.save(WidgetPackageGrant(
                        packageID: manifest.id,
                        version: manifest.version,
                        capabilities: Set(manifest.capabilities.map(\.name)),
                        networkHosts: Set(manifest.allowedNetworkHosts),
                        grantedAt: Date()
                    ))
                }
            } catch {
                NSLog("MacMaxxing: bundled widget \(manifest.id.rawValue) could not be installed: \(error)")
            }
        }
        return result
    }
}
