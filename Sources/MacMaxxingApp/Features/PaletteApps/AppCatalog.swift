import Foundation

struct InstalledApp: Sendable, Hashable {
    let name: String
    let bundleID: String?
    let url: URL
}

/// Installed application list, scanned off the main actor and cached for a minute.
actor AppCatalog {
    static let shared = AppCatalog()
    static let refreshInterval: TimeInterval = 60

    private var cached: [InstalledApp] = []
    private var scannedAt: Date?
    private var scanning: Task<[InstalledApp], Never>?

    func apps(forceRefresh: Bool = false) async -> [InstalledApp] {
        if !forceRefresh, let scannedAt, Date().timeIntervalSince(scannedAt) < Self.refreshInterval {
            return cached
        }
        if let scanning { return await scanning.value }
        let task = Task.detached(priority: .userInitiated) { Self.scan() }
        scanning = task
        let result = await task.value
        cached = result
        scannedAt = Date()
        scanning = nil
        return result
    }

    nonisolated static var searchRoots: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         URL(fileURLWithPath: "/Applications/Utilities"),
         URL(fileURLWithPath: "/System/Applications"),
         URL(fileURLWithPath: "/System/Applications/Utilities"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    /// Non-recursive scan; folders that are not bundles (e.g. /Applications/Setapp) are entered one level.
    nonisolated static func scan(roots: [URL] = searchRoots,
                                 extra: [URL] = [URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app")]) -> [InstalledApp] {
        let fm = FileManager.default
        var found: [InstalledApp] = []
        var seen = Set<String>()

        func add(_ url: URL) {
            let bundleID = Bundle(url: url)?.bundleIdentifier
            let key = bundleID ?? url.path
            guard seen.insert(key).inserted else { return }
            var name = fm.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            found.append(InstalledApp(name: name, bundleID: bundleID, url: url))
        }

        func entries(in dir: URL) -> [URL] {
            (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                         options: [.skipsHiddenFiles])) ?? []
        }

        for root in roots {
            for url in entries(in: root) {
                if url.pathExtension == "app" {
                    add(url)
                } else if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    for inner in entries(in: url) where inner.pathExtension == "app" { add(inner) }
                }
            }
        }
        for url in extra where fm.fileExists(atPath: url.path) { add(url) }
        return found
    }
}
