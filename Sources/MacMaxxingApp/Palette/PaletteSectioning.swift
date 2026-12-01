import Foundation
import MacMaxxingCore

/// Groups the merged palette rows under section captions. Groups are ordered by the first appearance of
/// their caption and keep the row order inside; the flattened list is what arrow-key navigation walks.
enum PaletteSectioning {
    struct Section: Equatable {
        let title: String
        let commands: [PaletteCommand]

        static func == (lhs: Section, rhs: Section) -> Bool {
            lhs.title == rhs.title && lhs.commands.map(\.id) == rhs.commands.map(\.id)
        }
    }

    static func title(for command: PaletteCommand) -> String {
        if let section = command.section, !section.isEmpty { return section }
        if command.id == "calculator" { return L10n.tr("Hesap") }
        if command.id.hasPrefix("window-") { return L10n.tr("Pencereler") }
        return L10n.tr("Komutlar")
    }

    static func group(_ commands: [PaletteCommand]) -> [Section] {
        var order: [String] = []
        var buckets: [String: [PaletteCommand]] = [:]
        for command in commands {
            let title = title(for: command)
            if buckets[title] == nil { order.append(title) }
            buckets[title, default: []].append(command)
        }
        return order.map { Section(title: $0, commands: buckets[$0] ?? []) }
    }

    /// Rows in the order they are drawn.
    static func flatten(_ sections: [Section]) -> [PaletteCommand] { sections.flatMap(\.commands) }
}

/// Case, diacritic and Turkish dotted/dotless-i insensitive folding shared by the palette searches.
enum PaletteTextFolding {
    static func fold(_ text: String) -> String {
        let replaced = text
            .replacingOccurrences(of: "İ", with: "i")
            .replacingOccurrences(of: "ı", with: "i")
            .replacingOccurrences(of: "I", with: "i")
        return replaced.folding(options: [.caseInsensitive, .diacriticInsensitive],
                                locale: Locale(identifier: "en_US_POSIX"))
    }
}
