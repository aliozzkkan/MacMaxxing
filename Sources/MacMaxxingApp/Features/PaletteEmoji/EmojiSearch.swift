import Foundation

/// Pure emoji lookup: Turkish and English keywords of the built-in table plus Unicode scalar names.
enum EmojiSearch {
    static let recentsLimit = 24

    struct Candidate {
        let glyph: String
        let tokens: [String]
        /// Turkish label of table entries, otherwise the lowercased Unicode name.
        let label: String
        /// Lowercased Unicode name of single-scalar emoji (English).
        let unicodeName: String
        let isCurated: Bool
        let order: Int
    }

    static let catalogue: [Candidate] = {
        var result: [Candidate] = []
        var seen = Set<String>()
        for entry in EmojiKeywordTable.entries where seen.insert(entry.glyph).inserted {
            let name = unicodeName(of: entry.glyph)
            let nameTokens = name.split(separator: " ").map(String.init)
            let tokens = (entry.turkish + entry.english + nameTokens).map(PaletteTextFolding.fold)
            let label = entry.turkish.prefix(3).joined(separator: " ")
            result.append(Candidate(glyph: entry.glyph, tokens: tokens, label: label.isEmpty ? name : label,
                                    unicodeName: name, isCurated: true, order: result.count))
        }
        // Everything else with emoji presentation is searchable by its Unicode name only.
        for range in [0x1F300...0x1FAFF, 0x2600...0x27BF] {
            for value in range {
                guard let scalar = Unicode.Scalar(UInt32(value)), scalar.properties.isEmojiPresentation,
                      let name = scalar.properties.name?.lowercased() else { continue }
                let glyph = String(Character(scalar))
                guard seen.insert(glyph).inserted else { continue }
                result.append(Candidate(glyph: glyph, tokens: name.split(separator: " ").map(String.init), label: name,
                                        unicodeName: name, isCurated: false, order: result.count))
            }
        }
        return result
    }()

    private static func unicodeName(of glyph: String) -> String {
        let scalars = glyph.unicodeScalars.filter { $0.value != 0xFE0F }
        guard scalars.count == 1, let name = scalars.first?.properties.name else { return "" }
        return name.lowercased()
    }

    /// Score of one query word against one candidate (0 = no match).
    private static func score(word: String, tokens: [String]) -> Int {
        var best = 0
        for token in tokens {
            if token == word { return 100 }
            if token.hasPrefix(word) { best = max(best, 70) }
            else if word.count >= 3, token.contains(word) { best = max(best, 30) }
        }
        return best
    }

    /// Glyphs best matching `query`; an empty query lists the recents.
    static func search(_ query: String, recents: [String] = [], limit: Int = recentsLimit) -> [String] {
        let words = PaletteTextFolding.fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return Array(recents.prefix(limit)) }
        var scored: [(candidate: Candidate, score: Int)] = []
        for candidate in catalogue {
            var total = 0
            var matchedAll = true
            for word in words {
                let value = score(word: word, tokens: candidate.tokens)
                if value == 0 { matchedAll = false; break }
                total += value
            }
            guard matchedAll else { continue }
            if candidate.isCurated { total += 10 }
            if let position = recents.firstIndex(of: candidate.glyph) { total += max(5, 40 - position) }
            scored.append((candidate, total))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.candidate.order < $1.candidate.order }
        return scored.prefix(limit).map(\.candidate.glyph)
    }

    static func candidate(for glyph: String) -> Candidate? { catalogue.first { $0.glyph == glyph } }

    /// Recents with the newest first, deduplicated and capped.
    static func updatedRecents(_ recents: [String], adding glyph: String, limit: Int = recentsLimit) -> [String] {
        Array(([glyph] + recents.filter { $0 != glyph }).prefix(limit))
    }
}
