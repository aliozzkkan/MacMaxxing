import Foundation
import Security

/// Password and passphrase generation for `dev.tools`. Randomness comes from `SecRandomCopyBytes` with
/// rejection sampling, so every pick is uniform (no modulo bias). Results are never stored or logged.
extension DevTools {
    enum PasswordStrength: String {
        case weak, fair, strong, veryStrong

        init(entropyBits: Double) {
            switch entropyBits {
            case ..<45: self = .weak
            case ..<70: self = .fair
            case ..<100: self = .strong
            default: self = .veryStrong
            }
        }
    }

    struct PasswordResult: Equatable {
        var passwords: [String]
        var entropyBits: Double
        var strength: PasswordStrength
    }

    struct PasswordOptions: Equatable {
        var length = 20
        var upper = true
        var lower = true
        var digits = true
        var symbols = true
        var excludeAmbiguous = false

        static let lengthRange = 4...128
    }

    static let lowercaseLetters = Array("abcdefghijklmnopqrstuvwxyz")
    static let uppercaseLetters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
    static let digitCharacters = Array("0123456789")
    static let symbolCharacters = Array("!@#$%^&*()-_=+[]{};:,.?/~")
    /// Characters that are easy to confuse when read or typed by hand.
    static let ambiguousCharacters: Set<Character> = ["0", "O", "o", "1", "l", "I", "|"]

    // MARK: Randomness

    /// A uniformly random integer in `0..<upperBound` (rejection sampling over 32-bit draws).
    static func secureRandom(below upperBound: Int) throws -> Int {
        precondition(upperBound > 0 && upperBound <= Int(UInt32.max))
        let bound = UInt64(upperBound)
        let limit = (UInt64(1) << 32) / bound * bound
        while true {
            var value: UInt32 = 0
            let status = withUnsafeMutableBytes(of: &value) { SecRandomCopyBytes(kSecRandomDefault, 4, $0.baseAddress!) }
            guard status == errSecSuccess else { throw Failure(code: "randomFailed") }
            if UInt64(value) < limit { return Int(UInt64(value) % bound) }
        }
    }

    private static func shuffled<T>(_ items: [T]) throws -> [T] {
        var result = items
        guard result.count > 1 else { return result }
        for index in stride(from: result.count - 1, to: 0, by: -1) {
            result.swapAt(index, try secureRandom(below: index + 1))
        }
        return result
    }

    // MARK: Password

    static func characterClasses(_ options: PasswordOptions) -> [[Character]] {
        var classes: [[Character]] = []
        if options.lower { classes.append(lowercaseLetters) }
        if options.upper { classes.append(uppercaseLetters) }
        if options.digits { classes.append(digitCharacters) }
        if options.symbols { classes.append(symbolCharacters) }
        guard options.excludeAmbiguous else { return classes }
        return classes.map { $0.filter { !ambiguousCharacters.contains($0) } }
    }

    /// One password with at least one character from each enabled class. Throws `noCharset` when none is on.
    static func password(_ options: PasswordOptions) throws -> String {
        let classes = characterClasses(options)
        guard !classes.isEmpty else { throw Failure(code: "noCharset") }
        let length = min(max(options.length, PasswordOptions.lengthRange.lowerBound), PasswordOptions.lengthRange.upperBound)
        let pool = classes.flatMap { $0 }
        var characters: [Character] = []
        characters.reserveCapacity(length)
        for characterClass in classes.prefix(length) {
            characters.append(characterClass[try secureRandom(below: characterClass.count)])
        }
        while characters.count < length { characters.append(pool[try secureRandom(below: pool.count)]) }
        return String(try shuffled(characters))
    }

    static func passwordEntropyBits(_ options: PasswordOptions) -> Double {
        let size = characterClasses(options).reduce(0) { $0 + $1.count }
        guard size > 1 else { return 0 }
        let length = min(max(options.length, PasswordOptions.lengthRange.lowerBound), PasswordOptions.lengthRange.upperBound)
        return (Double(length) * log2(Double(size)) * 10).rounded() / 10
    }

    static func passwords(_ options: PasswordOptions, count: Int) throws -> PasswordResult {
        let list = try (0..<max(count, 1)).map { _ in try password(options) }
        let bits = passwordEntropyBits(options)
        return PasswordResult(passwords: list, entropyBits: bits, strength: PasswordStrength(entropyBits: bits))
    }

    // MARK: Passphrase

    static func passphrase(
        words wordCount: Int, separator: String, capitalize: Bool, includeNumber: Bool,
        wordList: [String] = PasswordWordList.words
    ) throws -> (text: String, entropyBits: Double) {
        let list = wordList
        guard !list.isEmpty else { throw Failure(code: "noCharset") }
        let total = min(max(wordCount, 3), 10)
        var picked: [String] = try (0..<total).map { _ in list[try secureRandom(below: list.count)] }
        if capitalize { picked = picked.map { $0.prefix(1).uppercased() + $0.dropFirst() } }
        var bits = Double(total) * log2(Double(list.count))
        if includeNumber {
            let index = try secureRandom(below: total)
            picked[index] += String(try secureRandom(below: 10))
            bits += log2(Double(total * 10))
        }
        return (picked.joined(separator: separator), (bits * 10).rounded() / 10)
    }
}
