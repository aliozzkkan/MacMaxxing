import Foundation
import MacMaxxingCore
import SwiftUI

/// Opt-in Markdown for a recipe `text` node (`"markdown": true`, kit version 2).
///
/// A deliberately small subset, drawn as simple styled lines: inline styles (`**bold**`, `*italic*`,
/// `` `code` ``, `~~strike~~`), headings (bold lines), bullet and numbered lists, block quotes, fenced
/// code and rules. Links are never active (the text stays, the destination is dropped), images show
/// their alt text only, and HTML is not interpreted. Long sources are cut, so a note cannot make a
/// tile expensive to draw.
public enum ComponentKitMarkdown {
    public static let maximumCharacters = 20_000
    public static let maximumLines = 400

    /// The styled text for `source`; never throws, never contains a link or an image.
    public static func attributed(_ source: String) -> AttributedString {
        var output = AttributedString()
        var inFence: (marker: Character, length: Int)?
        var previousBlank = false
        var lineCount = 0
        let text = source.count > maximumCharacters ? String(source.prefix(maximumCharacters)) : source
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)

        func appendLine(_ line: AttributedString) {
            if lineCount > 0 { output.append(AttributedString("\n")) }
            output.append(line)
            lineCount += 1
        }

        for substring in lines {
            guard lineCount < maximumLines else { break }
            let raw = String(substring)
            if let fence = inFence {
                if let closing = fenceMarker(raw), closing.marker == fence.marker, closing.length >= fence.length, closing.isClosing {
                    inFence = nil
                } else {
                    appendLine(code(raw))
                }
                previousBlank = false
                continue
            }
            if let opening = fenceMarker(raw) {
                inFence = (opening.marker, opening.length)
                previousBlank = false
                continue
            }
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                // One blank line between blocks is enough.
                if !previousBlank, lineCount > 0 { appendLine(AttributedString("")) }
                previousBlank = true
                continue
            }
            previousBlank = false
            let indent = String(repeating: "  ", count: min(3, leadingSpaces(raw) / 2))
            if isRule(trimmed) {
                appendLine(AttributedString("────────"))
            } else if let heading = headingText(trimmed) {
                appendLine(strong(inline(heading)))
            } else if let bullet = bulletText(trimmed) {
                appendLine(AttributedString(indent + "• ") + inline(bullet))
            } else if let (number, item) = numberedText(trimmed) {
                appendLine(AttributedString(indent + number + " ") + inline(item))
            } else if trimmed.hasPrefix(">") {
                var quote = inline(String(trimmed.drop { $0 == ">" || $0 == " " }))
                quote.inlinePresentationIntent = [.emphasized]
                appendLine(AttributedString("▎ ") + quote)
            } else {
                appendLine(inline(trimmed))
            }
        }
        return output
    }

    /// Inline styles of one line with links and images removed.
    static func inline(_ line: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false,
            interpretedSyntax: .inlineOnly,
            failurePolicy: .returnPartiallyParsedIfPossible
        )
        guard var parsed = try? AttributedString(markdown: line, options: options) else { return AttributedString(line) }
        for run in parsed.runs where run.link != nil || run.imageURL != nil {
            parsed[run.range].link = nil
            parsed[run.range].imageURL = nil
        }
        return parsed
    }

    private static func strong(_ text: AttributedString) -> AttributedString {
        var text = text
        for run in text.runs {
            var intent = run.inlinePresentationIntent ?? []
            intent.insert(.stronglyEmphasized)
            text[run.range].inlinePresentationIntent = intent
        }
        return text
    }

    private static func code(_ line: String) -> AttributedString {
        var text = AttributedString(line.isEmpty ? " " : line)
        text.inlinePresentationIntent = [.code]
        return text
    }

    private static func leadingSpaces(_ line: String) -> Int {
        var count = 0
        for character in line {
            if character == " " { count += 1 } else if character == "\t" { count += 2 } else { break }
        }
        return count
    }

    /// A line that opens or closes a fence: three or more backticks or tildes. `isClosing` means
    /// nothing follows the marker (an opening fence may carry a language name).
    private static func fenceMarker(_ line: String) -> (marker: Character, length: Int, isClosing: Bool)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let length = trimmed.prefix { $0 == first }.count
        guard length >= 3 else { return nil }
        let rest = trimmed.dropFirst(length).trimmingCharacters(in: .whitespaces)
        // A backtick fence's info string cannot contain a backtick (that is inline code).
        if first == "`", rest.contains("`") { return nil }
        return (first, length, rest.isEmpty)
    }

    private static func isRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.filter { $0 != " " }
        guard stripped.count >= 3, let first = stripped.first, "-*_".contains(first) else { return false }
        return stripped.allSatisfy { $0 == first }
    }

    private static func headingText(_ trimmed: String) -> String? {
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), trimmed.count > hashes, trimmed[trimmed.index(trimmed.startIndex, offsetBy: hashes)] == " " else { return nil }
        let title = trimmed.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : title
    }

    private static func bulletText(_ trimmed: String) -> String? {
        guard let first = trimmed.first, "-*+".contains(first), trimmed.count > 1,
              trimmed[trimmed.index(after: trimmed.startIndex)] == " " else { return nil }
        let item = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        // `- [ ]` and `- [x]` task items keep their box.
        if item.hasPrefix("[ ] ") { return "☐ " + item.dropFirst(4) }
        if item.hasPrefix("[x] ") || item.hasPrefix("[X] ") { return "☑ " + item.dropFirst(4) }
        return item
    }

    private static func numberedText(_ trimmed: String) -> (String, String)? {
        let digits = trimmed.prefix { $0.isNumber && $0.isASCII }
        guard (1...9).contains(digits.count) else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " else { return nil }
        return (String(digits) + String(mark), rest.dropFirst(2).trimmingCharacters(in: .whitespaces))
    }
}

/// Markdown note text as one block of styled lines. `ComponentKitMarkdownText` is the recipe node;
/// this public form is for host windows that show the same preview.
public struct WidgetMarkdownText: View {
    private let source: String
    private let size: CGFloat
    private let opacity: Double

    public init(source: String, size: CGFloat = 12, opacity: Double = 0.88) {
        self.source = source
        self.size = size
        self.opacity = opacity
    }

    public var body: some View {
        Text(ComponentKitMarkdown.attributed(source))
            .widgetFont(size: size, weight: .regular, design: .default)
            .lineSpacing(1)
            .foregroundStyle(WidgetInk.fg(opacity))
            .tint(WidgetInk.fg(opacity))
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .textSelection(.disabled)
    }
}

struct ComponentKitMarkdownText: View {
    let source: String
    let style: WidgetTextStyle

    var body: some View {
        WidgetMarkdownText(
            source: source,
            size: ComponentKitText.pointSize(for: style),
            opacity: style == .caption ? 0.46 : (style == .body ? 0.78 : 0.96)
        )
    }
}
