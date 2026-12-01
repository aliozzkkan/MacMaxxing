import Foundation
import MacMaxxingCore

/// Command history: newest last, no duplicates, no blank entries, at most 200.
struct TerminalHistory: Equatable, Codable {
    static let limit = 200

    private(set) var entries: [String]
    /// Position while browsing with the arrow keys; `nil` while editing a fresh line.
    private var browsing: Int?
    private var draft = ""

    init(entries: [String] = []) {
        var history = TerminalHistory(clean: [])
        for entry in entries { history.add(entry) }
        self = history
    }

    private init(clean entries: [String]) { self.entries = entries }

    private enum CodingKeys: String, CodingKey { case entries }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(entries: try container.decode([String].self, forKey: .entries))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries, forKey: .entries)
    }

    mutating func add(_ command: String) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        browsing = nil
        draft = ""
        guard !trimmed.isEmpty else { return }
        entries.removeAll { $0 == trimmed }
        entries.append(trimmed)
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    mutating func clear() {
        entries = []
        browsing = nil
        draft = ""
    }

    /// Arrow up. `current` is what the field holds now; it is kept as a draft on the first step.
    mutating func previous(current: String) -> String? {
        guard !entries.isEmpty else { return nil }
        if let index = browsing {
            browsing = max(0, index - 1)
        } else {
            draft = current
            browsing = entries.count - 1
        }
        return browsing.map { entries[$0] }
    }

    /// Arrow down; past the newest entry the draft comes back.
    mutating func next() -> String? {
        guard let index = browsing else { return nil }
        if index + 1 < entries.count {
            browsing = index + 1
            return entries[index + 1]
        }
        browsing = nil
        return draft
    }

    mutating func resetBrowsing() { browsing = nil }
}

struct QuickCommand: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var command: String
    var directory: String?
}

/// Rules for the saved chips; the settings editor and the tests both go through here.
enum QuickCommandRules {
    static let maxCommands = 12
    static let maxNameLength = 24
    static let maxCommandLength = 2_000

    enum Problem: Error, Equatable {
        case emptyName, nameTooLong, emptyCommand, commandTooLong, multiline
        case relativeDirectory, missingDirectory, limitReached, duplicateName

        var message: String {
            switch self {
            case .emptyName: return L10n.tr("Bir ad yazın.")
            case .nameTooLong: return String(format: L10n.tr("Ad en fazla %d karakter olabilir."), QuickCommandRules.maxNameLength)
            case .emptyCommand: return L10n.tr("Bir komut yazın.")
            case .commandTooLong: return L10n.tr("Komut çok uzun.")
            case .multiline: return L10n.tr("Komut tek satır olmalı.")
            case .relativeDirectory: return L10n.tr("Klasör tam yol olmalı.")
            case .missingDirectory: return L10n.tr("Klasör bulunamadı.")
            case .limitReached: return String(format: L10n.tr("En fazla %d hızlı komut eklenebilir."), QuickCommandRules.maxCommands)
            case .duplicateName: return L10n.tr("Bu ada sahip bir komut zaten var.")
            }
        }
    }

    /// Returns a cleaned copy or the first problem. `existing` excludes the entry being edited.
    static func validate(
        _ candidate: QuickCommand, existing: [QuickCommand],
        directoryExists: (String) -> Bool = { var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: $0, isDirectory: &isDirectory) && isDirectory.boolValue }
    ) -> Result<QuickCommand, Problem> {
        var cleaned = candidate
        cleaned.name = candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.command = candidate.command.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawDirectory = candidate.directory?.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.directory = (rawDirectory?.isEmpty ?? true) ? nil : rawDirectory

        if existing.count >= maxCommands, !existing.contains(where: { $0.id == candidate.id }) { return .failure(.limitReached) }
        if cleaned.name.isEmpty { return .failure(.emptyName) }
        if cleaned.name.count > maxNameLength { return .failure(.nameTooLong) }
        if existing.contains(where: { $0.id != cleaned.id && $0.name.caseInsensitiveCompare(cleaned.name) == .orderedSame }) {
            return .failure(.duplicateName)
        }
        if cleaned.command.isEmpty { return .failure(.emptyCommand) }
        if cleaned.command.count > maxCommandLength { return .failure(.commandTooLong) }
        if cleaned.command.contains(where: \.isNewline) { return .failure(.multiline) }
        if let directory = cleaned.directory {
            let expanded = (directory as NSString).expandingTildeInPath
            if !expanded.hasPrefix("/") { return .failure(.relativeDirectory) }
            if !directoryExists(expanded) { return .failure(.missingDirectory) }
            cleaned.directory = expanded
        }
        return .success(cleaned)
    }
}

/// Recent working directories: newest first, unique, capped.
enum TerminalDirectories {
    static let recentLimit = 8

    static func remembering(_ path: String, in recents: [String]) -> [String] {
        var list = recents.filter { $0 != path }
        list.insert(path, at: 0)
        return Array(list.prefix(recentLimit))
    }

    /// `/Users/a/Projects` -> `~/Projects`.
    static func display(_ path: String, home: String = NSHomeDirectory()) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}
