import Foundation
import MacMaxxingCore

/// Rules for the short user labels on clipboard items: at most 24 characters, at most 5 per item,
/// unique ignoring case (the first spelling wins), no blank or multi-line labels.
enum ClipboardTagPolicy {
    static let maximumLength = 24
    static let maximumPerItem = 5
    static let defaultsKey = "clipboardTags.v1"

    /// One label cleaned up: whitespace collapsed, cut at 24 characters; nil when nothing is left.
    static func cleaned(_ raw: String) -> String? {
        let collapsed = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let cut = String(collapsed.prefix(maximumLength)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }

    /// A list of labels cleaned, de-duplicated case-insensitively and capped at five.
    static func normalize(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for value in raw {
            guard let tag = cleaned(value), seen.insert(key(tag)).inserted else { continue }
            result.append(tag)
            if result.count == maximumPerItem { break }
        }
        return result
    }

    /// The comparison form of a label (case- and diacritic-insensitive, locale independent).
    static func key(_ tag: String) -> String {
        tag.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    static func contains(_ tags: [String], _ tag: String) -> Bool {
        let wanted = key(tag)
        return tags.contains { key($0) == wanted }
    }

    /// `tags` with `tag` switched on or off (respecting the five-label cap).
    static func toggled(_ tags: [String], _ tag: String) -> [String] {
        let wanted = key(tag)
        if contains(tags, tag) { return tags.filter { key($0) != wanted } }
        return normalize(tags + [tag])
    }

    /// All distinct labels of `lists`, alphabetically.
    static func distinct(_ lists: [[String]]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in lists.joined() where seen.insert(key(tag)).inserted { result.append(tag) }
        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

/// The type chips of the clipboard detail.
enum ClipboardTypeFilter: CaseIterable, Hashable {
    case all, text, link, image, file

    var title: String {
        switch self {
        case .all: return L10n.tr("Tümü")
        case .text: return L10n.tr("Metin")
        case .link: return L10n.tr("Bağlantı")
        case .image: return L10n.tr("Görsel")
        case .file: return L10n.tr("Dosya")
        }
    }

    func matches(kind: String) -> Bool {
        switch self {
        case .all: return true
        case .text: return kind == "text"
        case .link: return kind == "link"
        case .image: return kind == "image"
        case .file: return kind == "file"
        }
    }
}

/// Type chip + tag chip + search box, combined.
struct ClipboardListFilter: Equatable {
    var type: ClipboardTypeFilter = .all
    var tag: String?
    var query = ""

    var isActive: Bool { type != .all || tag != nil || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// `kindLabel` is the localized type name the search also matches (as before the tags).
    func matches(_ entry: ClipboardHistoryEntry, kindLabel: String) -> Bool {
        guard type.matches(kind: entry.kind) else { return false }
        if let tag, !ClipboardTagPolicy.contains(entry.tags, tag) { return false }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return entry.title.localizedCaseInsensitiveContains(needle)
            || kindLabel.localizedCaseInsensitiveContains(needle)
            || (entry.detail?.localizedCaseInsensitiveContains(needle) ?? false)
            || entry.tags.contains { $0.localizedCaseInsensitiveContains(needle) }
    }
}
