import Foundation

/// Offline natural-language parser for the calendar quick-add field (Turkish and English).
/// Pure: everything it needs (clock, calendar, locale) is passed in.
enum QuickEntryParser {
    static func parse(_ text: String, now: Date, calendar: Calendar, locale: Locale) -> QuickEntry? {
        var engine = QuickEntryParseEngine(text: text, now: now, calendar: calendar, locale: locale)
        return engine.run()
    }

    /// True when the text itself opens with a reminder cue ("hatırlat", "remind me", "todo", "-", "[ ]").
    /// Used by the command palette, which only reacts to such queries (or a leading "+").
    static func startsWithReminderCue(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if QuickEntryParseEngine.bulletPrefixLength(in: trimmed) > 0 { return true }
        guard let first = trimmed.split(whereSeparator: { $0.isWhitespace }).first else { return false }
        let norm = QuickEntryParseEngine.normalize(String(first))
        return norm.hasPrefix("hatirlat") || norm.hasPrefix("animsat") || norm == "remind"
            || norm == "todo" || norm == "to-do" || norm == "reminder" || norm.hasPrefix("yapilacak")
    }
}

// MARK: - Engine

private struct QToken {
    let text: String
    let norm: String
    var consumed = false
}

private enum DateSpec {
    case day(Date)
    case weekday(Int, strict: Bool, nextWeek: Bool)
}

private enum Period {
    case morning, noon, afternoon, evening, night

    var defaultHour: Int {
        switch self {
        case .morning: return 9
        case .noon: return 12
        case .afternoon: return 15
        case .evening: return 19
        case .night: return 22
        }
    }

    /// Hour on a 24h clock for a number spoken after the period word ("akşam 8" -> 20).
    func hour24(_ spoken: Int) -> Int {
        switch self {
        case .morning: return spoken
        case .noon: return spoken < 11 ? spoken + 12 : spoken
        case .afternoon: return spoken < 12 ? spoken + 12 : spoken
        case .evening:
            if spoken == 12 { return 24 }
            return spoken < 12 ? spoken + 12 : spoken
        case .night:
            if spoken == 12 { return 24 }
            return (6...11).contains(spoken) ? spoken + 12 : spoken
        }
    }
}

private enum DurationUnit {
    case minutes, hours, days, weeks
}

private struct ClockMatch {
    var hour: Int
    var minute: Int?
    var ampm: String?
    var suffix: String?
}

struct QuickEntryParseEngine {
    private var tokens: [QToken]
    private let now: Date
    private let calendar: Calendar
    private let monthFirstSlash: Bool
    private let nowStart: Date

    private var hadCue = false
    private var listName: String?
    private var location: String?
    private var dateSpec: DateSpec?
    private var dateTokenIndexes = Set<Int>()
    private var timeMinutes: Int?
    private var endMinutes: Int?
    private var defaultTimeMinutes: Int?
    private var durationSeconds: Double?
    private var durationTokenIndexes: [Int] = []
    private var relativeSeconds: Double?

    init(text: String, now: Date, calendar: Calendar, locale: Locale) {
        self.now = now
        self.calendar = calendar
        self.nowStart = calendar.startOfDay(for: now)
        self.monthFirstSlash = locale.region?.identifier == "US"
        var source = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bullet = Self.bulletPrefixLength(in: source)
        if bullet > 0 {
            hadCue = true
            source = String(source.dropFirst(bullet))
        }
        source = source.replacingOccurrences(
            of: #"(\d(?:am|pm)?)\s*[-–—]\s*(\d)"#, with: "$1-$2", options: .regularExpression
        )
        tokens = source.split(whereSeparator: { $0.isWhitespace }).map {
            let raw = String($0)
            return QToken(text: raw, norm: Self.normalize(raw))
        }
    }

    // MARK: Normalisation helpers

    static func bulletPrefixLength(in text: String) -> Int {
        guard let range = text.range(of: #"^(?:[-*•]\s*)?(?:\[\s*\]\s*)?"#, options: .regularExpression) else { return 0 }
        return text.distance(from: range.lowerBound, to: range.upperBound)
    }

    static func normalize(_ raw: String) -> String {
        let folded = QuickEntryText.fold(raw)
        return folded.trimmingCharacters(in: CharacterSet(charactersIn: ",;!?:()\"“”"))
    }

    private static let regexLock = NSLock()
    nonisolated(unsafe) private static var regexCache: [String: NSRegularExpression] = [:]

    /// Whole-string match; returns the capture groups (nil for groups that did not participate).
    private static func match(_ pattern: String, _ text: String) -> [String?]? {
        regexLock.lock()
        let cached = regexCache[pattern]
        regexLock.unlock()
        // Anchored so alternations backtrack until the whole token is matched.
        guard let expression = cached ?? (try? NSRegularExpression(pattern: "\\A(?:\(pattern))\\z")) else { return nil }
        if cached == nil {
            regexLock.lock(); regexCache[pattern] = expression; regexLock.unlock()
        }
        let ns = text as NSString
        guard let found = expression.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              found.range.location == 0, found.range.length == ns.length else { return nil }
        return (1..<max(found.numberOfRanges, 1)).map { index in
            let range = found.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
    }

    // MARK: Token helpers

    private func free(_ index: Int) -> Bool {
        index >= 0 && index < tokens.count && !tokens[index].consumed
    }

    private func norm(_ index: Int) -> String? {
        index >= 0 && index < tokens.count ? tokens[index].norm : nil
    }

    private mutating func consume(_ indexes: Int...) {
        for index in indexes where index >= 0 && index < tokens.count { tokens[index].consumed = true }
    }

    private mutating func consumeRange(_ range: ClosedRange<Int>) {
        for index in range { consume(index) }
    }

    /// Eats a directly preceding "on" ("on friday").
    private mutating func consumeLeadingOn(before index: Int) {
        if free(index - 1), tokens[index - 1].norm == "on" { consume(index - 1) }
    }

    // MARK: Run

    mutating func run() -> QuickEntry? {
        guard !tokens.isEmpty else { return nil }
        scanCues()
        scanListAndLocation()
        scanDurations()
        scanRanges()
        scanDates()
        scanTimes()
        scanStandalonePeriods()

        let resolved = resolveSchedule()
        if resolved.start == nil {
            // A bare duration ("45 dk") is not a schedule; give the words back to the title.
            for index in durationTokenIndexes { tokens[index].consumed = false }
        }
        let title = cleanedTitle()
        guard !title.isEmpty else { return nil }

        let kind: QuickEntryKind = hadCue ? .reminder : (resolved.start != nil ? .event : .reminder)
        var end: Date?
        if kind == .event, let start = resolved.start {
            end = resolved.end ?? start.addingTimeInterval(3600)
        }
        return QuickEntry(
            kind: kind, title: title, start: resolved.start, end: end,
            isAllDay: resolved.allDay, listName: listName, location: location
        )
    }

    // MARK: Pass 0 - cue words

    private mutating func scanCues() {
        var i = 0
        while i < tokens.count {
            defer { i += 1 }
            guard free(i) else { continue }
            let n = tokens[i].norm
            if n.hasPrefix("hatirlat") || n.hasPrefix("animsat") {
                hadCue = true
                consume(i)
                if free(i + 1), ["misin", "misiniz", "musun", "musunuz"].contains(tokens[i + 1].norm) { consume(i + 1) }
                if free(i - 1), tokens[i - 1].norm == "bana" { consume(i - 1) }
            } else if n == "remind", free(i + 1), tokens[i + 1].norm == "me" {
                hadCue = true
                consume(i, i + 1)
                if free(i + 2), ["to", "about", "that"].contains(tokens[i + 2].norm) { consume(i + 2) }
            } else if ["todo", "to-do", "reminder", "yapilacak", "yapilacaklar"].contains(n) {
                hadCue = true
                consume(i)
            }
        }
    }

    // MARK: Pass 1 - #list and @place

    private static let listKeys: Set<String> = ["liste", "list", "takvim", "calendar"]

    private mutating func scanListAndLocation() {
        var i = 0
        while i < tokens.count {
            defer { i += 1 }
            guard free(i) else { continue }
            let text = tokens[i].text
            if text.hasPrefix("#"), text.count > 1 {
                if let (value, last) = readValue(first: String(text.dropFirst()), at: i, firstIndex: i), listName == nil {
                    listName = value
                    consumeRange(i...last)
                }
            } else if text.hasPrefix("@"), text.count > 1 {
                if let (value, last) = readValue(first: String(text.dropFirst()), at: i, firstIndex: i), location == nil {
                    location = value
                    consumeRange(i...last)
                }
            } else if text.hasSuffix(":"), Self.listKeys.contains(QuickEntryText.fold(String(text.dropLast()))), free(i + 1) {
                if let (value, last) = readValue(first: tokens[i + 1].text, at: i + 1, firstIndex: i), listName == nil {
                    listName = value
                    consumeRange(i...last)
                }
            } else if let colon = text.firstIndex(of: ":"), text.distance(from: text.startIndex, to: colon) > 0,
                      Self.listKeys.contains(QuickEntryText.fold(String(text[..<colon]))),
                      text.index(after: colon) < text.endIndex {
                let rest = String(text[text.index(after: colon)...])
                if let (value, last) = readValue(first: rest, at: i, firstIndex: i), listName == nil {
                    listName = value
                    consumeRange(i...last)
                }
            }
        }
    }

    /// Reads a (possibly quoted, multi-word) value starting with `first`, which lives in token `at`.
    /// Returns the value and the index of the last token used.
    private func readValue(first: String, at index: Int, firstIndex: Int) -> (String, Int)? {
        let openers: Set<Character> = ["\"", "“"]
        let closers: Set<Character> = ["\"", "”"]
        var value = first
        var last = index
        if let head = value.first, openers.contains(head) {
            value.removeFirst()
            var cursor = index
            while !(value.last.map(closers.contains) ?? false) {
                cursor += 1
                guard cursor < tokens.count, !tokens[cursor].consumed else { break }
                value += " " + tokens[cursor].text
                last = cursor
            }
            if let tail = value.last, closers.contains(tail) { value.removeLast() }
        }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: ",.;!?\"“” ").union(.whitespaces))
        return value.isEmpty ? nil : (value, last)
    }

    // MARK: Pass 2 - durations and relative offsets

    private static let unitWords: [String: DurationUnit] = [
        "dk": .minutes, "dak": .minutes, "dakika": .minutes, "dakikalik": .minutes, "min": .minutes,
        "mins": .minutes, "minute": .minutes, "minutes": .minutes,
        "saat": .hours, "saatlik": .hours, "h": .hours, "hr": .hours, "hrs": .hours, "hour": .hours, "hours": .hours,
        "gun": .days, "day": .days, "days": .days,
        "hafta": .weeks, "week": .weeks, "weeks": .weeks
    ]

    private static let numberWords: [String: Double] = [
        "bir": 1, "iki": 2, "uc": 3, "dort": 4, "bes": 5, "alti": 6, "yedi": 7, "sekiz": 8, "dokuz": 9,
        "yirmi": 20, "otuz": 30, "kirk": 40, "elli": 50,
        "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "ten": 10, "fifteen": 15, "twenty": 20, "thirty": 30
    ]

    /// Count + unit at `index`; returns (count, unit, tokens used).
    private func countAndUnit(at index: Int) -> (Double, DurationUnit, Int)? {
        guard free(index) else { return nil }
        let n = tokens[index].norm
        if let g = Self.match(#"(\d+(?:[.,]\d+)?)(dk|dak|dakika|min|mins|minute|minutes|saat|h|hr|hrs|hour|hours)"#, n),
           let number = g[0], let unitText = g[1], let value = Double(number.replacingOccurrences(of: ",", with: ".")),
           let unit = Self.unitWords[unitText] {
            return (value, unit, 1)
        }
        guard free(index + 1), let unit = Self.unitWords[tokens[index + 1].norm] else {
            return nil
        }
        if n == "yarim" || n == "half", unit == .hours { return (0.5, .hours, 2) }
        if Self.match(#"\d+(?:[.,]\d+)?"#, n) != nil, let value = Double(n.replacingOccurrences(of: ",", with: ".")) {
            return (value, unit, 2)
        }
        if let value = Self.numberWords[n] { return (value, unit, 2) }
        if n == "an" || n == "a", let before = norm(index - 1), ["in", "for", "after"].contains(before), unit == .hours || unit == .minutes {
            return (1, unit, 2)
        }
        return nil
    }

    private mutating func scanDurations() {
        var i = 0
        while i < tokens.count {
            guard let (total, unit, used) = countAndUnit(at: i) else { i += 1; continue }
            var seconds = Self.seconds(total, unit)
            var cursor = i + used
            var lastUnit = unit
            // "1 saat 30 dk"
            while lastUnit == .hours, let (more, moreUnit, moreUsed) = countAndUnit(at: cursor), moreUnit == .minutes {
                seconds += Self.seconds(more, moreUnit)
                cursor += moreUsed
                lastUnit = moreUnit
            }
            let after = norm(cursor).flatMap { free(cursor) ? $0 : nil }
            let before = norm(i - 1).flatMap { free(i - 1) ? $0 : nil }
            let relativeAfter = after.map { ["sonra", "sonrasi", "later"].contains($0) } ?? false
            let relativeBefore = before.map { ["in", "after"].contains($0) } ?? false
            let forBefore = before == "for"

            if (relativeAfter || relativeBefore) {
                if unit == .days || unit == .weeks {
                    let days = Int((seconds / 86400).rounded())
                    if dateSpec == nil, let date = calendar.date(byAdding: .day, value: days, to: nowStart) {
                        dateSpec = .day(date)
                        consumeRange(i...(cursor - 1))
                        consume(relativeAfter ? cursor : i - 1)
                        dateTokenIndexes.insert(i)
                    }
                } else if relativeSeconds == nil {
                    relativeSeconds = seconds
                    consumeRange(i...(cursor - 1))
                    consume(relativeAfter ? cursor : i - 1)
                }
            } else if unit != .days && unit != .weeks, durationSeconds == nil {
                durationSeconds = seconds
                consumeRange(i...(cursor - 1))
                durationTokenIndexes.append(contentsOf: Array(i...(cursor - 1)))
                if forBefore { consume(i - 1); durationTokenIndexes.append(i - 1) }
            }
            i = max(cursor, i + 1)
        }
    }

    private static func seconds(_ value: Double, _ unit: DurationUnit) -> Double {
        switch unit {
        case .minutes: return value * 60
        case .hours: return value * 3600
        case .days: return value * 86400
        case .weeks: return value * 7 * 86400
        }
    }

    // MARK: Clocks

    private func clock(_ n: String) -> ClockMatch? {
        guard let g = Self.match(#"(\d{1,2})(?:[:.](\d{2}))?(am|pm)?(?:'(\p{L}+))?"#, n), let h = g[0].flatMap({ Int($0) }) else { return nil }
        return ClockMatch(hour: h, minute: g[1].flatMap { Int($0) }, ampm: g[2], suffix: g[3])
    }

    private static func ampmWord(_ n: String) -> String? {
        switch n {
        case "am", "a.m", "a.m.": return "am"
        case "pm", "p.m", "p.m.": return "pm"
        default: return nil
        }
    }

    /// Minutes since midnight (may be 1440 + for "24:xx" carry), or nil if the clock is not valid.
    private func minutes(hour: Int, minute: Int?, ampm: String?) -> Int? {
        let m = minute ?? 0
        guard m < 60 else { return nil }
        if let ampm {
            guard (1...12).contains(hour) else { return nil }
            var h = hour
            if ampm == "pm", h < 12 { h += 12 }
            if ampm == "am", h == 12 { h = 0 }
            return h * 60 + m
        }
        guard hour <= 24, hour < 24 || m == 0 else { return nil }
        return hour * 60 + m
    }

    // MARK: Pass 3 - time ranges ("14-15", "14:00-15:30")

    private mutating func scanRanges() {
        for i in tokens.indices where free(i) && timeMinutes == nil {
            guard let g = Self.match(#"(\d{1,2})(?:[:.](\d{2}))?-(\d{1,2})(?:[:.](\d{2}))?(am|pm)?(?:'(\p{L}+))?"#, tokens[i].norm),
                  let h1 = g[0].flatMap({ Int($0) }), let h2 = g[2].flatMap({ Int($0) }) else { continue }
            let ampm = g[4]
            guard let start = minutes(hour: h1, minute: g[1].flatMap { Int($0) }, ampm: ampm),
                  let end = minutes(hour: h2, minute: g[3].flatMap { Int($0) }, ampm: ampm),
                  end > start else { continue }
            timeMinutes = start
            endMinutes = end
            consume(i)
            if free(i - 1), ["saat", "at", "from", "between"].contains(tokens[i - 1].norm) { consume(i - 1) }
            if free(i + 1), ["arasi", "arasinda"].contains(tokens[i + 1].norm) { consume(i + 1) }
        }
    }

    // MARK: Pass 4 - dates

    private static let weekdayNames: [(String, Int)] = [
        ("pazartesi", 2), ("cumartesi", 7), ("carsamba", 4), ("persembe", 5), ("sali", 3), ("cuma", 6), ("pazar", 1)
    ]
    private static let englishWeekdays: [String: Int] = [
        "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7, "sunday": 1,
        "tue": 3, "tues": 3, "wed": 4, "thu": 5, "thur": 5, "thurs": 5, "fri": 6
    ]
    private static let weekdaySuffixes: Set<String> = ["a", "e", "ya", "ye", "da", "de", "ta", "te", "gunu"]

    private static let turkishMonths: [(String, Int)] = [
        ("ocak", 1), ("subat", 2), ("mart", 3), ("nisan", 4), ("mayis", 5), ("haziran", 6),
        ("temmuz", 7), ("agustos", 8), ("eylul", 9), ("ekim", 10), ("kasim", 11), ("aralik", 12)
    ]
    private static let englishMonths: [String: Int] = [
        "january": 1, "february": 2, "march": 3, "april": 4, "may": 5, "june": 6, "july": 7, "august": 8,
        "september": 9, "october": 10, "november": 11, "december": 12,
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "sept": 9,
        "oct": 10, "nov": 11, "dec": 12
    ]
    private static let monthSuffixes: Set<String> = ["a", "e", "da", "de", "ta", "te", "dan", "den", "tan", "ten"]

    private static func weekday(_ n: String) -> Int? {
        if let value = englishWeekdays[n] { return value }
        let parts = n.split(separator: "'", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let core = parts[0]
        if parts.count == 2 {
            guard let hit = weekdayNames.first(where: { $0.0 == core }) else { return nil }
            return hit.1
        }
        for (name, value) in weekdayNames where core.hasPrefix(name) {
            let rest = String(core.dropFirst(name.count))
            if rest.isEmpty || weekdaySuffixes.contains(rest) { return value }
        }
        return nil
    }

    private static func month(_ n: String) -> Int? {
        if let value = englishMonths[n] { return value }
        let parts = n.split(separator: "'", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let core = parts[0]
        if parts.count == 2 { return turkishMonths.first(where: { $0.0 == core })?.1 }
        for (name, value) in turkishMonths where core.hasPrefix(name) {
            let rest = String(core.dropFirst(name.count))
            if rest.isEmpty || monthSuffixes.contains(rest) { return value }
        }
        return nil
    }

    private static func dayNumber(_ n: String) -> Int? {
        guard let g = match(#"(\d{1,2})(?:st|nd|rd|th|\.)?"#, n), let value = g[0].flatMap({ Int($0) }),
              (1...31).contains(value) else { return nil }
        return value
    }

    private static func period(_ n: String) -> Period? {
        switch n {
        case "sabah", "morning": return .morning
        case "ogle", "oglen", "noon": return .noon
        case "aksam", "evening": return .evening
        case "gece", "night": return .night
        case "afternoon": return .afternoon
        default: return nil
        }
    }

    /// Period word at `index` and how many tokens it uses ("öğleden sonra" is two).
    private func periodWord(at index: Int) -> (Period, Int)? {
        guard free(index) else { return nil }
        let n = tokens[index].norm
        if n == "ogleden", free(index + 1), tokens[index + 1].norm == "sonra" { return (.afternoon, 2) }
        if let period = Self.period(n) { return (period, 1) }
        return nil
    }

    private func makeDate(year: Int, month: Int, day: Int) -> Date? {
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        guard let date = calendar.date(from: components) else { return nil }
        let back = calendar.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return calendar.startOfDay(for: date)
    }

    /// Month/day without a year: this year, or next year when this year's date already passed.
    private func inferredDate(month: Int, day: Int) -> Date? {
        let year = calendar.component(.year, from: now)
        if let date = makeDate(year: year, month: month, day: day), date >= nowStart { return date }
        return makeDate(year: year + 1, month: month, day: day)
    }

    private mutating func setDate(_ date: Date, consuming range: ClosedRange<Int>) {
        dateSpec = .day(date)
        consumeRange(range)
        for index in range { dateTokenIndexes.insert(index) }
        consumeLeadingOn(before: range.lowerBound)
    }

    private mutating func scanDates() {
        var i = 0
        while i < tokens.count {
            defer { i += 1 }
            guard free(i), dateSpec == nil else { continue }
            if scanNumericDate(at: i) || scanMonthNameDate(at: i) || scanWordDate(at: i) { continue }
        }
    }

    private mutating func scanNumericDate(at i: Int) -> Bool {
        let n = tokens[i].norm
        if let g = Self.match(#"(\d{4})-(\d{1,2})-(\d{1,2})"#, n),
           let y = g[0].flatMap({ Int($0) }), let m = g[1].flatMap({ Int($0) }), let d = g[2].flatMap({ Int($0) }),
           let date = makeDate(year: y, month: m, day: d) {
            setDate(date, consuming: i...i)
            return true
        }
        guard let g = Self.match(#"(\d{1,2})([./-])(\d{1,2})(?:\2(\d{2}|\d{4}))?(?:'(\p{L}+))?"#, n),
              let a = g[0].flatMap({ Int($0) }), let sep = g[1], let b = g[2].flatMap({ Int($0) }) else { return false }
        let yearText = g[3]
        let suffix = g[4]
        if sep == "-", yearText == nil { return false }
        if yearText == nil, suffix != nil, ["da", "de", "ta", "te"].contains(suffix ?? ""), sep == "." { return false }
        let explicitYear = yearText.flatMap { Int($0) }.map { $0 < 100 ? 2000 + $0 : $0 }
        let order: [(day: Int, month: Int)] = (sep == "/" && monthFirstSlash) ? [(b, a), (a, b)] : [(a, b), (b, a)]
        for candidate in order where (1...12).contains(candidate.month) && (1...31).contains(candidate.day) {
            let date = explicitYear.flatMap { makeDate(year: $0, month: candidate.month, day: candidate.day) }
                ?? (explicitYear == nil ? inferredDate(month: candidate.month, day: candidate.day) : nil)
            if let date {
                setDate(date, consuming: i...i)
                return true
            }
        }
        return false
    }

    private mutating func scanMonthNameDate(at i: Int) -> Bool {
        let n = tokens[i].norm
        let dayIndex: Int
        let monthIndex: Int
        let day: Int
        let month: Int
        if let d = Self.dayNumber(n) {
            // "12 kasım", "12th of november"
            var j = i + 1
            if free(j), tokens[j].norm == "of" { j += 1 }
            guard free(j), let m = Self.month(tokens[j].norm) else { return false }
            dayIndex = i; monthIndex = j; day = d; month = m
        } else if let m = Self.month(n) {
            // "nov 12", "kasım 12"
            guard free(i + 1), let d = Self.dayNumber(tokens[i + 1].norm) else { return false }
            dayIndex = i + 1; monthIndex = i; day = d; month = m
        } else {
            return false
        }
        let last = max(dayIndex, monthIndex)
        let first = min(dayIndex, monthIndex)
        var lastUsed = last
        var date: Date?
        if free(last + 1), let g = Self.match(#"((?:19|20|21)\d{2})"#, tokens[last + 1].norm), let year = g[0].flatMap({ Int($0) }) {
            date = makeDate(year: year, month: month, day: day)
            lastUsed = last + 1
        } else {
            date = inferredDate(month: month, day: day)
        }
        guard let date else { return false }
        setDate(date, consuming: first...lastUsed)
        return true
    }

    private mutating func scanWordDate(at i: Int) -> Bool {
        let n = tokens[i].norm
        func today() -> Date { nowStart }
        func offset(_ days: Int) -> Date { calendar.date(byAdding: .day, value: days, to: nowStart) ?? nowStart }

        switch n {
        case "bugun", "today":
            setDate(today(), consuming: i...i); return true
        case "tonight":
            setDate(today(), consuming: i...i)
            defaultTimeMinutes = Period.evening.defaultHour * 60
            return true
        case "yarin", "yarina", "tomorrow", "tmrw", "tmr":
            setDate(offset(1), consuming: i...i); return true
        case "overmorrow":
            setDate(offset(2), consuming: i...i); return true
        default:
            break
        }
        if (n == "obur" || n == "ertesi"), free(i + 1), ["gun", "gune", "gunu"].contains(tokens[i + 1].norm) {
            setDate(offset(2), consuming: i...(i + 1)); return true
        }
        if n == "day", free(i + 1), tokens[i + 1].norm == "after", free(i + 2), tokens[i + 2].norm == "tomorrow" {
            setDate(offset(2), consuming: i...(i + 2)); return true
        }
        // "bu akşam", "this evening"
        if n == "bu" || n == "this", periodWord(at: i + 1) != nil {
            setDate(today(), consuming: i...i)
            return true
        }
        // "haftaya", "gelecek hafta", "next week" [weekday]
        var weekWordsEnd: Int?
        if n == "haftaya" { weekWordsEnd = i }
        else if ["gelecek", "onumuzdeki", "next"].contains(n), free(i + 1), ["hafta", "week"].contains(tokens[i + 1].norm) { weekWordsEnd = i + 1 }
        if let end = weekWordsEnd {
            if free(end + 1), let wd = Self.weekday(tokens[end + 1].norm) {
                dateSpec = .weekday(wd, strict: false, nextWeek: true)
                consumeRange(i...(end + 1))
                for index in i...(end + 1) { dateTokenIndexes.insert(index) }
                consumeFollowingDay(after: end + 1)
            } else {
                setDate(offset(7), consuming: i...end)
            }
            return true
        }
        // "gelecek salı", "next tuesday", "bu cuma", "this friday", plain "cuma"
        if ["gelecek", "onumuzdeki", "next", "bu", "this"].contains(n), free(i + 1), let wd = Self.weekday(tokens[i + 1].norm) {
            let strict = !(n == "bu" || n == "this")
            dateSpec = .weekday(wd, strict: strict, nextWeek: false)
            consumeRange(i...(i + 1))
            for index in i...(i + 1) { dateTokenIndexes.insert(index) }
            consumeLeadingOn(before: i)
            consumeFollowingDay(after: i + 1)
            return true
        }
        if let wd = Self.weekday(n) {
            dateSpec = .weekday(wd, strict: false, nextWeek: false)
            consume(i)
            dateTokenIndexes.insert(i)
            consumeLeadingOn(before: i)
            consumeFollowingDay(after: i)
            return true
        }
        return false
    }

    /// "cuma günü" - the trailing "günü" belongs to the date.
    private mutating func consumeFollowingDay(after index: Int) {
        if free(index + 1), ["gunu", "gun"].contains(tokens[index + 1].norm) {
            consume(index + 1)
            dateTokenIndexes.insert(index + 1)
        }
    }

    // MARK: Pass 5 - times

    private mutating func scanTimes() {
        var i = 0
        while i < tokens.count {
            defer { i += 1 }
            guard free(i), timeMinutes == nil else { continue }
            if scanPeriodTime(at: i) || scanSaatTime(at: i) || scanNamedTime(at: i) || scanStandaloneClock(at: i) { continue }
        }
    }

    private static let timeSuffixes: Set<String> = ["da", "de", "ta", "te"]

    /// Reads a clock at `index` that may be a bare number; applies a following "buçuk" / "pm".
    /// Returns the minutes and the last token index used.
    private func readClock(at index: Int, allowBare: Bool, period: Period? = nil) -> (Int, Int)? {
        guard free(index), let c = clock(tokens[index].norm) else { return nil }
        if let suffix = c.suffix, !Self.timeSuffixes.contains(suffix) { return nil }
        var last = index
        var ampm = c.ampm
        var minute = c.minute
        if ampm == nil, free(index + 1), let word = Self.ampmWord(tokens[index + 1].norm) {
            ampm = word
            last = index + 1
        }
        if minute == nil, ampm == nil, free(index + 1), tokens[index + 1].norm == "bucuk" {
            minute = 30
            last = index + 1
        }
        let isBare = c.minute == nil && c.ampm == nil && c.suffix == nil && last == index
        if isBare && !allowBare { return nil }
        var hour = c.hour
        if let period, ampm == nil {
            let adjusted = period.hour24(hour)
            if adjusted == 24 {
                guard let total = minutes(hour: 24, minute: 0, ampm: nil) else { return nil }
                return (total + (minute ?? 0), last)
            }
            hour = adjusted
        }
        guard let total = minutes(hour: hour, minute: minute, ampm: ampm) else { return nil }
        return (total, last)
    }

    private mutating func scanPeriodTime(at i: Int) -> Bool {
        guard let (period, used) = periodWord(at: i) else { return false }
        var j = i + used
        if free(j), ["saat", "at"].contains(tokens[j].norm) { j += 1 }
        guard let (total, last) = readClock(at: j, allowBare: true, period: period) else { return false }
        timeMinutes = total
        consumeRange(i...last)
        return true
    }

    private mutating func scanSaatTime(at i: Int) -> Bool {
        guard ["saat", "at"].contains(tokens[i].norm) else { return false }
        guard let (total, last) = readClock(at: i + 1, allowBare: true) else { return false }
        timeMinutes = total
        consumeRange(i...last)
        return true
    }

    private mutating func scanNamedTime(at i: Int) -> Bool {
        switch tokens[i].norm {
        case "noon": timeMinutes = 12 * 60
        case "midnight": timeMinutes = 24 * 60
        default: return false
        }
        consume(i)
        if free(i - 1), ["at", "saat"].contains(tokens[i - 1].norm) { consume(i - 1) }
        return true
    }

    private mutating func scanStandaloneClock(at i: Int) -> Bool {
        guard let c = clock(tokens[i].norm) else { return false }
        let hasMarker = c.minute != nil || c.ampm != nil || c.suffix != nil
        let nextIsAmPm = free(i + 1) && Self.ampmWord(tokens[i + 1].norm) != nil
        guard hasMarker || nextIsAmPm else { return false }
        guard let (total, last) = readClock(at: i, allowBare: true) else { return false }
        timeMinutes = total
        consumeRange(i...last)
        return true
    }

    // MARK: Pass 6 - period words after a date ("yarın akşam")

    private mutating func scanStandalonePeriods() {
        guard timeMinutes == nil else { return }
        for i in tokens.indices {
            guard let (period, used) = periodWord(at: i), dateTokenIndexes.contains(i - 1) else { continue }
            if period == .noon && tokens[i].norm == "ogle" { continue }
            defaultTimeMinutes = period.defaultHour * 60
            consumeRange(i...(i + used - 1))
            return
        }
    }

    // MARK: Composition

    private func resolveDay(_ spec: DateSpec) -> Date {
        switch spec {
        case .day(let date):
            return date
        case .weekday(let weekday, let strict, let nextWeek):
            let todayWeekday = calendar.component(.weekday, from: nowStart)
            if nextWeek {
                let weekStart = calendar.dateInterval(of: .weekOfYear, for: nowStart)?.start ?? nowStart
                let offset = (weekday - calendar.firstWeekday + 7) % 7
                return calendar.date(byAdding: .day, value: 7 + offset, to: weekStart) ?? nowStart
            }
            var delta = (weekday - todayWeekday + 7) % 7
            if strict && delta == 0 { delta = 7 }
            return calendar.date(byAdding: .day, value: delta, to: nowStart) ?? nowStart
        }
    }

    private func moment(_ day: Date, minutes total: Int) -> Date {
        calendar.date(byAdding: .minute, value: total, to: day) ?? day
    }

    private func resolveSchedule() -> (start: Date?, end: Date?, allDay: Bool) {
        if let relative = relativeSeconds {
            let raw = now.addingTimeInterval(relative).timeIntervalSinceReferenceDate
            let start = Date(timeIntervalSinceReferenceDate: (raw / 60).rounded(.down) * 60)
            return (start, start.addingTimeInterval(durationSeconds ?? 3600), false)
        }
        let time = timeMinutes ?? defaultTimeMinutes
        let day = dateSpec.map(resolveDay)
        if let time {
            var base = day ?? nowStart
            var start = moment(base, minutes: time)
            if start < now {
                if dateSpec == nil {
                    base = calendar.date(byAdding: .day, value: 1, to: base) ?? base
                } else if case .weekday(_, false, false) = dateSpec!, calendar.isDate(base, inSameDayAs: nowStart) {
                    base = calendar.date(byAdding: .day, value: 7, to: base) ?? base
                }
                start = moment(base, minutes: time)
            }
            let end: Date
            if let endMinutes {
                var candidate = moment(base, minutes: endMinutes)
                if candidate <= start { candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate }
                end = candidate
            } else {
                end = start.addingTimeInterval(durationSeconds ?? 3600)
            }
            return (start, end, false)
        }
        if let day {
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
            return (day, next, true)
        }
        return (nil, nil, false)
    }

    // MARK: Title

    private static let trailingConnectors: Set<String> = ["on", "at", "in", "by", "for", "of", "to", "the", "until", "till", "from", "saat"]
    private static let leadingConnectors: Set<String> = ["to", "and"]

    private func cleanedTitle() -> String {
        let edge = CharacterSet(charactersIn: ",;:-–—").union(.whitespacesAndNewlines)
        var words = tokens.filter { !$0.consumed }.map(\.text)
        func trimmed() -> String { words.joined(separator: " ").trimmingCharacters(in: edge) }
        words = trimmed().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        while let last = words.last, Self.trailingConnectors.contains(QuickEntryText.fold(last).trimmingCharacters(in: edge)) {
            words.removeLast()
        }
        while let first = words.first, Self.leadingConnectors.contains(QuickEntryText.fold(first).trimmingCharacters(in: edge)) {
            words.removeFirst()
        }
        return trimmed()
    }
}
