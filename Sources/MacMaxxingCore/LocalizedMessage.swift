import Foundation

/// A source-language message. Interpolated values are arguments, never keys.
public struct LocalizedMessage: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    let key: String
    let arguments: [CVarArg]

    public init(stringLiteral value: String) {
        key = value
        arguments = []
    }

    public init(stringInterpolation value: StringInterpolation) {
        key = value.arguments.isEmpty ? value.literal : value.format
        arguments = value.arguments
    }

    public struct StringInterpolation: StringInterpolationProtocol {
        var literal = ""
        var format = ""
        var arguments: [CVarArg] = []

        public init(literalCapacity: Int, interpolationCount: Int) {
            literal.reserveCapacity(literalCapacity)
            format.reserveCapacity(literalCapacity)
            arguments.reserveCapacity(interpolationCount)
        }

        public mutating func appendLiteral(_ value: String) {
            literal += value
            format += value.replacingOccurrences(of: "%", with: "%%")
        }

        public mutating func appendInterpolation<T>(_ value: T) {
            arguments.append(String(describing: value))
            format += "%\(arguments.count)$@"
        }

        /// Explicit grammatical count, exported with native plural rules.
        public mutating func appendInterpolation(count value: Int) {
            arguments.append(Int64(value))
            format += "%\(arguments.count)$lld"
        }

        public mutating func appendInterpolation<T: CVarArg>(_ value: T, specifier: String) {
            appendInterpolation(String(format: specifier, locale: Locale.current, arguments: [value]))
        }

        public mutating func appendInterpolation<F: FormatStyle>(_ value: F.FormatInput, format style: F)
            where F.FormatOutput == String {
            appendInterpolation(style.format(value))
        }
    }
}

extension L10n {
    public static func tr(_ message: LocalizedMessage) -> String {
        let format = localized(message.key)
        guard !message.arguments.isEmpty else { return format }
        return String(format: format, locale: currentLocale, arguments: message.arguments)
    }
}
