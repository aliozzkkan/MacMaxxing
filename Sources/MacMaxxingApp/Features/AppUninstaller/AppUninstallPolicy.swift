import Foundation

struct RunningAppInfo: Equatable, Sendable {
    var bundleID: String?
    var path: String?
}

/// The hard-coded protection policy. It has no switches: every removal path goes through it, twice
/// (when scanning and again right before moving to the Trash). Matching is exact; there is no
/// substring or fuzzy matching, so `com.foo.bar` never matches `com.foo.barista`.
struct AppUninstallPolicy: Sendable {
    let home: String
    let fileSystem: LeftoverFileSystem
    var selfBundleID: String = "com.local.MacMaxxing"
    var selfBundlePath: String?
    var isAppleSigned: @Sendable (String) -> Bool = { _ in false }
    var runningApps: @Sendable () -> [RunningAppInfo] = { [] }

    static let protectedPrefixes = ["/System", "/usr", "/bin", "/sbin", "/Library/Apple"]
    static let selfBundlePrefix = "com.local.MacMaxxing"

    init(home: String, fileSystem: LeftoverFileSystem) {
        self.home = Self.normalized(home)
        self.fileSystem = fileSystem
    }

    static func normalized(_ path: String) -> String {
        var value = path
        while value.count > 1, value.hasSuffix("/") { value.removeLast() }
        return value
    }

    func root(of category: LeftoverCategory) -> String {
        ([home] + category.rootComponents).joined(separator: "/")
    }

    // MARK: Apps

    func protectionReason(for app: UninstallableApp) -> UninstallProtectionReason? {
        let path = app.path
        guard path.hasPrefix("/"), Self.isClean(path), path.hasSuffix(".app"), !app.bundleID.isEmpty,
              fileSystem.isDirectory(path) else { return .notAnApp }
        let resolvedPath = fileSystem.resolved(path)
        for prefix in Self.protectedPrefixes where Self.isInside(path, prefix) || Self.isInside(resolvedPath, prefix) {
            return .systemLocation
        }
        if app.bundleID.lowercased().hasPrefix("com.apple.") || isAppleSigned(path) { return .appleApp }
        if app.bundleID == selfBundleID || app.bundleID.hasPrefix(Self.selfBundlePrefix)
            || (selfBundlePath.map { $0 == path || fileSystem.resolved($0) == resolvedPath } ?? false) {
            return .thisApp
        }
        let running = runningApps()
        if running.contains(where: { $0.bundleID == app.bundleID || $0.path == path || $0.path == resolvedPath }) {
            return .running
        }
        return nil
    }

    // MARK: Leftovers

    /// The category a leftover path belongs to when (and only when) it passes every rule; otherwise nil.
    func validatedCategory(for path: String, app: UninstallableApp) -> LeftoverCategory? {
        guard path.hasPrefix("/"), Self.isClean(path), !app.bundleID.isEmpty else { return nil }
        for category in LeftoverCategory.allCases {
            let root = root(of: category)
            guard path.hasPrefix(root + "/") else { continue }
            let relative = path.dropFirst(root.count + 1).split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let name: String
            let container: String
            switch relative.count {
            case 1:
                name = relative[0]
                container = root
            case 2 where category == .preferences && relative[0] == "ByHost":
                name = relative[1]
                container = root + "/ByHost"
            default:
                return nil
            }
            guard LeftoverMatcher.matches(category: category, byHost: container != root, name: name, app: app) else { return nil }
            guard fileSystem.exists(path) else { return nil }
            // The parent must really be the allow-listed root (no symlinked folder in between) …
            guard rootIsPhysical(category) else { return nil }
            let resolvedContainer = fileSystem.resolved(container)
            if container != root, resolvedContainer != fileSystem.resolved(root) + "/ByHost" { return nil }
            guard fileSystem.resolved((path as NSString).deletingLastPathComponent) == resolvedContainer else { return nil }
            // … and a symlink may not point out of it.
            if fileSystem.isSymlink(path) {
                let target = fileSystem.resolved(path)
                guard target.hasPrefix(fileSystem.resolved(root) + "/") else { return nil }
            }
            return category
        }
        return nil
    }

    /// The root must really sit under the home folder: a symlinked `Library` or root folder is refused.
    func rootIsPhysical(_ category: LeftoverCategory) -> Bool {
        rootIsPhysical(components: category.rootComponents)
    }

    func rootIsPhysical(components: [String]) -> Bool {
        let expected = ([fileSystem.resolved(home)] + components).joined(separator: "/")
        return fileSystem.resolved(([home] + components).joined(separator: "/")) == expected
    }

    static func isClean(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
        return !parts.contains { $0 == ".." || $0 == "." || $0.isEmpty }
    }

    static func isInside(_ path: String, _ folder: String) -> Bool {
        path == folder || path.hasPrefix(folder + "/")
    }
}

/// Exact name rules for each allow-listed root.
enum LeftoverMatcher {
    static func matches(category: LeftoverCategory, byHost: Bool = false, name: String, app: UninstallableApp) -> Bool {
        let id = app.bundleID
        guard !name.isEmpty, !id.isEmpty else { return false }
        let appName = usableAppName(app.name)
        switch category {
        case .applicationSupport, .logs:
            return name == id || (appName != nil && name == appName)
        case .caches, .containers, .applicationScripts, .webKit:
            return name == id
        case .preferences:
            if byHost { return byHostMatches(name, id: id) }
            return name == id + ".plist"
        case .savedState:
            return name == id + ".savedState"
        case .httpStorages:
            return name == id || name == id + ".binarycookies"
        case .cookies:
            return name == id + ".binarycookies"
        case .launchAgents:
            guard name.hasSuffix(".plist") else { return false }
            let stem = String(name.dropLast(".plist".count))
            return stem == id || stem.hasPrefix(id + ".")
        case .groupContainers:
            return name == id || name.hasSuffix("." + id)
        }
    }

    /// True when a matching folder is only recognised by the app's display name, never by its
    /// bundle id: it may belong to another product with the same name, so it is not pre-selected.
    static func matchesOnlyByName(category: LeftoverCategory, name: String, app: UninstallableApp) -> Bool {
        switch category {
        case .applicationSupport, .logs:
            return !app.bundleID.isEmpty && name != app.bundleID
                && matches(category: category, name: name, app: app)
        default:
            return false
        }
    }

    /// `<bundle id>.<host uuid>.plist`; the middle part is a single dot-free token.
    private static func byHostMatches(_ name: String, id: String) -> Bool {
        let prefix = id + "."
        guard name.hasPrefix(prefix), name.hasSuffix(".plist") else { return false }
        let middle = name.dropFirst(prefix.count).dropLast(".plist".count)
        return !middle.isEmpty && !middle.contains(".")
    }

    /// An app name is only used for the name-based roots when it is a plain single folder name.
    static func usableAppName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed == name, !name.contains("/"), name != ".", name != ".." else { return nil }
        return name
    }
}
