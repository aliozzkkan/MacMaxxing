import Foundation

/// What a package script reaches for, found without running it.
public struct ScriptUsage: Equatable, Sendable {
    public var capabilities: Set<String>
    public var hosts: Set<String>
    public var usesDynamicHostAccess: Bool
    public var usesDynamicFetchURL: Bool

    public init(
        capabilities: Set<String> = [],
        hosts: Set<String> = [],
        usesDynamicHostAccess: Bool = false,
        usesDynamicFetchURL: Bool = false
    ) {
        self.capabilities = capabilities
        self.hosts = hosts
        self.usesDynamicHostAccess = usesDynamicHostAccess
        self.usesDynamicFetchURL = usesDynamicFetchURL
    }
}

/// A small hand-written tokenizer (not a regex: comments and string contents must be skipped).
///
/// Recognised forms:
/// - `host.call("cap", …)` and `host.on("cap", …)`; the first argument may also be a variable that a
///   single `var|let|const NAME = "cap"` declaration pins down. Anything else is dynamic host access.
/// - `host.a.b.method(` names capability `a.b`.
/// - `fetch("https://host/…")` / `host.fetch(…)` names a network host; a non-literal URL is dynamic.
/// - `host[` is dynamic host access.
public enum WidgetScriptStaticAnalyzer {
    private enum Token: Equatable {
        case identifier(String)
        case punctuation(Character)
        case string(String)
    }

    public static func analyze(_ source: String) -> ScriptUsage {
        let tokens = tokenize(source)
        let constants = stringConstants(in: tokens)
        var usage = ScriptUsage()

        /// The literal (or pinned constant) that the argument starting at `index` stands for.
        func resolve(_ index: Int) -> String? {
            guard index < tokens.count else { return nil }
            switch tokens[index] {
            case .string(let value):
                return value
            case .identifier(let name):
                guard let value = constants[name] else { return nil }
                // The name must stand alone as the argument, not start an expression such as `NAME + x`.
                if index + 1 < tokens.count, case .punctuation(let next) = tokens[index + 1], next != "," && next != ")" {
                    return nil
                }
                return value
            case .punctuation:
                return nil
            }
        }

        func noteFetch(argumentIndex: Int) {
            guard let url = resolve(argumentIndex), let host = httpsHost(of: url) else {
                usage.usesDynamicFetchURL = true
                return
            }
            usage.hosts.insert(host)
        }

        for index in tokens.indices {
            guard case .identifier(let name) = tokens[index] else { continue }
            let afterDot = index > 0 && tokens[index - 1] == .punctuation(".")
            if name == "fetch", !afterDot {
                if index + 1 < tokens.count, tokens[index + 1] == .punctuation("(") {
                    noteFetch(argumentIndex: index + 2)
                }
                continue
            }
            guard name == "host", !afterDot, index + 1 < tokens.count else { continue }

            if tokens[index + 1] == .punctuation("[") {
                usage.usesDynamicHostAccess = true
                continue
            }
            guard tokens[index + 1] == .punctuation("."),
                  index + 2 < tokens.count,
                  case .identifier(let member) = tokens[index + 2] else { continue }
            let opensCall = index + 3 < tokens.count && tokens[index + 3] == .punctuation("(")

            switch member {
            case "call", "on":
                guard opensCall else { usage.usesDynamicHostAccess = true; continue }
                if let capability = resolve(index + 4) {
                    usage.capabilities.insert(capability)
                } else {
                    usage.usesDynamicHostAccess = true
                }
            case "fetch":
                guard opensCall else { usage.usesDynamicFetchURL = true; continue }
                noteFetch(argumentIndex: index + 4)
            default:
                var names = [member]
                var cursor = index + 3
                while cursor + 1 < tokens.count,
                      tokens[cursor] == .punctuation("."),
                      case .identifier(let next) = tokens[cursor + 1] {
                    names.append(next)
                    cursor += 2
                }
                if cursor < tokens.count, tokens[cursor] == .punctuation("("), names.count >= 2 {
                    usage.capabilities.insert(names.dropLast().joined(separator: "."))
                }
            }
        }
        return usage
    }

    // MARK: Helpers

    /// `var|let|const NAME = "literal"`; a name declared twice with different values is left out.
    private static func stringConstants(in tokens: [Token]) -> [String: String] {
        var values: [String: String] = [:]
        var ambiguous = Set<String>()
        guard tokens.count >= 4 else { return values }
        for index in 0..<(tokens.count - 3) {
            guard case .identifier(let keyword) = tokens[index], ["var", "let", "const"].contains(keyword),
                  case .identifier(let name) = tokens[index + 1],
                  tokens[index + 2] == .punctuation("="),
                  case .string(let value) = tokens[index + 3] else { continue }
            if let existing = values[name], existing != value { ambiguous.insert(name) }
            values[name] = value
        }
        for name in ambiguous { values[name] = nil }
        return values
    }

    private static func httpsHost(of url: String) -> String? {
        let prefix = "https://"
        guard url.hasPrefix(prefix) else { return nil }
        let host = url.dropFirst(prefix.count).prefix { !"/?#:".contains($0) }.lowercased()
        guard !host.isEmpty,
              host.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "." || $0 == "-" })
        else { return nil }
        return host
    }

    private static func isIdentifierScalar(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "_" || scalar == "$" || CharacterSet.alphanumerics.contains(scalar)
    }

    private static func tokenize(_ source: String) -> [Token] {
        let chars = Array(source.unicodeScalars)
        var tokens: [Token] = []
        var index = 0

        /// Whether a `/` here begins a regular expression rather than a division.
        func slashStartsRegex() -> Bool {
            guard let last = tokens.last else { return true }
            switch last {
            case .string: return false
            case .identifier(let name): return ["return", "typeof", "case", "in", "of", "else"].contains(name)
            case .punctuation(let c): return c != ")" && c != "]" && c != "}"
            }
        }

        while index < chars.count {
            let c = chars[index]
            if c.properties.isWhitespace { index += 1; continue }

            if c == "/", index + 1 < chars.count, chars[index + 1] == "/" {
                while index < chars.count, chars[index] != "\n" { index += 1 }
                continue
            }
            if c == "/", index + 1 < chars.count, chars[index + 1] == "*" {
                index += 2
                while index + 1 < chars.count, !(chars[index] == "*" && chars[index + 1] == "/") { index += 1 }
                index = min(index + 2, chars.count)
                continue
            }
            if c == "/", slashStartsRegex() {
                index += 1
                var inClass = false
                while index < chars.count, chars[index] != "\n" {
                    if chars[index] == "\\" { index += 2; continue }
                    if chars[index] == "[" {
                        inClass = true
                    } else if chars[index] == "]" {
                        inClass = false
                    } else if chars[index] == "/", !inClass {
                        index += 1
                        break
                    }
                    index += 1
                }
                tokens.append(.punctuation("/"))
                continue
            }
            if c == "\"" || c == "'" || c == "`" {
                var value = String.UnicodeScalarView()
                index += 1
                while index < chars.count, chars[index] != c {
                    if chars[index] == "\\", index + 1 < chars.count {
                        value.append(chars[index + 1])
                        index += 2
                        continue
                    }
                    if chars[index] == "\n", c != "`" { break }
                    value.append(chars[index])
                    index += 1
                }
                index += 1
                tokens.append(.string(String(value)))
                continue
            }
            if isIdentifierScalar(c) {
                var name = String.UnicodeScalarView()
                while index < chars.count, isIdentifierScalar(chars[index]) {
                    name.append(chars[index])
                    index += 1
                }
                tokens.append(.identifier(String(name)))
                continue
            }
            tokens.append(.punctuation(Character(c)))
            index += 1
        }
        return tokens
    }
}
