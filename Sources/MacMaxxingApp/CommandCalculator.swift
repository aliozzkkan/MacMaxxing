import Foundation

/// Limited arithmetic parser for the command palette; never evaluates code.
enum CommandCalculator {
    static func calculate(_ input: String) -> String? {
        let expression = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expression.isEmpty, expression.count <= 100,
              expression.allSatisfy({ "0123456789.+-*/() ".contains($0) }) else { return nil }
        var parser = Parser(Array(expression))
        guard let result = parser.expression(), parser.isAtEnd, result.isFinite else { return nil }
        return result.formatted(.number.precision(.fractionLength(0...6)))
    }

    private struct Parser {
        let characters: [Character]
        var index = 0
        init(_ characters: [Character]) { self.characters = characters }
        var isAtEnd: Bool { skipSpaceIndex(index) == characters.count }
        private func skipSpaceIndex(_ start: Int) -> Int {
            var cursor = start
            while cursor < characters.count && characters[cursor] == " " { cursor += 1 }
            return cursor
        }
        mutating func consume(_ value: Character) -> Bool {
            index = skipSpaceIndex(index)
            guard index < characters.count, characters[index] == value else { return false }
            index += 1
            return true
        }
        mutating func expression() -> Double? {
            guard var value = term() else { return nil }
            while true {
                if consume("+") { guard let rhs = term() else { return nil }; value += rhs }
                else if consume("-") { guard let rhs = term() else { return nil }; value -= rhs }
                else { return value }
            }
        }
        mutating func term() -> Double? {
            guard var value = factor() else { return nil }
            while true {
                if consume("*") { guard let rhs = factor() else { return nil }; value *= rhs }
                else if consume("/") { guard let rhs = factor(), rhs != 0 else { return nil }; value /= rhs }
                else { return value }
            }
        }
        mutating func factor() -> Double? {
            if consume("-") { guard let value = factor() else { return nil }; return -value }
            if consume("+") { return factor() }
            if consume("(") { guard let value = expression(), consume(")") else { return nil }; return value }
            index = skipSpaceIndex(index)
            let start = index
            while index < characters.count && (characters[index].isNumber || characters[index] == ".") { index += 1 }
            guard start < index else { return nil }
            return Double(String(characters[start..<index]))
        }
    }
}
