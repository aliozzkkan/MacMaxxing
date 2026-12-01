import Foundation
import MacMaxxingCore

/// Forgiving match of a typed query against a command's text, Raycast style:
/// "aud" finds "Application audio", "aa" its initials, "apaud" its letters in order.
enum PaletteFuzzyMatcher {
    static let exact = 1000
    static let prefix = 800
    static let wordPrefix = 650
    static let initials = 600
    static let substring = 400
    static let subsequence = 200
    static let secondaryText = 150

    /// Score of `query` against a title (0 = no match). Both sides are folded first.
    static func score(_ query: String, title: String) -> Int {
        let q = PaletteTextFolding.fold(query).trimmingCharacters(in: .whitespaces)
        let t = PaletteTextFolding.fold(title)
        guard !q.isEmpty, !t.isEmpty else { return 0 }
        if t == q { return exact }
        if t.hasPrefix(q) { return prefix - min(t.count - q.count, 100) }
        let words = Self.words(t)
        // Every query word starts some title word ("app aud", "audio").
        let queryWords = Self.words(q)
        if !queryWords.isEmpty, queryWords.allSatisfy({ word in words.contains { $0.hasPrefix(word) } }) {
            return wordPrefix - min(t.count, 100)
        }
        if q.count >= 2, !q.contains(" "), isInitials(q, of: words) { return initials - min(t.count, 100) }
        if q.count >= 2, t.contains(q) { return substring - min(t.count, 100) }
        if q.count >= 3, let gaps = subsequenceGaps(q, in: t), gaps <= q.count * 3 {
            return subsequence - min(gaps * 4, 150)
        }
        return 0
    }

    /// Title score, falling back to a plain containment test on subtitle and keywords.
    static func score(_ query: String, title: String, secondary: String) -> Int {
        let main = score(query, title: title)
        if main > 0 { return main }
        let q = PaletteTextFolding.fold(query).trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return 0 }
        let folded = PaletteTextFolding.fold(secondary)
        let queryWords = words(q)
        let secondaryWords = words(folded)
        if queryWords.allSatisfy({ word in secondaryWords.contains { $0.hasPrefix(word) } }) { return secondaryText }
        return folded.contains(q) ? secondaryText / 2 : 0
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// "vsc" against ["visual", "studio", "code"]: each letter starts the next word, in order, with gaps allowed.
    private static func isInitials(_ query: String, of words: [String]) -> Bool {
        guard words.count >= 2 else { return false }
        var index = words.startIndex
        for letter in query {
            guard let found = words[index...].firstIndex(where: { $0.first == letter }) else { return false }
            index = words.index(after: found)
            if index == words.endIndex, letter != query.last { return false }
        }
        return true
    }

    /// Characters skipped while finding `query` in order inside `text`; `nil` when it is not a subsequence.
    private static func subsequenceGaps(_ query: String, in text: String) -> Int? {
        var gaps = 0
        var started = false
        var remaining = query.makeIterator()
        var wanted = remaining.next()
        for character in text {
            guard let target = wanted else { break }
            if character == target {
                started = true
                wanted = remaining.next()
            } else if started {
                gaps += 1
            }
        }
        return wanted == nil ? gaps : nil
    }
}

/// How often and how recently each palette command ran, so the useful ones rise to the top.
@MainActor
final class PaletteUsageStore {
    static let shared = PaletteUsageStore()
    static let storageKey = "usage"
    static let recentsLimit = 5
    private static let entryLimit = 200

    struct Entry: Codable, Equatable {
        var count: Int
        var lastUsed: Date
    }

    private let store: FeatureDefaults
    private(set) var entries: [String: Entry]
    private let now: () -> Date

    init(store: FeatureDefaults = FeatureDefaults(featureID: "command-palette"), now: @escaping () -> Date = Date.init) {
        self.store = store
        self.now = now
        entries = store.value(Self.storageKey, as: [String: Entry].self) ?? [:]
    }

    /// The id the usage is kept under: rows copied into "Son kullanılanlar" and secondary actions count for their command.
    static func baseID(_ id: String) -> String {
        var id = id
        if id.hasPrefix(PaletteRecents.idPrefix) { id.removeFirst(PaletteRecents.idPrefix.count) }
        if let hash = id.range(of: "#secondary") { id = String(id[..<hash.lowerBound]) }
        return id
    }

    func record(_ id: String) {
        let key = Self.baseID(id)
        // The calculator row changes with every query; remembering it would only add noise.
        guard !key.isEmpty, key != "calculator", key != "unit-convert" else { return }
        var entry = entries[key] ?? Entry(count: 0, lastUsed: now())
        entry.count += 1
        entry.lastUsed = now()
        entries[key] = entry
        if entries.count > Self.entryLimit {
            let keep = entries.sorted { frecency($0.value) > frecency($1.value) }.prefix(Self.entryLimit)
            entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        store.setValue(entries, for: Self.storageKey)
    }

    func clear() {
        entries = [:]
        store.remove(Self.storageKey)
    }

    /// Use count weighted by age: a week-old habit still counts, last month's one-off fades away.
    func frecency(_ id: String) -> Double {
        entries[Self.baseID(id)].map(frecency) ?? 0
    }

    private func frecency(_ entry: Entry) -> Double {
        let days = max(now().timeIntervalSince(entry.lastUsed) / 86_400, 0)
        let recency: Double = days < 1 ? 1 : days < 7 ? 0.7 : days < 30 ? 0.4 : 0.15
        return Double(min(entry.count, 50)) * recency
    }
}

/// The "Son kullanılanlar" section shown above everything when the palette opens empty.
enum PaletteRecents {
    static let idPrefix = "recent:"

    @MainActor
    static func rows(from commands: [PaletteCommand], usage: PaletteUsageStore,
                     limit: Int = PaletteUsageStore.recentsLimit) -> [PaletteCommand] {
        commands
            .map { ($0, usage.frecency($0.id)) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map { $0.0.copy(id: idPrefix + $0.0.id, section: L10n.tr("Son kullanılanlar")) }
    }
}

/// Orders the palette's own commands for a typed query: match quality first, habits break near-ties.
enum PaletteCommandRanking {
    /// A match at or above this score is shown before the feature results (files, apps…).
    static let strongMatch = PaletteFuzzyMatcher.initials - 100

    struct Ranked {
        let command: PaletteCommand
        let score: Double
    }

    @MainActor
    static func rank(_ commands: [PaletteCommand], query: String, usage: PaletteUsageStore) -> [Ranked] {
        commands.compactMap { command -> Ranked? in
            let match = isAlias(query, of: command) ? PaletteFuzzyMatcher.exact
                : PaletteFuzzyMatcher.score(query, title: command.title,
                                            secondary: command.subtitle + " " + command.keywords)
            guard match > 0 else { return nil }
            // A frequently used command climbs past a slightly better textual match, never past a much better one.
            return Ranked(command: command, score: Double(match) + min(usage.frecency(command.id) * 8, 160))
        }
        .enumerated()
        .sorted { $0.element.score != $1.element.score ? $0.element.score > $1.element.score : $0.offset < $1.offset }
        .map(\.element)
    }

    /// The query typed exactly as one of the command's aliases (case and accents folded).
    static func isAlias(_ query: String, of command: PaletteCommand) -> Bool {
        guard !command.aliases.isEmpty else { return false }
        let folded = PaletteTextFolding.fold(query).trimmingCharacters(in: .whitespaces)
        guard !folded.isEmpty else { return false }
        return command.aliases.contains { PaletteTextFolding.fold($0) == folded }
    }
}

extension PaletteCommand {
    /// The same command under another id and section (a "Son kullanılanlar" row).
    func copy(id newID: String, section newSection: String?) -> PaletteCommand {
        var copy = PaletteCommand(id: newID, title: title, subtitle: subtitle, symbol: symbol,
                                  section: newSection, icon: icon, glyph: glyph,
                                  secondaryAction: secondaryAction, secondaryHint: secondaryHint,
                                  keepsPaletteOpen: keepsPaletteOpen, contextActions: contextActions,
                                  action: action)
        copy.keywords = keywords
        copy.aliases = aliases
        return copy
    }
}
