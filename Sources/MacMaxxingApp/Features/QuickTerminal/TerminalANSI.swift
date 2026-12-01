import Foundation

enum TerminalColor: Equatable, Sendable {
    /// 0...7 normal, 8...15 bright.
    case ansi(Int)
    case rgb(UInt8, UInt8, UInt8)
}

struct TerminalStyle: Equatable, Sendable {
    var foreground: TerminalColor?
    var background: TerminalColor?
    var bold = false
    var dim = false
    var italic = false
    var underline = false

    static let plain = TerminalStyle()
}

enum TerminalEvent: Equatable, Sendable {
    case text(String, TerminalStyle)
    case lineFeed
    case carriageReturn
    case backspace
    case tab
    /// `ESC [ K`: 0 = cursor to end, 1 = start to cursor, 2 = whole line.
    case eraseLine(Int)
    /// The program switched to the alternate screen (full-screen programs such as vim or top).
    case alternateScreen
}

/// Incremental ANSI reader. Colours and bold are kept as styles; every other escape sequence is
/// consumed and dropped. A sequence cut in half by a chunk boundary continues in the next `feed`.
struct TerminalANSIParser: Equatable {
    private enum Mode: Equatable {
        case normal
        case escape
        case csi
        case osc
        case oscEscape
        /// `ESC ( B` and friends: swallow exactly one more character.
        case skipOne
    }

    private var mode = Mode.normal
    private var parameters = ""
    private var style = TerminalStyle.plain
    private var pending = ""
    private static let maxSequenceLength = 256

    var currentStyle: TerminalStyle { style }

    mutating func feed(_ text: String) -> [TerminalEvent] {
        var events: [TerminalEvent] = []
        func flush(_ pending: inout String, _ style: TerminalStyle) {
            if !pending.isEmpty { events.append(.text(pending, style)); pending = "" }
        }
        for scalar in text.unicodeScalars {
            switch mode {
            case .normal:
                switch scalar.value {
                case 0x1B:
                    flush(&pending, style)
                    mode = .escape
                case 0x0A:
                    flush(&pending, style); events.append(.lineFeed)
                case 0x0D:
                    flush(&pending, style); events.append(.carriageReturn)
                case 0x08:
                    flush(&pending, style); events.append(.backspace)
                case 0x09:
                    flush(&pending, style); events.append(.tab)
                case 0x00...0x1F, 0x7F:
                    break // bell and other control characters
                default:
                    pending.unicodeScalars.append(scalar)
                }
            case .escape:
                switch scalar {
                case "[": mode = .csi; parameters = ""
                case "]": mode = .osc
                case "(", ")", "*", "+", "#": mode = .skipOne
                default: mode = .normal // two-character sequences such as ESC 7, ESC =, ESC M
                }
            case .csi:
                if (0x40...0x7E).contains(scalar.value) {
                    finishCSI(final: Character(scalar), events: &events)
                    mode = .normal
                } else if parameters.count < Self.maxSequenceLength {
                    parameters.unicodeScalars.append(scalar)
                } else {
                    mode = .normal
                }
            case .osc:
                if scalar.value == 0x07 { mode = .normal }
                else if scalar.value == 0x1B { mode = .oscEscape }
            case .oscEscape:
                mode = scalar == "\\" ? .normal : .osc
            case .skipOne:
                mode = .normal
            }
        }
        flush(&pending, style)
        return events
    }

    private mutating func finishCSI(final: Character, events: inout [TerminalEvent]) {
        switch final {
        case "m":
            applySGR(parameters)
        case "K":
            events.append(.eraseLine(Int(parameters) ?? 0))
        case "h" where parameters.hasPrefix("?"):
            let modes = parameters.dropFirst().split(separator: ";").compactMap { Int($0) }
            if !Set(modes).isDisjoint(with: [47, 1047, 1049]) { events.append(.alternateScreen) }
        default:
            break // cursor movement, screen erase, scrolling regions, mode switches
        }
        parameters = ""
    }

    private mutating func applySGR(_ raw: String) {
        let codes = raw.isEmpty ? [0] : raw.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
        var index = 0
        while index < codes.count {
            let code = codes[index]
            switch code {
            case 0: style = .plain
            case 1: style.bold = true
            case 2: style.dim = true
            case 3: style.italic = true
            case 4: style.underline = true
            case 22: style.bold = false; style.dim = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 30...37: style.foreground = .ansi(code - 30)
            case 90...97: style.foreground = .ansi(code - 90 + 8)
            case 39: style.foreground = nil
            case 40...47: style.background = .ansi(code - 40)
            case 100...107: style.background = .ansi(code - 100 + 8)
            case 49: style.background = nil
            case 38, 48:
                let (color, used) = Self.extendedColor(codes, from: index + 1)
                if code == 38 { style.foreground = color } else { style.background = color }
                index += used
            default: break
            }
            index += 1
        }
    }

    /// `5;n` (palette) or `2;r;g;b` after a 38 or 48. Returns the colour and how many codes it used.
    private static func extendedColor(_ codes: [Int], from start: Int) -> (TerminalColor?, Int) {
        guard start < codes.count else { return (nil, 0) }
        if codes[start] == 5, start + 1 < codes.count { return (paletteColor(codes[start + 1]), 2) }
        if codes[start] == 2, start + 3 < codes.count {
            func byte(_ value: Int) -> UInt8 { UInt8(min(max(value, 0), 255)) }
            return (.rgb(byte(codes[start + 1]), byte(codes[start + 2]), byte(codes[start + 3])), 4)
        }
        return (nil, codes[start] == 5 ? 1 : 0)
    }

    static func paletteColor(_ index: Int) -> TerminalColor? {
        switch index {
        case 0..<16: return .ansi(index)
        case 16..<232:
            let value = index - 16
            func level(_ step: Int) -> UInt8 { step == 0 ? 0 : UInt8(55 + step * 40) }
            return .rgb(level(value / 36), level((value / 6) % 6), level(value % 6))
        case 232..<256:
            let grey = UInt8(8 + (index - 232) * 10)
            return .rgb(grey, grey, grey)
        default: return nil
        }
    }
}

/// Decodes a byte stream as UTF-8 without breaking a character that is split across two reads.
struct TerminalUTF8Decoder: Equatable {
    private var carry: [UInt8] = []

    mutating func decode(_ data: Data) -> String {
        let bytes = carry + [UInt8](data)
        carry = []
        var cut = bytes.count
        var continuation = 0
        var index = bytes.count - 1
        while index >= 0, continuation < 4 {
            let byte = bytes[index]
            if byte & 0b1100_0000 == 0b1000_0000 { continuation += 1; index -= 1; continue }
            let needed = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            if needed > continuation + 1 { cut = index }
            break
        }
        carry = Array(bytes[cut...])
        return String(decoding: bytes[..<cut], as: UTF8.self)
    }
}

/// Visible lines of a command's output: capped, with carriage-return overwrite and line erase.
struct TerminalTranscript: Equatable {
    struct Cell: Equatable {
        var character: Character
        var style: TerminalStyle
    }
    struct Run: Equatable {
        var text: String
        var style: TerminalStyle
    }

    static let maxLines = 5_000
    static let maxLineLength = 8_000
    static let tabWidth = 8

    private(set) var lines: [[Cell]] = [[]]
    private(set) var cursor = 0
    private(set) var droppedLines = 0
    private(set) var sawAlternateScreen = false
    private var parser = TerminalANSIParser()
    private var decoder = TerminalUTF8Decoder()

    var isEmpty: Bool { lines.count == 1 && lines[0].isEmpty }

    mutating func append(_ data: Data) {
        append(decoder.decode(data))
    }

    mutating func append(_ text: String) {
        guard !sawAlternateScreen else { return }
        apply(parser.feed(text))
    }

    /// A line the app itself writes (command echo, notices); it always starts on a fresh line.
    mutating func appendNotice(_ text: String, style: TerminalStyle) {
        if !(lines.last?.isEmpty ?? true) { newLine() }
        cursor = 0
        for character in text { put(character, style: style) }
        newLine()
    }

    mutating func clear() {
        self = TerminalTranscript()
    }

    mutating func apply(_ events: [TerminalEvent]) {
        for event in events {
            switch event {
            case let .text(text, style):
                for character in text { put(character, style: style) }
            case .lineFeed:
                newLine()
            case .carriageReturn:
                cursor = 0
            case .backspace:
                cursor = max(0, cursor - 1)
            case .tab:
                let target = (cursor / Self.tabWidth + 1) * Self.tabWidth
                while cursor < target { put(" ", style: .plain) }
            case .eraseLine(let mode):
                let last = lines.count - 1
                switch mode {
                case 1:
                    for index in 0..<min(cursor, lines[last].count) { lines[last][index].character = " " }
                case 2:
                    lines[last].removeAll()
                default:
                    if cursor < lines[last].count { lines[last].removeSubrange(cursor...) }
                }
            case .alternateScreen:
                sawAlternateScreen = true
                return
            }
        }
    }

    /// Plain text of everything still in the buffer.
    var plainText: String {
        var out = lines.map { String($0.map(\.character)) }
        while out.count > 1, out.last?.isEmpty == true { out.removeLast() }
        return out.joined(separator: "\n")
    }

    /// Cells of a line grouped into equally styled runs.
    static func runs(of line: [Cell]) -> [Run] {
        var runs: [Run] = []
        for cell in line {
            if var last = runs.last, last.style == cell.style {
                last.text.append(cell.character)
                runs[runs.count - 1] = last
            } else {
                runs.append(Run(text: String(cell.character), style: cell.style))
            }
        }
        return runs
    }

    private mutating func put(_ character: Character, style: TerminalStyle) {
        let last = lines.count - 1
        if cursor < lines[last].count {
            lines[last][cursor] = Cell(character: character, style: style)
        } else if lines[last].count < Self.maxLineLength {
            while lines[last].count < cursor, lines[last].count < Self.maxLineLength {
                lines[last].append(Cell(character: " ", style: .plain))
            }
            lines[last].append(Cell(character: character, style: style))
        }
        cursor = min(cursor + 1, Self.maxLineLength)
    }

    private mutating func newLine() {
        lines.append([])
        cursor = 0
        if lines.count > Self.maxLines {
            let excess = lines.count - Self.maxLines
            lines.removeFirst(excess)
            droppedLines += excess
        }
    }
}
