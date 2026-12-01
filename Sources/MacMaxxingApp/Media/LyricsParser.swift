import Foundation

/// Zaman etiketli (LRC) bir söz satırı.
struct LyricLine: Equatable, Sendable, Identifiable {
    let id: Int
    let time: TimeInterval
    let text: String
}

/// LRC biçimini ayrıştıran saf yardımcılar; ağ ve arayüzden bağımsızdır.
enum LyricsParser {
    /// `[mm:ss.xx]` ve `[mm:ss]` etiketlerini okur. Bir satırda birden çok etiket olabilir
    /// (`[00:10.00][00:50.00]nakarat`); her etiket ayrı satır olur. `[ar:..]` gibi meta etiketleri ve
    /// boş satırlar atlanır. Sonuç zamana göre sıralıdır.
    static func parseSynced(_ lrc: String) -> [LyricLine] {
        var entries: [(time: TimeInterval, text: String)] = []
        for rawLine in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(rawLine).drop(while: { $0 == " " || $0 == "\t" })
            var times: [TimeInterval] = []
            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                guard let time = timestamp(tag) else { break }
                times.append(time)
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }
            let text = rest.trimmingCharacters(in: .whitespaces)
            for time in times { entries.append((time, text)) }
        }
        let sorted = entries.enumerated().sorted {
            $0.element.time != $1.element.time ? $0.element.time < $1.element.time : $0.offset < $1.offset
        }
        return sorted.enumerated().map { LyricLine(id: $0.offset, time: $0.element.element.time, text: $0.element.element.text) }
    }

    /// `mm:ss`, `mm:ss.xx` veya `mm:ss:xx`; meta etiketleri (`ar:`) için nil.
    static func timestamp(_ tag: Substring) -> TimeInterval? {
        let parts = tag.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              let minutes = Int(parts[0]), minutes >= 0 else { return nil }
        var secondsText = String(parts[1])
        if parts.count == 3 { secondsText += "." + parts[2] }
        guard secondsText.first?.isNumber == true, let seconds = Double(secondsText),
              seconds >= 0, seconds < 100 else { return nil }
        return Double(minutes) * 60 + seconds
    }

    /// Düz sözler: boş satırlar korunur, uçlardaki boşluklar atılır.
    static func parsePlain(_ text: String) -> [String] {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines
    }

    /// `time` anında vurgulanacak satır: başlamış son satır; ilk satırdan önce nil.
    static func currentIndex(in lines: [LyricLine], at time: TimeInterval) -> Int? {
        guard let first = lines.first, time >= first.time else { return nil }
        var low = 0, high = lines.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lines[mid].time <= time { low = mid } else { high = mid - 1 }
        }
        return low
    }
}
