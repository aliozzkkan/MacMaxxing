import Foundation

public enum WidgetPackageV2ValidationError: Error, Equatable, LocalizedError {
    case unsupportedSchema
    case packageTooLarge
    case requiredSizesMissing
    case undeclaredView(String)
    case missingView(String)
    case missingLanguages
    case unsupportedComponentKit
    case obfuscatedScript
    case invalidNetworkHost
    case legacySourceNotAllowed
    case viewTooDeep(String)
    case viewTooLarge(String)
    case invalidManifest(WidgetPackageValidationError)
    case invalidCapabilityName(String)
    case duplicateCapability(String)
    case invalidDefaultSettings
    case unknownLanguage(String)
    case invalidLocale(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema: return L10n.tr("Widget paket sürümü desteklenmiyor.")
        case .packageTooLarge: return L10n.tr("Widget paketi 2 MiB sınırını aşıyor.")
        case .requiredSizesMissing: return L10n.tr("Widget 2x3 ve 2x4 boyutlarını desteklemeli.")
        case .undeclaredView(let key): return L10n.tr("Widget bildirilmemiş bir görünüm içeriyor: \(key)")
        case .missingView(let key): return L10n.tr("Widget için görünüm eksik: \(key)")
        case .missingLanguages: return L10n.tr("Widget Türkçe ve İngilizce dillerini içermeli.")
        case .unsupportedComponentKit: return L10n.tr("Widget daha yeni bir bileşen kitine ihtiyaç duyuyor.")
        case .obfuscatedScript: return L10n.tr("Widget betiği okunabilir olmalı; sıkıştırılmış kod kabul edilmez.")
        case .invalidNetworkHost: return L10n.tr("Widget ağ izin listesinde yalnızca geçerli alan adları bulunabilir.")
        case .legacySourceNotAllowed: return L10n.tr("Widget paketi ayrılmış bir veri kaynağı alanı içeremez.")
        case .viewTooDeep(let key): return L10n.tr("Widget görünümü çok derin iç içe geçmiş: \(key)")
        case .viewTooLarge(let key): return L10n.tr("Widget görünümü çok fazla öğe içeriyor: \(key)")
        case .invalidManifest(let error): return error.errorDescription
        case .invalidCapabilityName(let name): return L10n.tr("Widget yetenek adı geçersiz: \(name)")
        case .duplicateCapability(let name): return L10n.tr("Widget aynı yeteneği birden fazla kez bildirmiş: \(name)")
        case .invalidDefaultSettings: return L10n.tr("Widget varsayılan ayarları geçersiz veya çok büyük.")
        case .unknownLanguage(let code): return L10n.tr("Widget desteklenmeyen bir dil kodu içeriyor: \(code)")
        case .invalidLocale(let code): return L10n.tr("Widget dil metinleri eksik veya çok uzun: \(code)")
        }
    }
}

public enum WidgetPackageV2Validator {
    public static let maximumEnvelopeBytes = 2 * 1_024 * 1_024
    static let maximumScriptLineLength = 1_000
    /// Recipe trees are drawn by SwiftUI on the main thread: bound how deep and how big one view can be.
    public static let maximumViewDepth = 32
    public static let maximumViewNodes = 2_000
    static let maximumDefaultSettingKeys = 64
    static let maximumDefaultSettingsBytes = 16 * 1_024
    static let maximumLocaleValueCharacters = 500
    static let requiredLocaleKeys = ["widget.title", "widget.summary"]
    /// The app's 16 languages; a package may only declare these.
    static let supportedLanguages: Set<String> = [
        "tr", "en", "ar", "de", "es", "fr", "it", "ja", "ko", "nl", "pl", "pt-BR", "ru", "uk", "zh-Hans", "zh-Hant"
    ]
    private static let capabilityNamePattern = "^[a-z][A-Za-z0-9]*(\\.[A-Za-z][A-Za-z0-9]*)*$"
    private static let settingKeyPattern = "^[A-Za-z][A-Za-z0-9_]*$"
    static let requiredSizes: [AppWidgetSize] = [.twoByThree, .twoByFour]
    private static let auxiliaryViewKeys: Set<String> = ["detail", "settings"]

    /// `byteCount` is the size of the archive/envelope as received.
    /// Presentation, identity and network rules are shared with the v1 `WidgetPackageValidator`.
    public static func validate(
        _ envelope: WidgetPackageEnvelope,
        byteCount: Int,
        systemImageExists: ((String) -> Bool)? = nil
    ) throws {
        guard byteCount <= maximumEnvelopeBytes else { throw WidgetPackageV2ValidationError.packageTooLarge }
        let manifest = envelope.manifest
        guard manifest.schemaVersion == 2 else { throw WidgetPackageV2ValidationError.unsupportedSchema }
        // Native v2 packages run scripts; only host-upgraded v1 envelopes (never validated here) have a legacy source.
        guard envelope.legacySource == nil else { throw WidgetPackageV2ValidationError.legacySourceNotAllowed }
        guard (1...ComponentKit.currentVersion).contains(manifest.componentKitVersion) else {
            throw WidgetPackageV2ValidationError.unsupportedComponentKit
        }

        do {
            try WidgetPackageValidator.validateIdentity(
                id: manifest.id,
                version: manifest.version,
                minimumHostVersion: manifest.minimumHostVersion,
                author: manifest.author
            )
            try WidgetPackageValidator.validatePresentation(
                manifest.presentation,
                systemImageExists: systemImageExists
            )
            try WidgetPackageValidator.validateRefreshInterval(manifest.refreshIntervalSeconds)
            try WidgetPackageValidator.validateNetworkHosts(manifest.allowedNetworkHosts)
        } catch WidgetPackageValidationError.invalidNetworkHost {
            throw WidgetPackageV2ValidationError.invalidNetworkHost
        } catch let error as WidgetPackageValidationError {
            throw WidgetPackageV2ValidationError.invalidManifest(error)
        }

        let allowed = Set(manifest.presentation.allowedSizes)
        guard requiredSizes.allSatisfy({ allowed.contains($0) && envelope.views[$0.rawValue] != nil }) else {
            throw WidgetPackageV2ValidationError.requiredSizesMissing
        }
        for key in envelope.views.keys.sorted() {
            if auxiliaryViewKeys.contains(key) { continue }
            guard let size = AppWidgetSize(rawValue: key), allowed.contains(size) else {
                throw WidgetPackageV2ValidationError.undeclaredView(key)
            }
        }
        for size in manifest.presentation.allowedSizes where envelope.views[size.rawValue] == nil {
            throw WidgetPackageV2ValidationError.missingView(size.rawValue)
        }
        for key in envelope.views.keys.sorted() {
            guard let view = envelope.views[key] else { continue }
            try checkTreeSize(view, key: key)
        }
        for view in envelope.views.values
        where WidgetViewNode.requiredComponentKitVersion(view) > manifest.componentKitVersion {
            throw WidgetPackageV2ValidationError.unsupportedComponentKit
        }

        guard manifest.languages.contains("tr"), manifest.languages.contains("en") else {
            throw WidgetPackageV2ValidationError.missingLanguages
        }
        try checkCapabilities(manifest.capabilities)
        try checkDefaultSettings(manifest.defaultSettings)
        try checkLocales(envelope)
        if let script = envelope.script,
           script.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
               .contains(where: { $0.count > maximumScriptLineLength }) {
            throw WidgetPackageV2ValidationError.obfuscatedScript
        }
    }

    private static func checkCapabilities(_ capabilities: [WidgetCapabilityRequirement]) throws {
        var seen = Set<String>()
        for capability in capabilities {
            guard capability.name.count <= 64,
                  capability.name.range(of: capabilityNamePattern, options: .regularExpression) != nil,
                  capability.version >= 1 else {
                throw WidgetPackageV2ValidationError.invalidCapabilityName(capability.name)
            }
            guard seen.insert(capability.name).inserted else {
                throw WidgetPackageV2ValidationError.duplicateCapability(capability.name)
            }
        }
    }

    private static func checkDefaultSettings(_ settings: [String: JSONValue]) throws {
        guard settings.count <= maximumDefaultSettingKeys,
              settings.keys.allSatisfy({ $0.count <= 64 && $0.range(of: settingKeyPattern, options: .regularExpression) != nil }),
              let encoded = try? JSONEncoder().encode(settings),
              encoded.count <= maximumDefaultSettingsBytes else {
            throw WidgetPackageV2ValidationError.invalidDefaultSettings
        }
    }

    /// Declared languages must be known; once a package carries texts, every declared language
    /// needs the widget title and summary, and no text may be longer than 500 characters.
    private static func checkLocales(_ envelope: WidgetPackageEnvelope) throws {
        let languages = envelope.manifest.languages
        if let unknown = languages.first(where: { !supportedLanguages.contains($0) })
            ?? envelope.locales.keys.sorted().first(where: { !supportedLanguages.contains($0) }) {
            throw WidgetPackageV2ValidationError.unknownLanguage(unknown)
        }
        guard !envelope.locales.isEmpty else { return }
        for language in languages {
            guard let texts = envelope.locales[language],
                  requiredLocaleKeys.allSatisfy({ !(texts[$0] ?? "").isEmpty }),
                  texts.values.allSatisfy({ $0.count <= maximumLocaleValueCharacters }) else {
                throw WidgetPackageV2ValidationError.invalidLocale(language)
            }
        }
    }

    /// Walks the tree without recursion and stops at the first limit it crosses.
    private static func checkTreeSize(_ root: WidgetViewNode, key: String) throws {
        var pending: [(node: WidgetViewNode, depth: Int)] = [(root, 1)]
        var count = 0
        while let (node, depth) = pending.popLast() {
            count += 1
            guard count <= maximumViewNodes else { throw WidgetPackageV2ValidationError.viewTooLarge(key) }
            guard depth <= maximumViewDepth else { throw WidgetPackageV2ValidationError.viewTooDeep(key) }
            pending.append(contentsOf: node.childNodes.map { ($0, depth + 1) })
        }
    }
}
