import Foundation

enum QuickEntryKind: Equatable, Sendable {
    case event
    case reminder
}

/// Result of parsing one line of free text: what to create and when.
///
/// - Events: `start`/`end` are set; `isAllDay` events carry the day's start and the exclusive end (next day start).
/// - Reminders: `start` is the due date (`isAllDay` means "date only, no time"); `end` is always nil.
struct QuickEntry: Equatable, Sendable {
    var kind: QuickEntryKind
    var title: String
    var start: Date?
    var end: Date?
    var isAllDay: Bool
    var listName: String?
    var location: String?
}

enum QuickEntryText {
    /// Lower-cased, diacritic-free form used for every comparison (Turkish dotted/dotless i included).
    static func fold(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "İ", with: "i")
            .replacingOccurrences(of: "I", with: "i")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "`", with: "'")
            .replacingOccurrences(of: "´", with: "'")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "—", with: "-")
        result = result.lowercased().replacingOccurrences(of: "ı", with: "i")
        return result.folding(options: [.diacriticInsensitive], locale: nil)
    }
}

extension Notification.Name {
    /// Posted on the main actor after a quick entry was saved to Calendar or Reminders.
    static let quickEntryDidSave = Notification.Name("MacMaxxing.quickEntryDidSave")
}
