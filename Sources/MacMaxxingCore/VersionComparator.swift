import Foundation

public enum VersionComparator {
    public static func `is`(_ candidate: String, newerThan current: String) -> Bool {
        let candidateParts = normalizedParts(candidate)
        let currentParts = normalizedParts(current)
        let count = max(candidateParts.count, currentParts.count)

        for index in 0..<count {
            let lhs = index < candidateParts.count ? candidateParts[index] : 0
            let rhs = index < currentParts.count ? currentParts[index] : 0
            if lhs > rhs {
                return true
            }
            if lhs < rhs {
                return false
            }
        }

        return false
    }

    private static func normalizedParts(_ version: String) -> [Int] {
        version
            .trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            .split(separator: ".")
            .map { part in
                Int(part.prefix { $0.isNumber }) ?? 0
            }
    }
}
