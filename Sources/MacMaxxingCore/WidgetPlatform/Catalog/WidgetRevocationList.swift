import Foundation

public struct WidgetRevocation: Codable, Equatable, Sendable {
    public let id: WidgetPackageID
    /// `["*"]` revokes every version.
    public let versions: [String]
    public let reason: [String: String]
    public let issueURL: URL?
    public let revokedAt: Date

    public init(id: WidgetPackageID, versions: [String], reason: [String: String], issueURL: URL? = nil, revokedAt: Date) {
        self.id = id
        self.versions = versions
        self.reason = reason
        self.issueURL = issueURL
        self.revokedAt = revokedAt
    }
}

public struct WidgetRevocationList: Codable, Equatable, Sendable {
    public static let supportedSchemaVersion = 1

    public let schemaVersion: Int
    public let sequence: Int
    public let generatedAt: Date
    public let keyID: String
    public let revoked: [WidgetRevocation]

    public init(schemaVersion: Int = WidgetRevocationList.supportedSchemaVersion, sequence: Int, generatedAt: Date, keyID: String, revoked: [WidgetRevocation]) {
        self.schemaVersion = schemaVersion
        self.sequence = sequence
        self.generatedAt = generatedAt
        self.keyID = keyID
        self.revoked = revoked
    }

    public func revocation(for id: WidgetPackageID, version: String) -> WidgetRevocation? {
        revoked.first { $0.id == id && ($0.versions.contains("*") || $0.versions.contains(version)) }
    }
}
