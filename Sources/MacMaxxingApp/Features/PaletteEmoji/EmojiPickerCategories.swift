import Foundation
import MacMaxxingCore

/// Pure grouping of the emoji catalogue into picker categories by the first Unicode scalar of each glyph.
enum EmojiPickerCategory: String, CaseIterable, Sendable {
    case recent, smileys, animals, food, activity, travel, objects, symbols, flags

    var title: String {
        switch self {
        case .recent: return L10n.tr("Son kullanılanlar")
        case .smileys: return L10n.tr("İfadeler & İnsanlar")
        case .animals: return L10n.tr("Hayvanlar & Doğa")
        case .food: return L10n.tr("Yiyecek & İçecek")
        case .activity: return L10n.tr("Etkinlik")
        case .travel: return L10n.tr("Seyahat & Yerler")
        case .objects: return L10n.tr("Nesneler")
        case .symbols: return L10n.tr("Semboller")
        case .flags: return L10n.tr("Bayraklar")
        }
    }

    var symbol: String {
        switch self {
        case .recent: return "clock"
        case .smileys: return "face.smiling"
        case .animals: return "leaf"
        case .food: return "fork.knife"
        case .activity: return "sportscourt"
        case .travel: return "airplane"
        case .objects: return "lightbulb"
        case .symbols: return "number"
        case .flags: return "flag"
        }
    }

    /// Categories that hold catalogue glyphs (everything but the recents).
    static let catalogueCategories: [EmojiPickerCategory] = allCases.filter { $0 != .recent }

    // Checked in this order; the first match wins and `symbols` is the fallback.
    private static let ranges: [(EmojiPickerCategory, [ClosedRange<UInt32>])] = [
        (.flags, [0x1F1E6...0x1F1FF, 0x1F3F3...0x1F3F4, 0x1F6A9...0x1F6A9, 0x1F38C...0x1F38C, 0x1F3C1...0x1F3C1]),
        (.smileys, [0x1F600...0x1F64F, 0x1F910...0x1F939, 0x1F970...0x1F97A, 0x1F440...0x1F450, 0x1F466...0x1F487,
                    0x1F48B...0x1F48C, 0x1F48F...0x1F491, 0x1F493...0x1F49F, 0x1F4A2...0x1F4A2, 0x1F4A4...0x1F4AD,
                    0x1F464...0x1F465, 0x1F441...0x1F441, 0x1F5A4...0x1F5A4, 0x1F5E3...0x1F5E3, 0x1F6B6...0x1F6B6,
                    0x1F6C0...0x1F6C0, 0x1F6CC...0x1F6CC, 0x1F9B4...0x1F9BB, 0x1F9CD...0x1F9CF, 0x1F9D0...0x1F9E1,
                    0x1FAC0...0x1FAC5, 0x1FAE0...0x1FAE8, 0x1FAF0...0x1FAF8, 0x2639...0x263A, 0x2620...0x2620,
                    0x261D...0x261D, 0x2763...0x2764, 0x270A...0x270D]),
        (.activity, [0x1F380...0x1F393, 0x1F396...0x1F39F, 0x1F3A0...0x1F3CC, 0x1F3CF...0x1F3D3, 0x1F3F8...0x1F3F9,
                     0x1F93A...0x1F945, 0x1F947...0x1F94F, 0x1F6A3...0x1F6A3, 0x1F6B4...0x1F6B5, 0x1F9E9...0x1F9E9,
                     0x1F9F8...0x1F9F8, 0x1FA80...0x1FA86, 0x1F004...0x1F004, 0x1F0CF...0x1F0CF, 0x265F...0x265F,
                     0x26BD...0x26BE, 0x26F3...0x26F3, 0x26F7...0x26F9]),
        (.animals, [0x1F400...0x1F43F, 0x1F980...0x1F9AE, 0x1F9A0...0x1F9A0, 0x1F54A...0x1F54A, 0x1F577...0x1F578,
                    0x1F330...0x1F335, 0x1F337...0x1F33C, 0x1F33E...0x1F344, 0x1F490...0x1F490, 0x1F4AE...0x1F4AE,
                    0x1F308...0x1F308, 0x1F30A...0x1F30A, 0x1F311...0x1F320, 0x1F4A7...0x1F4A7, 0x1F525...0x1F525,
                    0x1FAB0...0x1FABF, 0x2600...0x2604, 0x2614...0x2614, 0x26A1...0x26A1, 0x2744...0x2744,
                    0x26C4...0x26C5, 0x2B50...0x2B50]),
        (.food, [0x1F336...0x1F336, 0x1F33D...0x1F33D, 0x1F345...0x1F37F, 0x1F32D...0x1F32F, 0x1F942...0x1F944,
                 0x1F950...0x1F96F, 0x1F9C0...0x1F9C0, 0x1F9C2...0x1F9CB, 0x1FAD0...0x1FAD9, 0x2615...0x2615]),
        (.travel, [0x1F30D...0x1F310, 0x1F301...0x1F301, 0x1F303...0x1F307, 0x1F309...0x1F309, 0x1F30B...0x1F30C,
                   0x1F3CD...0x1F3CE, 0x1F3D4...0x1F3DF, 0x1F3E0...0x1F3F0, 0x1F492...0x1F492, 0x1F5FB...0x1F5FF,
                   0x1F680...0x1F6A8, 0x1F6B2...0x1F6B2, 0x1F6D5...0x1F6DF, 0x1F6E0...0x1F6EC, 0x1F6F0...0x1F6FC,
                   0x26E9...0x26F2, 0x26F4...0x26F5, 0x26FA...0x26FA, 0x26FD...0x26FD, 0x2708...0x2708, 0x2693...0x2693]),
        (.objects, [0x1F451...0x1F45F, 0x1F488...0x1F48A, 0x1F48D...0x1F48E, 0x1F4A1...0x1F4A1, 0x1F4A3...0x1F4A3,
                    0x1F4B0...0x1F4B0, 0x1F4B3...0x1F4B8, 0x1F4BA...0x1F4F2, 0x1F4F7...0x1F4FF, 0x1F50B...0x1F517,
                    0x1F526...0x1F52E, 0x1F5A5...0x1F5FA, 0x1F6AA...0x1F6AA, 0x1F6BD...0x1F6BF, 0x1F6C1...0x1F6C5,
                    0x1F6CB...0x1F6CF, 0x1F6D2...0x1F6D2, 0x1F302...0x1F302, 0x1F3FA...0x1F3FA, 0x1F9E2...0x1F9FF,
                    0x1FA70...0x1FA7C, 0x1FA84...0x1FAAF, 0x231A...0x231B, 0x2328...0x2328, 0x23F0...0x23F3,
                    0x2692...0x2699, 0x26CF...0x26CF, 0x26D1...0x26D1, 0x26D3...0x26D3, 0x2702...0x2702,
                    0x2709...0x2709, 0x260E...0x260E, 0x270F...0x270F, 0x2712...0x2712])
    ]

    /// The category of `glyph`; never `.recent`.
    static func category(of glyph: String) -> EmojiPickerCategory {
        guard let value = glyph.unicodeScalars.first(where: { $0.value != 0xFE0F })?.value else { return .symbols }
        for (category, list) in ranges where list.contains(where: { $0.contains(value) }) { return category }
        return .symbols
    }

    /// Catalogue glyphs per category, in catalogue order.
    static let catalogueGroups: [EmojiPickerCategory: [String]] = {
        var groups: [EmojiPickerCategory: [String]] = [:]
        for candidate in EmojiSearch.catalogue { groups[category(of: candidate.glyph), default: []].append(candidate.glyph) }
        return groups
    }()
}

/// One block of the picker grid: a category, the recents or the search results.
struct EmojiPickerSection: Identifiable, Equatable {
    let id: String
    let title: String
    let symbol: String
    let glyphs: [String]

    static let resultsID = "results"

    /// Search results for a non-empty query; otherwise the recents followed by every non-empty category.
    static func sections(recents: [String], query: String) -> [EmojiPickerSection] {
        if !query.trimmingCharacters(in: .whitespaces).isEmpty {
            let found = EmojiSearch.search(query, recents: recents, limit: 240)
            return found.isEmpty ? [] : [EmojiPickerSection(id: resultsID, title: L10n.tr("Sonuçlar"), symbol: "magnifyingglass", glyphs: found)]
        }
        var result: [EmojiPickerSection] = []
        if !recents.isEmpty {
            let category = EmojiPickerCategory.recent
            result.append(EmojiPickerSection(id: category.rawValue, title: category.title, symbol: category.symbol, glyphs: recents))
        }
        for category in EmojiPickerCategory.catalogueCategories {
            guard let glyphs = EmojiPickerCategory.catalogueGroups[category], !glyphs.isEmpty else { continue }
            result.append(EmojiPickerSection(id: category.rawValue, title: category.title, symbol: category.symbol, glyphs: glyphs))
        }
        return result
    }
}

/// Arrow-key movement over the sectioned grid.
enum EmojiPickerNavigation {
    enum Direction { case left, right, up, down }
    struct Position: Equatable { var section: Int; var index: Int }

    static func move(from position: Position?, _ direction: Direction, in sections: [EmojiPickerSection], columns: Int) -> Position? {
        let valid = sections.indices.filter { !sections[$0].glyphs.isEmpty }
        guard let first = valid.first, columns > 0 else { return nil }
        guard let position, sections.indices.contains(position.section),
              sections[position.section].glyphs.indices.contains(position.index) else {
            return Position(section: first, index: 0)
        }
        let count = sections[position.section].glyphs.count
        let previous = valid.last { $0 < position.section }
        let next = valid.first { $0 > position.section }
        switch direction {
        case .left:
            if position.index > 0 { return Position(section: position.section, index: position.index - 1) }
            if let previous { return Position(section: previous, index: sections[previous].glyphs.count - 1) }
        case .right:
            if position.index < count - 1 { return Position(section: position.section, index: position.index + 1) }
            if let next { return Position(section: next, index: 0) }
        case .down:
            if position.index + columns < count { return Position(section: position.section, index: position.index + columns) }
            if position.index / columns < (count - 1) / columns { return Position(section: position.section, index: count - 1) }
            if let next { return Position(section: next, index: min(position.index % columns, sections[next].glyphs.count - 1)) }
        case .up:
            if position.index >= columns { return Position(section: position.section, index: position.index - columns) }
            if let previous {
                let last = sections[previous].glyphs.count - 1
                return Position(section: previous, index: min((last / columns) * columns + position.index % columns, last))
            }
        }
        return position
    }
}
