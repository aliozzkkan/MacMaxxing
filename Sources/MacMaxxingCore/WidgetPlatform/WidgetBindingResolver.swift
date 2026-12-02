import Foundation

/// Resolves `{{state.a.b}}` and `{{t.key}}` placeholders in view recipes.
public enum WidgetBindingResolver {
    public static func string(_ template: String, state: JSONValue, locale: [String: String]) -> String {
        var result = ""
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            result += rest[..<open.lowerBound]
            let afterOpen = rest[open.upperBound...]
            guard let close = afterOpen.range(of: "}}") else {
                result += rest[open.lowerBound...]
                return result
            }
            let path = afterOpen[..<close.lowerBound].trimmingCharacters(in: .whitespaces)
            result += resolve(path, state: state, locale: locale)
            rest = afterOpen[close.upperBound...]
        }
        result += rest
        return result
    }

    /// Reads a dotted path such as `state.cpu.value` (the `state.` prefix is optional).
    public static func value(_ path: String, state: JSONValue) -> JSONValue? {
        var trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("{{"), trimmed.hasSuffix("}}") {
            trimmed = String(trimmed.dropFirst(2).dropLast(2)).trimmingCharacters(in: .whitespaces)
        }
        if trimmed == "state" { return state }
        if trimmed.hasPrefix("state.") { trimmed = String(trimmed.dropFirst("state.".count)) }
        guard !trimmed.isEmpty else { return nil }
        var current = state
        for component in trimmed.split(separator: ".", omittingEmptySubsequences: false) {
            switch current {
            case .object(let object):
                guard let next = object[String(component)] else { return nil }
                current = next
            case .array(let array):
                guard let index = Int(component), array.indices.contains(index) else { return nil }
                current = array[index]
            default:
                return nil
            }
        }
        return current
    }

    public static func truthy(_ path: String, state: JSONValue) -> Bool {
        guard let resolved = value(path, state: state) else { return false }
        switch resolved {
        case .null: return false
        case .bool(let flag): return flag
        case .number(let number): return number != 0
        case .string(let text): return !text.isEmpty
        case .array(let array): return !array.isEmpty
        case .object(let object): return !object.isEmpty
        }
    }

    private static func resolve(_ path: String, state: JSONValue, locale: [String: String]) -> String {
        if path.hasPrefix("t.") {
            let text = locale[String(path.dropFirst(2))] ?? ""
            // A locale value may embed state placeholders (a per-language percent format such as "%{{state.volume}}").
            return text.contains("{{") ? string(text, state: state, locale: [:]) : text
        }
        guard let resolved = value(path, state: state) else { return "" }
        switch resolved {
        case .null: return ""
        case .bool(let flag): return flag ? "true" : "false"
        case .number(let number): return format(number)
        case .string(let text): return text
        case .array, .object: return ""
        }
    }

    /// Whole numbers drop the fraction; others keep at most two digits, in the app language.
    /// Non-finite numbers render empty rather than "NaN" or "∞".
    static func format(_ number: Double) -> String {
        guard number.isFinite else { return "" }
        let formatter = cachedFormatter(for: L10n.currentLocale)
        return formatter.string(from: NSNumber(value: number)) ?? String(number)
    }

    /// One formatter per locale: building a `NumberFormatter` for every placeholder is slow.
    private static let formatters = LockedValue<[String: NumberFormatter]>([:])

    private static func cachedFormatter(for locale: Locale) -> NumberFormatter {
        formatters.withLock { formatters in
            cachedFormatter(for: locale, in: &formatters)
        }
    }

    private static func cachedFormatter(for locale: Locale, in formatters: inout [String: NumberFormatter]) -> NumberFormatter {
        if let cached = formatters[locale.identifier] { return cached }
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        formatters[locale.identifier] = formatter
        return formatter
    }
}
