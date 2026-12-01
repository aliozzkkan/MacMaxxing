import MacMaxxingCore
import Foundation

/// Display strings for a parsed entry (preview chip, palette row).
enum QuickEntryPresentation {
    static func symbol(_ kind: QuickEntryKind) -> String {
        kind == .event ? "calendar.badge.plus" : "checklist"
    }

    static func kindTitle(_ kind: QuickEntryKind) -> String {
        kind == .event ? L10n.tr("Takvime ekle") : L10n.tr("Anımsatıcı ekle")
    }

    /// "Yarın 15:00–16:00", "Cum 13 Kas · Tüm gün", nil for an undated reminder.
    static func whenText(_ entry: QuickEntry, now: Date, calendar: Calendar, locale: Locale) -> String? {
        guard let start = entry.start else { return nil }
        let day = dayText(start, now: now, calendar: calendar, locale: locale)
        if entry.isAllDay {
            return entry.kind == .event ? "\(day) · \(L10n.tr("Tüm gün"))" : day
        }
        let time = timeFormatter(calendar: calendar, locale: locale)
        var text = "\(day) \(time.string(from: start))"
        if entry.kind == .event, let end = entry.end { text += "–\(time.string(from: end))" }
        return text
    }

    /// When, list and place joined for the second preview line.
    static func detailText(_ entry: QuickEntry, now: Date, calendar: Calendar, locale: Locale) -> String {
        var parts: [String] = []
        if let when = whenText(entry, now: now, calendar: calendar, locale: locale) {
            parts.append(when)
        } else if entry.kind == .reminder {
            parts.append(L10n.tr("Tarihsiz"))
        }
        if let list = entry.listName { parts.append("#\(list)") }
        if let place = entry.location { parts.append("@\(place)") }
        return parts.joined(separator: " · ")
    }

    private static func dayText(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return L10n.tr("Bugün") }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return L10n.tr("Yarın")
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEE d MMM")
        return formatter.string(from: date)
    }

    private static func timeFormatter(calendar: Calendar, locale: Locale) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("jm")
        return formatter
    }
}
