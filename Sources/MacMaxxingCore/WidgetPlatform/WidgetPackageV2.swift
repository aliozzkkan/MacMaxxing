import Foundation

public struct WidgetCapabilityRequirement: Codable, Hashable, Sendable {
    public let name: String
    public let version: Int

    public init(name: String, version: Int) {
        self.name = name
        self.version = version
    }
}

public struct WidgetPackageV2Manifest: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let id: WidgetPackageID
    public let version: String
    public let minimumHostVersion: String
    public let author: WidgetPackageAuthor
    public let presentation: WidgetPackagePresentation
    public let componentKitVersion: Int
    public let capabilities: [WidgetCapabilityRequirement]
    public let allowedNetworkHosts: [String]
    public let refreshIntervalSeconds: Int
    public let defaultSettings: [String: JSONValue]
    public let languages: [String]

    public init(
        schemaVersion: Int = 2,
        id: WidgetPackageID,
        version: String,
        minimumHostVersion: String = "1.0.0",
        author: WidgetPackageAuthor,
        presentation: WidgetPackagePresentation,
        componentKitVersion: Int = ComponentKit.currentVersion,
        capabilities: [WidgetCapabilityRequirement] = [],
        allowedNetworkHosts: [String] = [],
        refreshIntervalSeconds: Int = 300,
        defaultSettings: [String: JSONValue] = [:],
        languages: [String] = ["tr", "en"]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.version = version
        self.minimumHostVersion = minimumHostVersion
        self.author = author
        self.presentation = presentation
        self.componentKitVersion = componentKitVersion
        self.capabilities = capabilities
        self.allowedNetworkHosts = allowedNetworkHosts
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.defaultSettings = defaultSettings
        self.languages = languages
    }
}

public struct WidgetPackageEnvelope: Codable, Equatable, Sendable {
    public let manifest: WidgetPackageV2Manifest
    /// Keys: an `AppWidgetSize.rawValue`, `"detail"` or `"settings"`.
    public let views: [String: WidgetViewNode]
    public let script: String?
    public let locales: [String: [String: String]]
    /// Set only by `WidgetPackageDocument.upgradedEnvelope()`: the original v1 source, which the
    /// host runs in place of a script. Always nil for native v2 packages.
    public let legacySource: WidgetPackageSource?

    public init(
        manifest: WidgetPackageV2Manifest,
        views: [String: WidgetViewNode],
        script: String? = nil,
        locales: [String: [String: String]] = [:],
        legacySource: WidgetPackageSource? = nil
    ) {
        self.manifest = manifest
        self.views = views
        self.script = script
        self.locales = locales
        self.legacySource = legacySource
    }

    private enum CodingKeys: String, CodingKey {
        case manifest, views, script, locales, legacySource
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        manifest = try c.decode(WidgetPackageV2Manifest.self, forKey: .manifest)
        views = try c.decode([String: WidgetViewNode].self, forKey: .views)
        script = try c.decodeIfPresent(String.self, forKey: .script)
        locales = try c.decodeIfPresent([String: [String: String]].self, forKey: .locales) ?? [:]
        legacySource = try c.decodeIfPresent(WidgetPackageSource.self, forKey: .legacySource)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(manifest, forKey: .manifest)
        try c.encode(views, forKey: .views)
        try c.encodeIfPresent(script, forKey: .script)
        try c.encode(locales, forKey: .locales)
        try c.encodeIfPresent(legacySource, forKey: .legacySource)
    }
}

public enum WidgetPackageDocument {
    case v1(WidgetPackageManifest)
    case v2(WidgetPackageEnvelope)

    private struct SchemaProbe: Decodable {
        let schemaVersion: Int
    }

    private struct EnvelopeSchemaProbe: Decodable {
        struct ManifestProbe: Decodable { let schemaVersion: Int }
        let manifest: ManifestProbe
    }

    /// Reads `schemaVersion` first, then decodes the matching format.
    public static func decode(_ data: Data) throws -> WidgetPackageDocument {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // v1 files carry `schemaVersion` at the top level; v2 envelopes carry it inside `manifest`.
        if let probe = try? decoder.decode(SchemaProbe.self, from: data) {
            guard probe.schemaVersion == 1 else { throw WidgetPackageValidationError.unsupportedSchema }
            let manifest = try decoder.decode(WidgetPackageManifest.self, from: data)
            // v1 sources are only trusted after the v1 rules (https/host/capability/executable) pass,
            // because `upgradedEnvelope()` hands the source to the host as `legacySource`.
            try WidgetPackageValidator.validate(manifest)
            return .v1(manifest)
        }
        // A newer schema must read as "unsupported", not as a decoding error of fields it may have changed.
        if let probe = try? decoder.decode(EnvelopeSchemaProbe.self, from: data), probe.manifest.schemaVersion != 2 {
            throw WidgetPackageValidationError.unsupportedSchema
        }
        let envelope = try decoder.decode(WidgetPackageEnvelope.self, from: data)
        guard envelope.manifest.schemaVersion == 2 else {
            throw WidgetPackageValidationError.unsupportedSchema
        }
        // `legacySource` is reserved for `upgradedEnvelope()`; a native v2 package must not carry one.
        guard envelope.legacySource == nil else {
            throw WidgetPackageV2ValidationError.legacySourceNotAllowed
        }
        return .v2(envelope)
    }

    /// A v2 envelope for either format. v1 manifests become scriptless envelopes whose
    /// original source is kept in `legacySource`.
    public func upgradedEnvelope() -> WidgetPackageEnvelope {
        switch self {
        case .v2(let envelope):
            return envelope
        case .v1(let old):
            let manifest = WidgetPackageV2Manifest(
                id: old.id,
                version: old.version,
                minimumHostVersion: old.minimumHostVersion,
                author: old.author,
                presentation: old.presentation,
                componentKitVersion: 1,
                capabilities: [],
                allowedNetworkHosts: old.allowedNetworkHosts,
                refreshIntervalSeconds: old.refreshIntervalSeconds,
                defaultSettings: [:],
                languages: ["tr", "en"]
            )
            let view = WidgetViewNode.vstack(spacing: nil, children: [
                .text("{{state.primaryText}}", style: .value),
                .text("{{state.secondaryText}}", style: .caption),
                .rows(items: "state.rows", title: "title", value: "value")  // l10n:neutral — data field names
            ])
            var views: [String: WidgetViewNode] = [:]
            for size in old.presentation.allowedSizes { views[size.rawValue] = view }
            return WidgetPackageEnvelope(manifest: manifest, views: views, legacySource: old.source)
        }
    }
}
