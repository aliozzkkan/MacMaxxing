import Foundation

/// Turns spoken commands ("yeni satır", "virgül", "new line", …) into punctuation and line breaks.
///
/// Line commands (new line / new paragraph) are replaced wherever they stand. Punctuation commands are only
/// replaced at the end of a phrase, so ordinary words such as "nokta atışı" or "a period of time" survive:
/// the end of the text, the word before another command, or a command the recognizer itself closed with punctuation.
enum DictationTextProcessor {
    private enum Command {
        case newLine, paragraph, period, comma, question

        var isLineBreak: Bool { self == .newLine || self == .paragraph }

        var text: String {
            switch self {
            case .newLine: return "\n"
            case .paragraph: return "\n\n"
            case .period: return "."
            case .comma: return ","
            case .question: return "?"
            }
        }
    }

    private static let phrases: [(words: [String], command: Command)] = [
        (["yeni", "paragraf"], .paragraph), (["new", "paragraph"], .paragraph),
        (["yeni", "satir"], .newLine), (["new", "line"], .newLine),
        (["soru", "isareti"], .question), (["question", "mark"], .question),
        (["nokta"], .period), (["period"], .period),
        (["virgul"], .comma), (["comma"], .comma)
    ]

    private static let marks = CharacterSet(charactersIn: ".,!?;:…")

    static func process(_ text: String, enabled: Bool, locale: Locale = .current) -> String {
        guard enabled else { return text }
        let tokens = text.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard !tokens.isEmpty else { return text }
        let keys = tokens.map(key(of:))

        var output = ""
        var capitalizeNext = false
        var spaceBefore = false
        var index = 0
        while index < tokens.count {
            if let (command, length) = match(keys, at: index) {
                let closedByRecognizer = tokens[index + length - 1].unicodeScalars.last.map { marks.contains($0) } ?? false
                let eligible = command.isLineBreak || closedByRecognizer
                    || index + length >= tokens.count || match(keys, at: index + length) != nil
                if eligible {
                    apply(command, to: &output)
                    capitalizeNext = command != .comma
                    spaceBefore = !command.isLineBreak
                    index += length
                    continue
                }
            }
            var word = tokens[index]
            if capitalizeNext, let first = word.first {
                word = String(first).uppercased(with: locale) + word.dropFirst()
            }
            capitalizeNext = false
            if !output.isEmpty && spaceBefore { output += " " }
            output += word
            spaceBefore = true
            index += 1
        }
        return output.trimmingCharacters(in: CharacterSet(charactersIn: " "))
    }

    private static func apply(_ command: Command, to output: inout String) {
        while output.hasSuffix(" ") { output.removeLast() }
        if command.isLineBreak {
            output += command.text
            return
        }
        if let last = output.unicodeScalars.last, marks.contains(last) {
            // The recognizer already added a mark ("merhaba, nokta"): the spoken command wins.
            if output.hasSuffix(command.text) { return }
            output.removeLast()
        }
        output += command.text
    }

    private static func match(_ keys: [String], at index: Int) -> (Command, Int)? {
        for phrase in phrases where index + phrase.words.count <= keys.count {
            if Array(keys[index..<(index + phrase.words.count)]) == phrase.words {
                return (phrase.command, phrase.words.count)
            }
        }
        return nil
    }

    /// Lowercase, accent-free word without the marks the recognizer attached.
    private static func key(of token: String) -> String {
        token.trimmingCharacters(in: marks)
            .replacingOccurrences(of: "ı", with: "i")
            .replacingOccurrences(of: "İ", with: "i")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}
