import Foundation

public struct WidgetCatalogEntry: Codable, Equatable, Sendable, Identifiable {
    public let id: WidgetPackageID
    public let version: String
    public let packagePath: String
    public let sha256: String
    public let byteCount: Int
    public let minimumHostVersion: String
    public let title: String
    public let summary: String
    public let category: String
    public let systemImageName: String
    public let author: WidgetPackageAuthor
    public let githubLogin: String
    public let isOfficial: Bool
    public let sourceURL: URL
    public let capabilities: [String]
    public let networkHosts: [String]
    /// locale -> text
    public let releaseNotes: [String: String]
    /// size -> path
    public let previewPaths: [String: String]
    public let publishedAt: Date

    public init(
        id: WidgetPackageID, version: String, packagePath: String, sha256: String, byteCount: Int,
        minimumHostVersion: String, title: String, summary: String, category: String, systemImageName: String,
        author: WidgetPackageAuthor, githubLogin: String, isOfficial: Bool, sourceURL: URL,
        capabilities: [String], networkHosts: [String], releaseNotes: [String: String],
        previewPaths: [String: String], publishedAt: Date
    ) {
        self.id = id
        self.version = version
        self.packagePath = packagePath
        self.sha256 = sha256
        self.byteCount = byteCount
        self.minimumHostVersion = minimumHostVersion
        self.title = title
        self.summary = summary
        self.category = category
        self.systemImageName = systemImageName
        self.author = author
        self.githubLogin = githubLogin
        self.isOfficial = isOfficial
        self.sourceURL = sourceURL
        self.capabilities = capabilities
        self.networkHosts = networkHosts
        self.releaseNotes = releaseNotes
        self.previewPaths = previewPaths
        self.publishedAt = publishedAt
    }

    /// Resolves `packagePath` against the catalog base. The result must stay on the base's https host under `packages/`.
    public func packageURL(base: URL) throws -> URL {
        guard base.scheme?.lowercased() == "https", let baseHost = base.host?.lowercased(), !baseHost.isEmpty else {
            throw CatalogError.entryOutsideBase
        }
        let components = packagePath.split(separator: "/", omittingEmptySubsequences: false)
        guard packagePath.hasPrefix("packages/"),
              !components.contains(".."), !components.contains("."),
              !packagePath.contains("://"), !packagePath.contains("\\"),
              !packagePath.contains("?"), !packagePath.contains("#"),
              let resolved = URL(string: packagePath, relativeTo: base)?.absoluteURL,
              resolved.scheme?.lowercased() == "https",
              resolved.host?.lowercased() == baseHost else {
            throw CatalogError.entryOutsideBase
        }
        return resolved
    }
}

public struct WidgetCatalogIndex: Codable, Equatable, Sendable {
    public static let supportedSchemaVersion = 2

    public let schemaVersion: Int
    public let sequence: Int
    public let generatedAt: Date
    public let keyID: String
    public let packages: [WidgetCatalogEntry]

    public init(schemaVersion: Int = WidgetCatalogIndex.supportedSchemaVersion, sequence: Int, generatedAt: Date, keyID: String, packages: [WidgetCatalogEntry]) {
        self.schemaVersion = schemaVersion
        self.sequence = sequence
        self.generatedAt = generatedAt
        self.keyID = keyID
        self.packages = packages
    }
}
