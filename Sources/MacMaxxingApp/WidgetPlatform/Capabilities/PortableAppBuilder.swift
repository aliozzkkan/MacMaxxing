import AppKit
import Foundation
import ImageIO
import MacMaxxingCore

/// Why a portable folder could not be built, updated or read. `code` is what jobs expose to packages.
enum PortableAppError: Error, Equatable, LocalizedError {
    case unsupported, sandboxed, noApp, readOnly, damaged, differentApp, running, failed

    var code: String {
        switch self {
        case .unsupported: return "unsupported"
        case .sandboxed: return "sandboxed"
        case .noApp: return "noApp"
        case .readOnly: return "readOnly"
        case .damaged: return "damaged"
        case .differentApp: return "differentApp"
        case .running: return "running"
        case .failed: return "failed"
        }
    }

    var errorDescription: String? { code }
}

/// What `PortableAppBuilder.inspect` learns about an `.app`.
struct PortableAppInfo: Equatable {
    var name: String
    var bundleID: String?
    var executable: String?
    var version: String
    var iconFile: String?
    var sandboxed = false
    var hasSystemExtension = false
    var hasHelperTool = false
    var electron = false

    /// Shown to the user when the app only partly works from a portable folder.
    var warning: String {
        if hasSystemExtension { return "systemExtension" }
        if hasHelperTool { return "helperTool" }
        return ""
    }
}

/// Steps a build goes through (reported to jobs).
enum PortableBuildStep: String, Sendable { case reading, copying, verifying }

/// A portable folder as found on disk.
struct PortableFolder: Equatable {
    enum State: String { case ready, running, missing }

    var url: URL
    var name: String
    var bundleID: String
    var version: String
    var appPath: String
    var warning: String
    var state: State
}

/// Builds, updates and reads portable app folders. No UI; everything blocking, so callers run it off the
/// main actor. Paths never leave the host.
struct PortableAppBuilder: Sendable {
    typealias SandboxDetector = @Sendable (URL) -> Bool

    /// Seam for tests (a fake app cannot be signed sandboxed easily).
    var sandboxDetector: SandboxDetector = PortableAppBuilder.codesignSandboxDetector
    var processTimeout: TimeInterval = 600

    init(sandboxDetector: @escaping SandboxDetector = PortableAppBuilder.codesignSandboxDetector, processTimeout: TimeInterval = 600) {
        self.sandboxDetector = sandboxDetector
        self.processTimeout = processTimeout
    }

    static let metaFolder = ".portable"
    static let sourceExtensions: Set<String> = ["app", "dmg", "zip", "pkg"]

    // MARK: Processes

    struct ProcessResult { let status: Int32; let output: Data }

    /// Runs a tool, waits for it (cancellation and the timeout terminate it) and returns its standard output.
    @discardableResult
    static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval = 600) throws -> ProcessResult {
        let outputFile = FileManager.default.temporaryDirectory.appendingPathComponent("portable-out-\(UUID().uuidString)")
        FileManager.default.createFile(atPath: outputFile.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: outputFile) }
        let handle = try FileHandle(forWritingTo: outputFile)
        defer { try? handle.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = handle
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { throw PortableAppError.failed }
        let deadline = Date().addingTimeInterval(timeout)
        while finished.wait(timeout: .now() + 0.1) == .timedOut {
            if Task.isCancelled || Date() > deadline {
                process.terminate()
                finished.wait()
                if Task.isCancelled { throw CancellationError() }
                throw PortableAppError.failed
            }
        }
        let data = (try? Data(contentsOf: outputFile)) ?? Data()
        return ProcessResult(status: process.terminationStatus, output: data)
    }

    static let codesignSandboxDetector: SandboxDetector = { app in
        guard let result = try? run("/usr/bin/codesign", ["-d", "--entitlements", "-", "--xml", app.path], timeout: 60) else { return false }
        let text = String(decoding: result.output, as: UTF8.self)
        guard let key = text.range(of: "<key>com.apple.security.app-sandbox</key>") else { return false }
        let rest = text[key.upperBound...]
        let end = rest.range(of: "<key>")?.lowerBound ?? rest.endIndex
        return rest[..<end].contains("<true/>")
    }

    // MARK: Inspect

    func inspect(_ app: URL) -> PortableAppInfo {
        let fileManager = FileManager.default
        let info = (NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")) as? [String: Any]) ?? [:]
        func text(_ key: String) -> String? {
            guard let value = info[key] as? String, !value.isEmpty else { return nil }
            return value
        }
        func hasContents(_ relative: String) -> Bool {
            let path = app.appendingPathComponent(relative).path
            return ((try? fileManager.contentsOfDirectory(atPath: path)) ?? []).contains { !$0.hasPrefix(".") }
        }
        return PortableAppInfo(
            name: text("CFBundleDisplayName") ?? text("CFBundleName") ?? app.deletingPathExtension().lastPathComponent,
            bundleID: text("CFBundleIdentifier"),
            executable: text("CFBundleExecutable"),
            version: text("CFBundleShortVersionString") ?? "",
            iconFile: text("CFBundleIconFile"),
            sandboxed: sandboxDetector(app),
            hasSystemExtension: hasContents("Contents/Library/SystemExtensions"),
            hasHelperTool: hasContents("Contents/Library/LaunchServices"),
            electron: fileManager.fileExists(atPath: app.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path))
    }

    // MARK: Source resolution

    /// Finds `.app` bundles below `root` (breadth first, symlinks and app contents skipped).
    static func findApps(in root: URL, maxDepth: Int) -> [URL] {
        let fileManager = FileManager.default
        var found: [URL] = []
        var level = [root]
        for depth in 0...maxDepth where !level.isEmpty {
            var next: [URL] = []
            for directory in level {
                let children = ((try? fileManager.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? [])
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                for child in children {
                    let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                    guard values?.isDirectory == true, values?.isSymbolicLink != true else { continue }
                    if child.pathExtension.lowercased() == "app" { found.append(child) } else if depth < maxDepth { next.append(child) }
                }
            }
            level = next
        }
        return found
    }

    /// Calls `body` with the `.app` inside `source`, then cleans up everything it had to unpack or mount.
    func withApp<T>(from source: URL, _ body: (URL) throws -> T) throws -> T {
        let fileManager = FileManager.default
        switch source.pathExtension.lowercased() {
        case "app":
            guard fileManager.fileExists(atPath: source.appendingPathComponent("Contents/Info.plist").path) else { throw PortableAppError.noApp }
            return try body(source)
        case "dmg":
            return try withMountedImage(source, body)
        case "zip":
            let temp = try makeTemp()
            defer { try? fileManager.removeItem(at: temp) }
            guard try Self.run("/usr/bin/ditto", ["-x", "-k", source.path, temp.path], timeout: processTimeout).status == 0 else { throw PortableAppError.noApp }
            try Task.checkCancellation()
            guard let app = Self.findApps(in: temp, maxDepth: 3).first(where: { !$0.path.contains("/__MACOSX/") }) else { throw PortableAppError.noApp }
            return try body(app)
        case "pkg":
            let temp = try makeTemp()
            defer { try? fileManager.removeItem(at: temp) }
            let expanded = temp.appendingPathComponent("expanded")
            guard try Self.run("/usr/sbin/pkgutil", ["--expand-full", source.path, expanded.path], timeout: processTimeout).status == 0 else { throw PortableAppError.noApp }
            try Task.checkCancellation()
            guard let app = Self.appsInPayloads(of: expanded).first else { throw PortableAppError.noApp }
            return try body(app)
        default:
            throw PortableAppError.noApp
        }
    }

    private static func appsInPayloads(of expanded: URL) -> [URL] {
        let fileManager = FileManager.default
        var payloads: [URL] = []
        var level = [expanded]
        for _ in 0..<4 {
            var next: [URL] = []
            for directory in level {
                for child in (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? [] {
                    guard (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
                    if child.lastPathComponent == "Payload" { payloads.append(child) } else { next.append(child) }
                }
            }
            level = next
        }
        return payloads.sorted { $0.path < $1.path }.flatMap { findApps(in: $0, maxDepth: 4) }
    }

    private func makeTemp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("portable-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func withMountedImage<T>(_ image: URL, _ body: (URL) throws -> T) throws -> T {
        let mountRoot = try makeTemp()
        defer { try? FileManager.default.removeItem(at: mountRoot) }
        let attach = try Self.run("/usr/bin/hdiutil", [
            "attach", "-nobrowse", "-readonly", "-noverify", "-noautoopen", "-mountrandom", mountRoot.path, "-plist", image.path
        ], timeout: processTimeout)
        guard attach.status == 0,
              let plist = try? PropertyListSerialization.propertyList(from: attach.output, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]] else { throw PortableAppError.noApp }
        let mounts = entities.compactMap { $0["mount-point"] as? String }
        defer {
            for mount in mounts.reversed() {
                if (try? Self.run("/usr/bin/hdiutil", ["detach", mount], timeout: 60))?.status != 0 {
                    _ = try? Self.run("/usr/bin/hdiutil", ["detach", "-force", mount], timeout: 60)
                }
            }
        }
        for mount in mounts {
            if let app = Self.findApps(in: URL(fileURLWithPath: mount), maxDepth: 2).first { return try body(app) }
        }
        throw PortableAppError.noApp
    }

    // MARK: Create

    /// Builds `<Name> Portable` inside `destinationParent` from an app, disk image, zip or pkg.
    /// Returns the new folder. Nothing is left behind when it fails.
    func create(
        from source: URL, in destinationParent: URL, step: (@Sendable (PortableBuildStep) -> Void)? = nil
    ) throws -> PortableFolder {
        step?(.reading)
        return try withApp(from: source) { app in
            try Task.checkCancellation()
            let info = inspect(app)
            guard let bundleID = info.bundleID, let executable = info.executable,
                  FileManager.default.isExecutableFile(atPath: app.appendingPathComponent("Contents/MacOS/\(executable)").path)
            else { throw PortableAppError.unsupported }
            if info.sandboxed { throw PortableAppError.sandboxed }
            guard FileManager.default.isWritableFile(atPath: destinationParent.path) else { throw PortableAppError.readOnly }

            let folder = try makeFolder(named: Self.safeName(info.name) + " Portable", in: destinationParent)
            do {
                step?(.copying)
                try populate(folder: folder, app: app, info: info, bundleID: bundleID, executable: executable, step: step)
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw error
            }
            guard let result = read(folder) else { throw PortableAppError.failed }
            return result
        }
    }

    static func safeName(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "App" : cleaned
    }

    private func makeFolder(named name: String, in parent: URL) throws -> URL {
        let fileManager = FileManager.default
        var index = 1
        while true {
            let url = parent.appendingPathComponent(index == 1 ? name : "\(name) \(index)", isDirectory: true)
            if !fileManager.fileExists(atPath: url.path) {
                do {
                    try fileManager.createDirectory(at: url, withIntermediateDirectories: false)
                    return url
                } catch { throw PortableAppError.readOnly }
            }
            index += 1
            if index > 999 { throw PortableAppError.failed }
        }
    }

    private func populate(
        folder: URL, app: URL, info: PortableAppInfo, bundleID: String, executable: String,
        step: (@Sendable (PortableBuildStep) -> Void)?
    ) throws {
        let fileManager = FileManager.default
        let name = Self.safeName(info.name)
        let appDirectory = folder.appendingPathComponent("App", isDirectory: true)
        let copy = appDirectory.appendingPathComponent("\(name).app")
        let meta = folder.appendingPathComponent(Self.metaFolder, isDirectory: true)
        do {
            try fileManager.createDirectory(at: appDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: meta, withIntermediateDirectories: true)
            for sub in ["Home", "Preferences", "Sync"] {
                try fileManager.createDirectory(at: folder.appendingPathComponent("Data/\(sub)"), withIntermediateDirectories: true)
            }
        } catch { throw PortableAppError.readOnly }
        guard try Self.run("/usr/bin/ditto", [app.path, copy.path], timeout: processTimeout).status == 0 else { throw PortableAppError.failed }
        try Task.checkCancellation()
        _ = try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", copy.path], timeout: 120)

        step?(.verifying)
        if Self.verifies(app), !Self.verifies(copy) { throw PortableAppError.damaged }
        try Task.checkCancellation()

        do {
            try writeLauncher(in: folder, name: name, bundleID: bundleID, icon: info.iconFile, from: app)
            try writeConfiguration(in: folder, name: info.name, bundleID: bundleID, executable: executable, appPath: "App/\(name).app")
            try writeMetadata(in: folder, name: info.name, bundleID: bundleID, version: info.version, appPath: "App/\(name).app", warnings: info.warning)
            try Self.readme(name: name).write(to: folder.appendingPathComponent("Oku Beni.txt"), atomically: true, encoding: .utf8)
        } catch { throw PortableAppError.readOnly }
    }

    private static func verifies(_ app: URL) -> Bool {
        ((try? run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app.path], timeout: 300))?.status ?? 1) == 0
    }

    private func writeLauncher(in folder: URL, name: String, bundleID: String, icon: String?, from app: URL) throws {
        let fileManager = FileManager.default
        let bundle = folder.appendingPathComponent("\(name) Portable.app", isDirectory: true)
        let macOS = bundle.appendingPathComponent("Contents/MacOS", isDirectory: true)
        let resources = bundle.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fileManager.createDirectory(at: macOS, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: resources, withIntermediateDirectories: true)
        var plist: [String: Any] = [
            "CFBundleIdentifier": "io.appnor.portable.\(bundleID)",
            "CFBundleExecutable": "launcher",
            "CFBundleName": "\(name) Portable",
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
            "LSUIElement": true
        ]
        if let icon {
            let file = icon.lowercased().hasSuffix(".icns") ? icon : icon + ".icns"
            let source = app.appendingPathComponent("Contents/Resources/\(file)")
            if fileManager.fileExists(atPath: source.path) {
                try fileManager.copyItem(at: source, to: resources.appendingPathComponent(file))
                plist["CFBundleIconFile"] = file
            }
        }
        // Apps whose icon lives only in an asset catalog: render the icon macOS shows into an .icns.
        if plist["CFBundleIconFile"] == nil, Self.writeIcon(of: app, to: resources.appendingPathComponent("AppIcon.icns")) {
            plist["CFBundleIconFile"] = "AppIcon.icns"
        }
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: bundle.appendingPathComponent("Contents/Info.plist"))
        let launcher = macOS.appendingPathComponent("launcher")
        try PortableAppLauncherScript.source.write(to: launcher, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
    }

    /// Writes the app's Finder icon as an `.icns` (ImageIO), so the launcher looks like the app.
    static func writeIcon(of app: URL, to destination: URL) -> Bool {
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        guard let target = CGImageDestinationCreateWithURL(destination as CFURL, "com.apple.icns" as CFString, 5, nil) else { return false }
        var added = 0
        for side in [16, 32, 128, 256, 512] {
            var rect = CGRect(x: 0, y: 0, width: side, height: side)
            guard let image = icon.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { continue }
            CGImageDestinationAddImage(target, image, nil)
            added += 1
        }
        guard added > 0, CGImageDestinationFinalize(target) else {
            try? FileManager.default.removeItem(at: destination)
            return false
        }
        return true
    }

    /// Rewrites the launcher script in an existing folder, so older folders get launcher fixes.
    static func refreshLauncherScript(in folder: URL) {
        let fileManager = FileManager.default
        guard let items = try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for bundle in items where bundle.pathExtension == "app" {
            let launcher = bundle.appendingPathComponent("Contents/MacOS/launcher")
            guard fileManager.fileExists(atPath: launcher.path) else { continue }
            try? PortableAppLauncherScript.source.write(to: launcher, atomically: true, encoding: .utf8)
            try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
        }
    }

    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private func writeConfiguration(in folder: URL, name: String, bundleID: String, executable: String, appPath: String) throws {
        let pairs: [(String, String)] = [
            ("APP_NAME", name), ("BUNDLE_ID", bundleID), ("APP_PATH", appPath), ("EXECUTABLE", executable),
            ("MSG_MISSING", L10n.tr("Uygulama bu klasörde bulunamadı.")),
            ("MSG_READONLY", L10n.tr("Bu klasöre yazılamıyor. Disk salt okunur olabilir.")),
            ("MSG_ALREADY_RUNNING", L10n.tr("\(name) zaten açık. Taşınabilir sürümü açmadan önce onu kapat.")),
            ("MSG_RECOVERY_FAILED", L10n.tr("Yarıda kalan bir oturum onarılamadı. Klasörü kontrol edip tekrar dene."))
        ]
        let text = pairs.map { "\($0.0)=\(Self.shellQuoted($0.1))" }.joined(separator: "\n") + "\n"
        try text.write(to: folder.appendingPathComponent("\(Self.metaFolder)/portable.conf"), atomically: true, encoding: .utf8)
    }

    private func writeMetadata(in folder: URL, name: String, bundleID: String, version: String, appPath: String, warnings: String) throws {
        let object: [String: Any] = [
            "schema": 1, "name": name, "bundleID": bundleID, "version": version, "appPath": appPath,
            "createdAt": ISO8601DateFormatter().string(from: Date()), "warnings": warnings.isEmpty ? [] : [warnings]
        ]
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: folder.appendingPathComponent("\(Self.metaFolder)/portable.json"))
    }

    private static func readme(name: String) -> String {
        """
        \(name) Portable

        TÜRKÇE
        Uygulamayı "\(name) Portable.app" üzerinden aç. Kullanıcı verisi, ayarlar ve önbellek bu klasördeki
        Data/ içinde kalır. App/ içindeki uygulamayı doğrudan açarsan verisi bu Mac'e yazılır.
        Anahtar Zinciri (Keychain) kayıtları, yani oturum belirteçleri taşınmaz; başka bir Mac'te yeniden giriş
        gerekebilir. Klasörü silmek uygulamayı ve verisini tamamen kaldırır.

        ENGLISH
        Open the app through "\(name) Portable.app". Its user data, settings and caches stay in Data/ inside
        this folder. Opening the app in App/ directly writes its data to this Mac instead.
        Keychain items (sign-in tokens) do not travel; you may need to sign in again on another Mac.
        Deleting this folder removes the app and its data completely.
        """
    }

    // MARK: Read

    /// True while the folder's launcher holds a live lock.
    static func isRunning(_ folder: URL) -> Bool {
        let pidFile = folder.appendingPathComponent("\(metaFolder)/running.lock/pid")
        guard let text = try? String(contentsOf: pidFile, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// Reads a portable folder; nil when it has no `.portable/portable.json`.
    func read(_ folder: URL) -> PortableFolder? {
        let json = folder.appendingPathComponent("\(Self.metaFolder)/portable.json")
        guard let data = try? Data(contentsOf: json),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = object["name"] as? String, let bundleID = object["bundleID"] as? String,
              let appPath = object["appPath"] as? String else { return nil }
        let warnings = (object["warnings"] as? [String]) ?? []
        let missing = !FileManager.default.fileExists(atPath: folder.appendingPathComponent(appPath).path)
        return PortableFolder(
            url: folder, name: name, bundleID: bundleID, version: (object["version"] as? String) ?? "", appPath: appPath,
            warning: warnings.first ?? "",
            state: missing ? .missing : (Self.isRunning(folder) ? .running : .ready))
    }

    /// Portable folders directly inside each root and one level deeper.
    func scan(_ roots: [URL], maxDepth: Int = 2) -> [PortableFolder] {
        let fileManager = FileManager.default
        var found: [PortableFolder] = []
        var seen = Set<String>()
        func visit(_ directory: URL, depth: Int) {
            guard depth <= maxDepth else { return }
            for child in (try? fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? [] {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard values?.isDirectory == true, values?.isSymbolicLink != true, child.pathExtension.lowercased() != "app" else { continue }
                if let folder = read(child) {
                    if seen.insert(child.standardizedFileURL.path).inserted { found.append(folder) }
                } else {
                    visit(child, depth: depth + 1)
                }
            }
        }
        for root in roots { visit(root, depth: 1) }
        return found
    }

    // MARK: Update

    /// Replaces the app with a newer copy from `newSource`. `Data/` stays.
    func update(
        _ folder: URL, from newSource: URL, step: (@Sendable (PortableBuildStep) -> Void)? = nil
    ) throws -> PortableFolder {
        guard let existing = read(folder) else { throw PortableAppError.failed }
        if Self.isRunning(folder) { throw PortableAppError.running }
        step?(.reading)
        try withApp(from: newSource) { app in
            try Task.checkCancellation()
            let info = inspect(app)
            guard let bundleID = info.bundleID, let executable = info.executable else { throw PortableAppError.unsupported }
            guard bundleID == existing.bundleID else { throw PortableAppError.differentApp }
            if info.sandboxed { throw PortableAppError.sandboxed }
            guard FileManager.default.isWritableFile(atPath: folder.path) else { throw PortableAppError.readOnly }

            let fileManager = FileManager.default
            let appDirectory = folder.appendingPathComponent("App", isDirectory: true)
            let incoming = appDirectory.appendingPathComponent(".incoming", isDirectory: true)
            try? fileManager.removeItem(at: incoming)
            try fileManager.createDirectory(at: incoming, withIntermediateDirectories: true)
            defer { try? fileManager.removeItem(at: incoming) }
            let name = Self.safeName(info.name)
            let staged = incoming.appendingPathComponent("\(name).app")
            step?(.copying)
            guard try Self.run("/usr/bin/ditto", [app.path, staged.path], timeout: processTimeout).status == 0 else { throw PortableAppError.failed }
            try Task.checkCancellation()
            _ = try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staged.path], timeout: 120)
            step?(.verifying)
            if Self.verifies(app), !Self.verifies(staged) { throw PortableAppError.damaged }
            try Task.checkCancellation()

            // Swap: the old app goes aside, the new one moves in, and only then is the old one deleted.
            let oldApp = folder.appendingPathComponent(existing.appPath)
            let aside = appDirectory.appendingPathComponent(".previous", isDirectory: true)
            try? fileManager.removeItem(at: aside)
            do {
                if fileManager.fileExists(atPath: oldApp.path) { try fileManager.moveItem(at: oldApp, to: aside) }
                let target = appDirectory.appendingPathComponent("\(name).app")
                try fileManager.moveItem(at: staged, to: target)
            } catch {
                if fileManager.fileExists(atPath: aside.path), !fileManager.fileExists(atPath: oldApp.path) { try? fileManager.moveItem(at: aside, to: oldApp) }
                throw PortableAppError.readOnly
            }
            try? fileManager.removeItem(at: aside)
            Self.refreshLauncherScript(in: folder)
            let appPath = "App/\(name).app"
            do {
                try writeConfiguration(in: folder, name: info.name, bundleID: bundleID, executable: executable, appPath: appPath)
                try writeMetadata(in: folder, name: info.name, bundleID: bundleID, version: info.version, appPath: appPath, warnings: info.warning)
            } catch { throw PortableAppError.readOnly }
        }
        guard let result = read(folder) else { throw PortableAppError.failed }
        return result
    }
}
