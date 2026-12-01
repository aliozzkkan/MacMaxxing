import Foundation
import MacMaxxingCore

/// An application bundle the uninstaller may act on.
struct UninstallableApp: Equatable, Identifiable, Sendable {
    var path: String
    var bundleID: String
    var name: String
    var teamID: String?
    var id: String { path }
}

/// Where a leftover lives. Each case is one allow-listed root under the user's home.
enum LeftoverCategory: String, CaseIterable, Sendable {
    case applicationSupport, caches, preferences, logs, savedState, containers
    case applicationScripts, httpStorages, webKit, cookies, launchAgents, groupContainers

    /// Root folder relative to the home directory.
    var rootComponents: [String] {
        switch self {
        case .applicationSupport: return ["Library", "Application Support"]
        case .caches: return ["Library", "Caches"]
        case .preferences: return ["Library", "Preferences"]
        case .logs: return ["Library", "Logs"]
        case .savedState: return ["Library", "Saved Application State"]
        case .containers: return ["Library", "Containers"]
        case .applicationScripts: return ["Library", "Application Scripts"]
        case .httpStorages: return ["Library", "HTTPStorages"]
        case .webKit: return ["Library", "WebKit"]
        case .cookies: return ["Library", "Cookies"]
        case .launchAgents: return ["Library", "LaunchAgents"]
        case .groupContainers: return ["Library", "Group Containers"]
        }
    }

    var title: String {
        switch self {
        case .applicationSupport: return L10n.tr("Uygulama desteği")
        case .caches: return L10n.tr("Önbellek")
        case .preferences: return L10n.tr("Tercihler")
        case .logs: return L10n.tr("Günlükler")
        case .savedState: return L10n.tr("Kayıtlı pencere durumu")
        case .containers: return L10n.tr("Kapsayıcılar")
        case .applicationScripts: return L10n.tr("Uygulama betikleri")
        case .httpStorages: return L10n.tr("Ağ depoları")
        case .webKit: return L10n.tr("Web verileri")
        case .cookies: return L10n.tr("Çerezler")
        case .launchAgents: return L10n.tr("Açılış ajanları")
        case .groupContainers: return L10n.tr("Grup kapsayıcıları")
        }
    }
}

struct LeftoverItem: Identifiable, Equatable, Sendable {
    var path: String
    var category: LeftoverCategory
    var isSelectedByDefault: Bool
    /// Filled in off the main thread; `nil` while still being measured.
    var size: Int64?
    var note: String?
    var id: String { path }
    var displayName: String { (path as NSString).lastPathComponent }
}

enum AppUninstallerFormat {
    static func size(_ bytes: Int64?) -> String {
        guard let bytes else { return "…" }
        // The formatter spells zero as an English word ("0 bytes") whatever the app language is.
        guard bytes > 0 else { return "0 KB" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: max(0, bytes))
    }

    static func total(_ items: [LeftoverItem], extra: Int64? = nil) -> Int64 {
        items.reduce(extra ?? 0) { $0 + ($1.size ?? 0) }
    }
}

/// Why an item cannot be removed. Shown next to disabled rows and in the summary.
enum UninstallProtectionReason: Equatable, Sendable {
    case systemLocation, appleApp, thisApp, running, notAnApp, changed, outsideAllowedRoots

    var message: String {
        switch self {
        case .systemLocation: return L10n.tr("Sistem uygulaması; kaldırılamaz.")
        case .appleApp: return L10n.tr("Apple uygulaması; kaldırılamaz.")
        case .thisApp: return L10n.tr("MacMaxxing kendi kendini kaldıramaz.")
        case .running: return L10n.tr("Uygulama açık; önce kapatın.")
        case .notAnApp: return L10n.tr("Geçerli bir uygulama paketi değil.")
        case .changed: return L10n.tr("Taramadan sonra değişmiş; atlandı.")
        case .outsideAllowedRoots: return L10n.tr("İzin verilen klasörlerin dışında; atlandı.")
        }
    }
}

// MARK: - File system view

/// Read-only view of the disk. The scanner and the policy only ever see this, so tests run on a fake home.
protocol LeftoverFileSystem: Sendable {
    /// Names of the direct children; empty when the folder is missing.
    func contents(of directory: String) -> [String]
    func exists(_ path: String) -> Bool
    func isSymlink(_ path: String) -> Bool
    func isDirectory(_ path: String) -> Bool
    /// Fully resolved path (symlinks followed).
    func resolved(_ path: String) -> String
    /// Allocated size of a file or folder tree, nil when cancelled.
    func size(of path: String, isCancelled: () -> Bool) -> Int64?
}

struct RealLeftoverFileSystem: LeftoverFileSystem {
    func contents(of directory: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    }

    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path) || isSymlink(path)
    }

    func isSymlink(_ path: String) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: path)) != nil
    }

    func isDirectory(_ path: String) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }

    func resolved(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    func size(of path: String, isCancelled: () -> Bool) -> Int64? {
        let url = URL(fileURLWithPath: path)
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        var total: Int64 = 0
        func add(_ url: URL) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        add(url)
        guard isDirectory(path), !isSymlink(path) else { return total }
        // The enumerator does not follow symlinks, so a link inside a leftover never counts its target.
        guard let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [],
                                                              errorHandler: { _, _ in true }) else { return total }
        var visited = 0
        for case let child as URL in enumerator {
            visited += 1
            if visited % 64 == 0, isCancelled() { return nil }
            add(child)
        }
        return isCancelled() ? nil : total
    }
}
