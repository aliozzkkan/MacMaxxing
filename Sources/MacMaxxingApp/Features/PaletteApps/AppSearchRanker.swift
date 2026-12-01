import Foundation

/// Pure scoring of an app name against a palette query. 0 means no match.
enum AppSearchRanker {
    static let exact = 1000
    static let prefix = 800
    static let wordPrefix = 600
    static let initials = 450
    static let substring = 300

    static func score(name: String, query: String) -> Int {
        let q = PaletteTextFolding.fold(query).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return 0 }
        let n = PaletteTextFolding.fold(name)
        if n == q { return exact }
        if n.hasPrefix(q) { return prefix }
        let words = n.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.dropFirst().contains(where: { $0.hasPrefix(q) }) { return wordPrefix }
        let compact = q.replacingOccurrences(of: " ", with: "")
        if compact.count >= 2, words.count >= 2, String(words.compactMap(\.first)).hasPrefix(compact) {
            return initials
        }
        if q.count >= 2, n.contains(q) { return substring }
        return 0
    }

    /// Orders matching names best first; shorter names win ties, then alphabetical.
    static func rank<T>(_ items: [T], query: String, name: (T) -> String, bonus: (T) -> Int = { _ in 0 }) -> [T] {
        let scored: [(item: T, score: Int, name: String)] = items.compactMap { item in
            let title = name(item)
            let base = score(name: title, query: query)
            return base > 0 ? (item, base + bonus(item), title) : nil
        }
        return scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            if $0.name.count != $1.name.count { return $0.name.count < $1.name.count }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }.map(\.item)
    }
}
