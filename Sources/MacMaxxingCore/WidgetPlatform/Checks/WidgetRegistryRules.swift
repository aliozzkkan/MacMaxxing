import Foundation

/// Who owns a package id in the catalog registry.
public struct WidgetRegistryEntry: Codable, Equatable, Sendable {
    public var owner: String
    public var official: Bool
    public var bundled: Bool

    public init(owner: String, official: Bool, bundled: Bool) {
        self.owner = owner
        self.official = official
        self.bundled = bundled
    }
}

/// First come, first served ownership of ids, the official prefix and immutable published versions.
public enum WidgetRegistryRules {
    public static func check(
        id: WidgetPackageID,
        version: String,
        submitter: String,
        registry: [String: WidgetRegistryEntry],
        published: (version: String, sha256: String)?,
        candidateSHA256: String
    ) -> [WidgetCheckFinding] {
        var findings: [WidgetCheckFinding] = []
        let entry = registry[id.rawValue]
        let isOwner = entry.map { $0.owner.lowercased() == submitter.lowercased() } ?? false

        if id.isOfficial, !(entry?.official ?? false) {
            findings.append(WidgetCheckFinding(
                code: "registry.officialPrefix",
                message: L10n.tr("Resmi kimlik öneki yalnızca MacMaxxing ekibine ayrılmıştır."),
                path: "manifest.json"
            ))
        } else if let entry, !isOwner {
            findings.append(WidgetCheckFinding(
                code: "registry.idOwned",
                message: L10n.tr("Bu widget kimliği başka bir hesaba ait: \(entry.owner)"),
                path: "manifest.json"
            ))
        }

        if let published, entry == nil || isOwner {
            switch compare(version, published.version) {
            case .orderedSame:
                if published.sha256.lowercased() != candidateSHA256.lowercased() {
                    findings.append(WidgetCheckFinding(
                        code: "registry.versionImmutable",
                        message: L10n.tr("Yayınlanmış bir sürümün içeriği değiştirilemez; sürüm numarasını artırın."),
                        path: "manifest.json"
                    ))
                }
            case .orderedAscending:
                findings.append(WidgetCheckFinding(
                    code: "registry.versionNotIncreasing",
                    message: L10n.tr("Sürüm yayınlanmış \(published.version) sürümünden büyük olmalı."),
                    path: "manifest.json"
                ))
            case .orderedDescending:
                break
            }
        }
        return findings
    }

    /// Numeric dotted comparison ("1.10.0" > "1.9.0"); missing components count as 0.
    static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let right = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(left.count, right.count) {
            let l = index < left.count ? left[index] : 0
            let r = index < right.count ? right[index] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}
