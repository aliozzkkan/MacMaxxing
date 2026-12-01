import Foundation

/// One Spotlight hit reduced to what ranking needs, so ranking can be tested without the real index.
struct FileMetadataItem: Equatable {
    var path: String
    var displayName: String
    var lastUsed: Date?
    var modified: Date?

    var recency: Date { lastUsed ?? modified ?? .distantPast }
}

/// Pure filtering and ordering of file hits: name match, prefix boost, most recently used first, capped.
enum FileSearchRanker {
    static let resultLimit = 8
    static let minimumPlainQueryLength = 3

    /// Folder names whose contents are never offered.
    static let ignoredFolderNames: Set<String> = [
        "node_modules", ".build", "build", "deriveddata", "pods", "__pycache__", ".git", ".svn", ".trash", "carthage"
    ]

    /// The search term for a palette query, or `nil` when the query does not trigger a file search.
    /// Triggers: three or more characters, or anything after a leading `'` or `f `. A leading `:` belongs to emoji.
    static func term(from query: String) -> String? {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix(":") { return nil }
        if trimmed.hasPrefix("'") {
            let rest = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : rest
        }
        if query.lowercased().hasPrefix("f ") {
            let rest = String(query.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : rest
        }
        return trimmed.count >= minimumPlainQueryLength ? trimmed : nil
    }

    static func isExcluded(path: String, home: String, includeHidden: Bool) -> Bool {
        let relative = path.hasPrefix(home + "/") ? String(path.dropFirst(home.count + 1)) : path
        let components = relative.split(separator: "/").map(String.init)
        if components.first == "Library" && path.hasPrefix(home + "/") { return true }
        for (index, component) in components.enumerated() {
            if ignoredFolderNames.contains(component.lowercased()) { return true }
            if component.lowercased().hasSuffix(".app"), index < components.count - 1 { return true }
            if !includeHidden, component.hasPrefix(".") { return true }
        }
        return false
    }

    /// 3 = name starts with the term, 2 = a word starts with it, 1 = contains it, 0 = no match.
    static func matchScore(name: String, term: String) -> Int {
        let foldedName = PaletteTextFolding.fold(name)
        let foldedTerm = PaletteTextFolding.fold(term)
        guard !foldedTerm.isEmpty, foldedName.contains(foldedTerm) else { return 0 }
        if foldedName.hasPrefix(foldedTerm) { return 3 }
        for separator in [" ", "_", "-", ".", "("] where foldedName.contains(separator + foldedTerm) { return 2 }
        return 1
    }

    static func rank(_ items: [FileMetadataItem], term: String, includeHidden: Bool = false,
                     home: String = NSHomeDirectory(), limit: Int = resultLimit) -> [FileMetadataItem] {
        var seen = Set<String>()
        var scored: [(item: FileMetadataItem, score: Int)] = []
        for item in items where seen.insert(item.path).inserted {
            guard !isExcluded(path: item.path, home: home, includeHidden: includeHidden) else { continue }
            let value = matchScore(name: item.displayName, term: term)
            if value > 0 { scored.append((item, value)) }
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.item.recency != rhs.item.recency { return lhs.item.recency > rhs.item.recency }
            return lhs.item.displayName.localizedStandardCompare(rhs.item.displayName) == .orderedAscending
        }
        return scored.prefix(limit).map(\.item)
    }
}
