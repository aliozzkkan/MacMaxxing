import Foundation

enum ClaudeHookSettingsError: Error, Equatable {
    /// Dosya geçerli bir JSON nesnesi değil; üzerine yazılmaz.
    case unreadableSettings
    case unexpectedStructure
}

/// `~/.claude/settings.json` içine yalnızca bizim `PermissionRequest` kancamızı ekler / çıkarır.
/// Dosya URL'si parametredir; testler yalnızca geçici dosyalarla çalışır. Diğer anahtarlar ve
/// kancalar korunur, değişiklikten önce zaman damgalı yedek alınır, işlem tekrarlanabilir (idempotent).
enum ClaudeHookSettingsInstaller {
    static let event = "PermissionRequest"
    /// Girdimizi tanıyan işaret: kanca komutu bu dosya adını içerir.
    static let marker = AgentApprovalHelper.scriptName

    struct Outcome: Equatable {
        var changed: Bool
        var backupURL: URL?
    }

    static func command(forScript script: URL) -> String { AgentApprovalHelper.shellQuoted(script.path) }

    /// Eklenecek girdinin kullanıcıya gösterilen JSON'u.
    static func snippet(command: String) -> String {
        let entry = hookEntry(command: command)
        let object: [String: Any] = ["hooks": [event: [entry]]]
        return (try? render(object)) ?? ""
    }

    static func isInstalled(settingsURL: URL) -> Bool {
        guard let root = try? load(settingsURL), let groups = (root["hooks"] as? [String: Any])?[event] as? [[String: Any]] else { return false }
        return groups.contains { containsOurHook($0) }
    }

    @discardableResult
    static func install(settingsURL: URL, command: String, now: Date = Date(), fileManager: FileManager = .default) throws -> Outcome {
        var root = try load(settingsURL, fileManager: fileManager)
        var hooks: [String: Any] = [:]
        if let existing = root["hooks"] {
            guard let dictionary = existing as? [String: Any] else { throw ClaudeHookSettingsError.unexpectedStructure }
            hooks = dictionary
        }
        var groups: [[String: Any]] = []
        if let existing = hooks[event] {
            guard let array = existing as? [[String: Any]] else { throw ClaudeHookSettingsError.unexpectedStructure }
            groups = array
        }
        if groups.contains(where: { containsOurHook($0) }) { return Outcome(changed: false, backupURL: nil) }
        groups.append(hookEntry(command: command))
        hooks[event] = groups
        root["hooks"] = hooks
        let backup = try makeBackup(of: settingsURL, now: now, fileManager: fileManager)
        try write(root, to: settingsURL, fileManager: fileManager)
        return Outcome(changed: true, backupURL: backup)
    }

    @discardableResult
    static func remove(settingsURL: URL, now: Date = Date(), fileManager: FileManager = .default) throws -> Outcome {
        guard fileManager.fileExists(atPath: settingsURL.path) else { return Outcome(changed: false, backupURL: nil) }
        var root = try load(settingsURL, fileManager: fileManager)
        guard var hooks = root["hooks"] as? [String: Any], let groups = hooks[event] as? [[String: Any]],
              groups.contains(where: { containsOurHook($0) }) else { return Outcome(changed: false, backupURL: nil) }
        var kept: [[String: Any]] = []
        for var group in groups {
            guard containsOurHook(group) else { kept.append(group); continue }
            let remaining = (group["hooks"] as? [[String: Any]] ?? []).filter { !isOurHook($0) }
            if remaining.isEmpty { continue }
            group["hooks"] = remaining
            kept.append(group)
        }
        if kept.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = kept }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        let backup = try makeBackup(of: settingsURL, now: now, fileManager: fileManager)
        try write(root, to: settingsURL, fileManager: fileManager)
        return Outcome(changed: true, backupURL: backup)
    }

    // MARK: İç işler

    private static func hookEntry(command: String) -> [String: Any] {
        [
            "matcher": "*",
            "hooks": [["type": "command", "command": command, "timeout": AgentApprovalProtocol.hookTimeoutSeconds] as [String: Any]]
        ]
    }

    private static func isOurHook(_ hook: [String: Any]) -> Bool {
        (hook["command"] as? String)?.contains(marker) == true
    }

    private static func containsOurHook(_ group: [String: Any]) -> Bool {
        (group["hooks"] as? [[String: Any]] ?? []).contains { isOurHook($0) }
    }

    private static func load(_ url: URL, fileManager: FileManager = .default) throws -> [String: Any] {
        guard fileManager.fileExists(atPath: url.path) else { return [:] }
        guard let data = fileManager.contents(atPath: url.path) else { throw ClaudeHookSettingsError.unreadableSettings }
        if data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return [:] }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ClaudeHookSettingsError.unreadableSettings
        }
        return object
    }

    private static func render(_ object: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    private static func write(_ root: [String: Any], to url: URL, fileManager: FileManager) throws {
        let permissions = (try? fileManager.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((try render(root) + "\n").utf8).write(to: url, options: .atomic)
        if let permissions { try? fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path) }
    }

    /// Yanındaki yedek: `settings.json.macmaxxing-backup-YYYYMMDD-HHmmss`. Dosya yoksa yedek yok.
    private static func makeBackup(of url: URL, now: Date, fileManager: FileManager) throws -> URL? {
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        var backup = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".macmaxxing-backup-" + formatter.string(from: now))
        var counter = 1
        while fileManager.fileExists(atPath: backup.path) {
            counter += 1
            backup = url.deletingLastPathComponent().appendingPathComponent(url.lastPathComponent + ".macmaxxing-backup-" + formatter.string(from: now) + "-\(counter)")
        }
        try fileManager.copyItem(at: url, to: backup)
        return backup
    }
}
