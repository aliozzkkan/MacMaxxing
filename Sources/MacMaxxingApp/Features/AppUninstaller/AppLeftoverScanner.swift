import Foundation
import MacMaxxingCore

/// Finds the leftovers of one app under the user's home. Pure over `LeftoverFileSystem`.
struct AppLeftoverScanner: Sendable {
    let policy: AppUninstallPolicy

    func scan(_ app: UninstallableApp) -> [LeftoverItem] {
        guard !app.bundleID.isEmpty else { return [] }
        var items: [LeftoverItem] = []
        for category in LeftoverCategory.allCases {
            let root = policy.root(of: category)
            var folders: [(path: String, byHost: Bool)] = [(root, false)]
            if category == .preferences { folders.append((root + "/ByHost", true)) }
            for folder in folders {
                for name in policy.fileSystem.contents(of: folder.path).sorted() {
                    guard LeftoverMatcher.matches(category: category, byHost: folder.byHost, name: name, app: app) else { continue }
                    let path = folder.path + "/" + name
                    // The same rules that run again right before the Trash move.
                    guard policy.validatedCategory(for: path, app: app) == category else { continue }
                    let shared = category == .groupContainers
                    let nameOnly = LeftoverMatcher.matchesOnlyByName(category: category, name: name, app: app)
                    items.append(LeftoverItem(
                        path: path, category: category, isSelectedByDefault: !shared && !nameOnly, size: nil,
                        note: shared ? L10n.tr("Aynı geliştiricinin diğer uygulamaları bu klasörü paylaşıyor olabilir.") : nil))
                }
            }
        }
        return items
    }

    /// Measures every item without blocking the caller; stops quickly when `isCancelled` turns true.
    static func measure(_ items: [LeftoverItem], fileSystem: LeftoverFileSystem,
                        isCancelled: () -> Bool) -> [LeftoverItem] {
        var result = items
        for index in result.indices {
            if isCancelled() { break }
            result[index].size = fileSystem.size(of: result[index].path, isCancelled: isCancelled)
        }
        return result
    }
}

/// Top-level cache and log folders for the second tab. Nothing outside the two roots is ever listed.
struct CacheFolderEntry: Identifiable, Equatable, Sendable {
    enum Root: String, Sendable, CaseIterable {
        case caches, logs
        var components: [String] { self == .caches ? ["Library", "Caches"] : ["Library", "Logs"] }
        var title: String { self == .caches ? L10n.tr("Önbellek") : L10n.tr("Günlükler") }
    }

    var path: String
    var root: Root
    var name: String
    var size: Int64?
    var ownerName: String?
    var ownerBundleID: String?
    var id: String { path }
}

struct CacheFolderScanner: Sendable {
    let policy: AppUninstallPolicy
    var selfBundleID: String { policy.selfBundleID }

    /// System-owned folders that are never listed, on top of everything named `com.apple.*`.
    static let deniedNames: Set<String> = ["CloudKit", "Metadata", "GeoServices", "FamilyCircle", "DiagnosticReports",
                                            "TemporaryItems", "com.apple.nsurlsessiond"]

    func rootPath(_ root: CacheFolderEntry.Root) -> String { ([policy.home] + root.components).joined(separator: "/") }

    /// `apps` resolves the owner of a folder by exact bundle id or exact app name.
    func scan(apps: [UninstallableApp]) -> [CacheFolderEntry] {
        var byID: [String: UninstallableApp] = [:]
        var byName: [String: UninstallableApp] = [:]
        for app in apps {
            byID[app.bundleID] = app
            byName[app.name] = byName[app.name] ?? app
        }
        var entries: [CacheFolderEntry] = []
        for root in CacheFolderEntry.Root.allCases {
            let rootPath = rootPath(root)
            for name in policy.fileSystem.contents(of: rootPath).sorted() {
                let path = rootPath + "/" + name
                guard validate(path: path) != nil else { continue }
                let owner = byID[name] ?? byName[name]
                entries.append(CacheFolderEntry(path: path, root: root, name: name, size: nil,
                                                ownerName: owner?.name, ownerBundleID: owner?.bundleID))
            }
        }
        return entries
    }

    /// The root a path may be removed from, or nil. Direct child folders only.
    func validate(path: String) -> CacheFolderEntry.Root? {
        guard path.hasPrefix("/"), AppUninstallPolicy.isClean(path) else { return nil }
        for root in CacheFolderEntry.Root.allCases {
            let rootPath = rootPath(root)
            guard path.hasPrefix(rootPath + "/") else { continue }
            let name = String(path.dropFirst(rootPath.count + 1))
            guard !name.contains("/"), !name.hasPrefix("."), !name.lowercased().hasPrefix("com.apple."),
                  !Self.deniedNames.contains(name), !name.hasPrefix(selfBundleID),
                  !name.hasPrefix(AppUninstallPolicy.selfBundlePrefix), name != "MacMaxxing" else { return nil }
            let fs = policy.fileSystem
            guard policy.rootIsPhysical(components: root.components) else { return nil }
            guard fs.exists(path), fs.isDirectory(path) else { return nil }
            guard fs.resolved((path as NSString).deletingLastPathComponent) == fs.resolved(rootPath) else { return nil }
            if fs.isSymlink(path), !fs.resolved(path).hasPrefix(fs.resolved(rootPath) + "/") { return nil }
            return root
        }
        return nil
    }
}
