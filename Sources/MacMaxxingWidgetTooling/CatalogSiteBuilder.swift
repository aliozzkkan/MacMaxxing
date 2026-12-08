import CryptoKit
import Foundation
import MacMaxxingCore

public enum CatalogSiteError: Error, Equatable, LocalizedError {
    case publishedVersionChanged(id: String, version: String)
    case missingRegistryEntry(String)
    case noPackages
    case malformedSource(String)

    public var errorDescription: String? {
        switch self {
        case .publishedVersionChanged(let id, let version):
            return L10n.tr("\(id) \(version) daha önce yayınlandı ve içeriği değişti; sürümü artırın.")
        case .missingRegistryEntry(let id): return L10n.tr("Kayıt dosyasında \(id) için sahip yok.")
        case .noPackages: return L10n.tr("Paket klasöründe paket bulunamadı.")
        case .malformedSource(let what): return L10n.tr("Kaynak dosya okunamadı: \(what)")
        }
    }
}

/// Builds the static catalog site (`index.json`, `index.json.sig`, `packages/<id>/<version>.mxwidget`,
/// `previews/<id>/<size>.png`). Logic lives here; the CLI only parses arguments.
public enum CatalogSiteBuilder {
    /// `packagesDirectory` holds one source folder per package. Published versions are immutable:
    /// every file under `previousSite/packages` is carried over and a changed byte for the same
    /// version throws. The result is written to `outputDirectory` (a fresh temp folder when nil).
    public static func build(
        packagesDirectory: URL,
        registry: [String: WidgetRegistryEntry],
        previousSite: URL?,
        baseURL: URL,
        signingKey: Curve25519.Signing.PrivateKey,
        now: Date,
        outputDirectory: URL? = nil
    ) throws -> URL {
        let fileManager = FileManager.default
        let root = outputDirectory
            ?? fileManager.temporaryDirectory.appendingPathComponent("mxwidget-site-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.removeItem(at: root)
        try fileManager.createDirectory(at: root.appendingPathComponent("packages"), withIntermediateDirectories: true)

        // Carry every previously published file forward.
        var previousIndex: WidgetCatalogIndex?
        if let previousSite {
            let previousPackages = previousSite.appendingPathComponent("packages")
            if fileManager.fileExists(atPath: previousPackages.path) {
                try fileManager.removeItem(at: root.appendingPathComponent("packages"))
                try fileManager.copyItem(at: previousPackages, to: root.appendingPathComponent("packages"))
            }
            let previousPreviews = previousSite.appendingPathComponent("previews")
            if fileManager.fileExists(atPath: previousPreviews.path) {
                try fileManager.copyItem(at: previousPreviews, to: root.appendingPathComponent("previews"))
            }
            previousIndex = try readIndex(previousSite.appendingPathComponent("index.json"))
        }

        let folders = ((try? fileManager.contentsOfDirectory(at: packagesDirectory, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .filter { fileManager.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        guard !folders.isEmpty else { throw CatalogSiteError.noPackages }

        let publicKey = signingKey.publicKey.rawRepresentation
        let keyID = CatalogTrust.keyID(for: publicKey)
        var entries: [WidgetCatalogEntry] = []

        for folder in folders {
            let source = try WidgetPackageDirectoryReader.read(directory: folder)
            let manifest = source.envelope.manifest
            let id = manifest.id
            guard let registration = registry[id.rawValue] else { throw CatalogSiteError.missingRegistryEntry(id.rawValue) }

            let bytes = try WidgetPackageDirectoryReader.pack(source)
            let relativePath = "packages/\(id.rawValue)/\(manifest.version).mxwidget"
            let target = root.appendingPathComponent(relativePath)
            if fileManager.fileExists(atPath: target.path) {
                guard try Data(contentsOf: target) == bytes else {
                    throw CatalogSiteError.publishedVersionChanged(id: id.rawValue, version: manifest.version)
                }
            } else {
                try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try bytes.write(to: target)
            }

            let previewPaths = try copyPreviews(from: folder, id: id.rawValue, into: root)
            let previousEntry = previousIndex?.packages.first { $0.id == id && $0.version == manifest.version }
            let presentation = manifest.presentation
            entries.append(WidgetCatalogEntry(
                id: id,
                version: manifest.version,
                packagePath: relativePath,
                sha256: WidgetValidationPipeline.sha256Hex(bytes),
                byteCount: bytes.count,
                minimumHostVersion: manifest.minimumHostVersion,
                title: presentation.title,
                summary: presentation.summary,
                category: presentation.category,
                systemImageName: presentation.systemImageName,
                author: manifest.author,
                githubLogin: registration.owner,
                isOfficial: registration.official && id.isOfficial,
                sourceURL: manifest.author.url ?? baseURL.appendingPathComponent(relativePath),
                capabilities: manifest.capabilities.map(\.name).sorted(),
                networkHosts: manifest.allowedNetworkHosts.sorted(),
                releaseNotes: source.releaseNotes,
                previewPaths: previewPaths,
                publishedAt: previousEntry?.publishedAt ?? now,
                localizedText: localizedText(from: source.envelope.locales)
            ))
        }
        entries.sort { $0.id.rawValue < $1.id.rawValue }

        let index = WidgetCatalogIndex(
            sequence: (previousIndex?.sequence ?? 0) + 1,
            generatedAt: now,
            keyID: keyID,
            packages: entries
        )
        try writeSigned(index, name: "index.json", into: root, key: signingKey)
        return root
    }

    /// `source` is `{"sequence": n?, "revoked": [WidgetRevocation]}` (or a bare array). Without a
    /// `sequence` the clock's whole seconds are used, which only grows.
    public static func buildRevocations(
        source: URL,
        signingKey: Curve25519.Signing.PrivateKey,
        now: Date,
        outputDirectory: URL
    ) throws -> URL {
        struct Source: Decodable {
            let sequence: Int?
            let revoked: [WidgetRevocation]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: source) else { throw CatalogSiteError.malformedSource(source.lastPathComponent) }
        let parsed: Source
        if let object = try? decoder.decode(Source.self, from: data) {
            parsed = object
        } else if let array = try? decoder.decode([WidgetRevocation].self, from: data) {
            parsed = Source(sequence: nil, revoked: array)
        } else {
            throw CatalogSiteError.malformedSource(source.lastPathComponent)
        }
        let list = WidgetRevocationList(
            sequence: parsed.sequence ?? Int(now.timeIntervalSince1970),
            generatedAt: now,
            keyID: CatalogTrust.keyID(for: signingKey.publicKey.rawRepresentation),
            revoked: parsed.revoked
        )
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        try writeSigned(list, name: "revoked.json", into: outputDirectory, key: signingKey)
        return outputDirectory
    }

    // MARK: Helpers

    /// Locale keys a package sets to translate its manifest title and summary.
    static let localizedTitleKey = "widget.title"
    static let localizedSummaryKey = "widget.summary"

    /// The `widget.title` / `widget.summary` translations of a package's `locales`. Blank values are
    /// left out, a language with neither is skipped, and nil (no key in the index) when none is set.
    static func localizedText(from locales: [String: [String: String]]) -> [String: WidgetCatalogLocalizedText]? {
        func text(_ value: String?) -> String? {
            guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
            return trimmed
        }
        var result: [String: WidgetCatalogLocalizedText] = [:]
        for (language, texts) in locales {
            let title = text(texts[localizedTitleKey])
            let summary = text(texts[localizedSummaryKey])
            guard title != nil || summary != nil else { continue }
            result[language] = WidgetCatalogLocalizedText(title: title, summary: summary)
        }
        return result.isEmpty ? nil : result
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private static func readIndex(_ url: URL) throws -> WidgetCatalogIndex {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url), let index = try? decoder.decode(WidgetCatalogIndex.self, from: data) else {
            throw CatalogSiteError.malformedSource(url.lastPathComponent)
        }
        return index
    }

    private static func writeSigned<T: Encodable>(_ value: T, name: String, into root: URL, key: Curve25519.Signing.PrivateKey) throws {
        var data = try encoder().encode(value)
        data.append(0x0A)
        try data.write(to: root.appendingPathComponent(name))
        let signature = CatalogSignature.sign(data, with: key).base64EncodedString()
        try Data((signature + "\n").utf8).write(to: root.appendingPathComponent(name + ".sig"))
    }

    /// Committed screenshots in `<package>/previews/<size>.png` are published as `previews/<id>/<size>.png`.
    private static func copyPreviews(from folder: URL, id: String, into root: URL) throws -> [String: String] {
        let fileManager = FileManager.default
        let directory = folder.appendingPathComponent("previews")
        let files = ((try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var paths: [String: String] = [:]
        for file in files {
            let size = file.deletingPathExtension().lastPathComponent
            let relative = "previews/\(id)/\(size).png"
            let target = root.appendingPathComponent(relative)
            try fileManager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fileManager.removeItem(at: target)
            try fileManager.copyItem(at: file, to: target)
            paths[size] = relative
        }
        return paths
    }
}
