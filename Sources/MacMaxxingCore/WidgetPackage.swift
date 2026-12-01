import Foundation

/// A stable identifier shared by the marketplace, installer and canvas.
/// Reverse-DNS names prevent two community authors from accidentally using the same id.
public struct WidgetPackageID: RawRepresentable, Codable, Equatable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    /// Official packages carry the reverse-domain `officialPrefix`; every other id is a community package.
    public var isOfficial: Bool { rawValue.hasPrefix(Self.officialPrefix) }
}

/// A shared canvas identity for original and downloaded widgets.
/// Namespacing prevents a community package from impersonating a built-in widget.
public enum DashboardWidgetID: Codable, Equatable, Hashable, Sendable {
    case package(WidgetPackageID)
    /// A pre-package built-in as the legacy keys store it (a `LegacyWidgetRawValue`). It exists
    /// only between reading those keys and `PackageMigrationRunner` replacing it with its package
    /// (or dropping it); nothing draws it.
    case legacy(String)

    public var storedValue: String {
        switch self {
        case .legacy(let rawValue): return "builtin:\(rawValue)"
        case .package(let id): return "package:\(id.rawValue)"
        }
    }

    public init?(storedValue: String) {
        if storedValue.hasPrefix("builtin:") {
            let rawValue = String(storedValue.dropFirst("builtin:".count))
            guard LegacyWidgetRawValue.all.contains(rawValue) else { return nil }
            self = .legacy(rawValue)
            return
        }
        if storedValue.hasPrefix("package:") {
            let rawID = String(storedValue.dropFirst("package:".count))
            guard !rawID.isEmpty else { return nil }
            self = .package(WidgetPackageID(rawValue: rawID))
            return
        }
        // Migration for settings saved by versions before downloadable widgets.
        if LegacyWidgetRawValue.all.contains(storedValue) {
            self = .legacy(storedValue)
            return
        }
        return nil
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        guard let value = DashboardWidgetID(storedValue: rawValue) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid dashboard widget id")
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(storedValue)
    }

    /// The legacy raw value of a not yet migrated built-in, or nil for a package widget.
    public var legacyRawValue: String? {
        if case .legacy(let rawValue) = self { return rawValue }
        return nil
    }

    public var packageID: WidgetPackageID? {
        if case .package(let id) = self { return id }
        return nil
    }
}

public struct DownloadedWidgetCanvasItem: Codable, Equatable, Sendable {
    public let id: WidgetPackageID
    public let size: AppWidgetSize
    public let placement: AppWidgetPlacement

    public init(id: WidgetPackageID, size: AppWidgetSize, placement: AppWidgetPlacement) {
        self.id = id
        self.size = size
        self.placement = placement
    }
}

public enum WidgetPackageCapability: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case network
    case shellCommand
    case calendar
    case reminders
    case bluetooth
    case microphone
    case camera
    case fileRead
    case processRead
    case accessibility
    case notifications
    case clipboard
    case mediaControl
    case speechRecognition
    case secureVault
    case executableDownloads
    case appControl
    /// Seeing and stopping local servers and processes.
    case localProcessControl
    /// Using account sessions stored on this Mac (third-party credentials, the `gh` login).
    case accountCredentials
    /// Cutting an app's internet connection or limiting its speed.
    case networkControl
    /// Reading the approximate location of this Mac.
    case location
    /// Recording the screen (display, window or area) and handling the finished movie.
    case screenRecording
    /// Reading and editing the notes in Quick Notes.
    case notes

    public var title: String {
        switch self {
        case .network: return L10n.tr("network")
        case .shellCommand: return L10n.tr("shellCommand")
        case .calendar: return L10n.tr("calendar")
        case .reminders: return L10n.tr("reminders")
        case .bluetooth: return L10n.tr("bluetooth")
        case .microphone: return L10n.tr("microphone")
        case .camera: return L10n.tr("camera")
        case .fileRead: return L10n.tr("fileRead")
        case .processRead: return L10n.tr("processRead")
        case .accessibility: return L10n.tr("accessibility")
        case .notifications: return L10n.tr("notifications")
        case .clipboard: return L10n.tr("Pano")
        case .mediaControl: return L10n.tr("Medya kontrolü")
        case .speechRecognition: return L10n.tr("Konuşma tanıma")
        case .secureVault: return L10n.tr("Güvenli kasa")
        case .executableDownloads: return L10n.tr("Çalıştırılabilir indirmeler")
        case .appControl: return L10n.tr("Uygulama kontrolü")
        case .localProcessControl: return L10n.tr("Yerel işlem kontrolü")
        case .accountCredentials: return L10n.tr("Hesap kimlik bilgileri")
        case .networkControl: return L10n.tr("Ağ denetimi")
        case .location: return L10n.tr("Konum")
        case .screenRecording: return L10n.tr("Ekran kaydı")
        case .notes: return L10n.tr("Hızlı Notlar")
        }
    }

    /// What granting the category lets a widget do, shown on the consent screen.
    public var consentDescription: String {
        switch self {
        case .network: return L10n.tr("Bildirdiği alan adlarına internet üzerinden bağlanabilir.")
        case .shellCommand: return L10n.tr("Bu Mac'te komut çalıştırabilir.")
        case .calendar: return L10n.tr("Takvim etkinliklerinizi okuyabilir.")
        case .reminders: return L10n.tr("Hatırlatıcılarınızı okuyabilir ve değiştirebilir.")
        case .bluetooth: return L10n.tr("Bluetooth cihazlarına bağlanabilir ve durumlarını okuyabilir.")
        case .microphone: return L10n.tr("Mikrofonu kullanabilir.")
        case .camera: return L10n.tr("Kamerayı kullanabilir.")
        case .fileRead: return L10n.tr("Seçtiğiniz dosyaları okuyabilir.")
        case .processRead: return L10n.tr("Çalışan uygulamaları ve işlemleri görebilir.")
        case .accessibility: return L10n.tr("Erişilebilirlik izniyle diğer uygulamaları kontrol edebilir.")
        case .notifications: return L10n.tr("Bildirim gösterebilir.")
        case .clipboard: return L10n.tr("Kopyaladığınız metin, dosya ve görselleri okuyabilir ve panoya yazabilir.")
        case .mediaControl: return L10n.tr("Çalan parçayı görebilir; oynatmayı, sesi ve konumu değiştirebilir.")
        case .speechRecognition: return L10n.tr("Mikrofondan aldığı konuşmayı yazıya dökebilir.")
        case .secureVault: return L10n.tr("Kilidini açtığınızda kasadaki dosya ve notları gösterebilir; içerik widget betiğine verilmez.")
        case .executableDownloads: return L10n.tr("İnternetten dosya indirmek için yardımcı araçları çalıştırabilir.")
        case .appControl: return L10n.tr("Uygulamaları açabilir, öne getirebilir veya kapatabilir.")
        case .localProcessControl: return L10n.tr("Bu Mac'te çalışan yerel sunucuları ve işlemleri görebilir ve durdurabilir.")
        case .accountCredentials: return L10n.tr("Bu Mac'te kayıtlı hesap oturumlarıyla verilerinize erişebilir; parola ve token'lar widget'a verilmez.")
        case .networkControl: return L10n.tr("Uygulamaların internet bağlantısını kesebilir ve hızını sınırlayabilir.")
        case .location: return L10n.tr("Bu Mac'in yaklaşık konumunu okuyabilir; konum widget betiğine verilmez.")
        case .screenRecording: return L10n.tr("Ekranınızı, bir pencereyi veya seçtiğiniz alanı kaydedebilir; kayıt dosyası widget betiğine verilmez.")
        case .notes: return L10n.tr("Hızlı Notlar'daki notlarınızı okuyabilir, ekleyebilir, değiştirebilir ve silebilir.")
        }
    }

    public var isSensitive: Bool {
        switch self {
        case .network, .notifications:
            return false
        case .shellCommand, .calendar, .reminders, .bluetooth, .microphone, .camera,
             .fileRead, .processRead, .accessibility, .clipboard, .mediaControl, .speechRecognition,
             .secureVault, .executableDownloads, .appControl, .localProcessControl, .accountCredentials, .networkControl, .location, .screenRecording, .notes:
            return true
        }
    }
}

public enum WidgetPackageSource: Codable, Equatable, Sendable {
    /// Useful for samples, previews and widgets whose host capability supplies the final data.
    case staticSnapshot(WidgetSnapshotPayload)
    /// A reviewed capability implemented by MacMaxxing. Community packages cannot invent new names.
    case hostCapability(name: String)
    /// Fetches a JSON snapshot. The host still restricts requests to the declared HTTPS domains.
    case httpJSON(url: URL)
    /// Developer-mode escape hatch. Normal installs require an explicit shell-command grant.
    case commandJSON(executable: String, arguments: [String])

    private enum CodingKeys: String, CodingKey {
        case type
        case snapshot
        case name
        case url
        case executable
        case arguments
    }

    private enum Kind: String, Codable {
        case staticSnapshot
        case hostCapability
        case httpJSON
        case commandJSON
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .staticSnapshot:
            self = .staticSnapshot(try container.decode(WidgetSnapshotPayload.self, forKey: .snapshot))
        case .hostCapability:
            self = .hostCapability(name: try container.decode(String.self, forKey: .name))
        case .httpJSON:
            self = .httpJSON(url: try container.decode(URL.self, forKey: .url))
        case .commandJSON:
            self = .commandJSON(
                executable: try container.decode(String.self, forKey: .executable),
                arguments: try container.decodeIfPresent([String].self, forKey: .arguments) ?? []
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .staticSnapshot(let snapshot):
            try container.encode(Kind.staticSnapshot, forKey: .type)
            try container.encode(snapshot, forKey: .snapshot)
        case .hostCapability(let name):
            try container.encode(Kind.hostCapability, forKey: .type)
            try container.encode(name, forKey: .name)
        case .httpJSON(let url):
            try container.encode(Kind.httpJSON, forKey: .type)
            try container.encode(url, forKey: .url)
        case .commandJSON(let executable, let arguments):
            try container.encode(Kind.commandJSON, forKey: .type)
            try container.encode(executable, forKey: .executable)
            try container.encode(arguments, forKey: .arguments)
        }
    }
}

public struct WidgetPackageAuthor: Codable, Equatable, Sendable {
    public let name: String
    public let url: URL?

    public init(name: String, url: URL? = nil) {
        self.name = name
        self.url = url
    }
}

public struct WidgetPackagePresentation: Codable, Equatable, Sendable {
    public let title: String
    public let summary: String
    public let category: String
    public let systemImageName: String
    public let defaultSize: AppWidgetSize
    public let allowedSizes: [AppWidgetSize]
    public let accentHex: String?

    public init(
        title: String,
        summary: String,
        category: String,
        systemImageName: String,
        defaultSize: AppWidgetSize,
        allowedSizes: [AppWidgetSize],
        accentHex: String? = nil
    ) {
        self.title = title
        self.summary = summary
        self.category = category
        self.systemImageName = systemImageName
        self.defaultSize = defaultSize
        self.allowedSizes = allowedSizes
        self.accentHex = accentHex
    }
}

public struct WidgetPackageManifest: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let id: WidgetPackageID
    public let version: String
    public let minimumHostVersion: String
    public let author: WidgetPackageAuthor
    public let presentation: WidgetPackagePresentation
    public let source: WidgetPackageSource
    public let capabilities: Set<WidgetPackageCapability>
    public let allowedNetworkHosts: [String]
    public let refreshIntervalSeconds: Int

    public init(
        schemaVersion: Int = 1,
        id: WidgetPackageID,
        version: String,
        minimumHostVersion: String = "1.0.0",
        author: WidgetPackageAuthor,
        presentation: WidgetPackagePresentation,
        source: WidgetPackageSource,
        capabilities: Set<WidgetPackageCapability> = [],
        allowedNetworkHosts: [String] = [],
        refreshIntervalSeconds: Int = 300
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.version = version
        self.minimumHostVersion = minimumHostVersion
        self.author = author
        self.presentation = presentation
        self.source = source
        self.capabilities = capabilities
        self.allowedNetworkHosts = allowedNetworkHosts
        self.refreshIntervalSeconds = refreshIntervalSeconds
    }
}

public struct WidgetSnapshotRowPayload: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let value: String
    public let detail: String?

    public init(id: String? = nil, title: String, value: String, detail: String? = nil) {
        self.id = id ?? "\(title)-\(value)-\(detail ?? "")"
        self.title = title
        self.value = value
        self.detail = detail
    }
}

public struct WidgetSnapshotPayload: Codable, Equatable, Sendable {
    public let primaryText: String
    public let secondaryText: String?
    public let rows: [WidgetSnapshotRowPayload]
    public let updatedAt: Date?

    public init(
        primaryText: String,
        secondaryText: String? = nil,
        rows: [WidgetSnapshotRowPayload] = [],
        updatedAt: Date? = nil
    ) {
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.rows = rows
        self.updatedAt = updatedAt
    }
}

public enum WidgetPackageValidationError: Error, Equatable, LocalizedError {
    case unsupportedSchema
    case invalidIdentifier
    case invalidVersion
    case invalidPresentation
    case invalidAuthor
    case invalidSystemImage
    case invalidAccentColor
    case duplicateAllowedSize
    case invalidSnapshot
    case invalidHostCapability
    case invalidNetworkHost
    case excessiveNetworkHosts
    case invalidRefreshInterval
    case insecureNetworkURL
    case undeclaredNetworkHost
    case missingCapability(WidgetPackageCapability)
    case unsafeExecutable

    public var errorDescription: String? {
        switch self {
        case .unsupportedSchema: return L10n.tr("Widget paket sürümü desteklenmiyor.")
        case .invalidIdentifier: return L10n.tr("Widget kimliği geçersiz.")
        case .invalidVersion: return L10n.tr("Widget sürümü geçersiz.")
        case .invalidPresentation: return L10n.tr("Widget görünüm bilgileri geçersiz.")
        case .invalidAuthor: return L10n.tr("Widget üreticisi bilgisi eksik veya çok uzun.")
        case .invalidSystemImage: return L10n.tr("Widget geçerli bir SF Symbol kullanmalı.")
        case .invalidAccentColor: return L10n.tr("Widget vurgu rengi #RRGGBB biçiminde olmalı.")
        case .duplicateAllowedSize: return L10n.tr("Widget boyut listesinde aynı boyut birden fazla kez bulunamaz.")
        case .invalidSnapshot: return L10n.tr("Widget içeriği boş, çok uzun veya desteklenen düzene uygun değil.")
        case .invalidHostCapability: return L10n.tr("Widget tanınabilir bir host yeteneği adı kullanmalı.")
        case .invalidNetworkHost: return L10n.tr("Widget ağ izin listesinde yalnızca geçerli alan adları bulunabilir.")
        case .excessiveNetworkHosts: return L10n.tr("Widget yalnızca gerçekten kullandığı ağ alanını bildirmeli.")
        case .invalidRefreshInterval: return L10n.tr("Widget yenileme aralığı geçersiz.")
        case .insecureNetworkURL: return L10n.tr("Widget yalnızca güvenli HTTPS bağlantısı kullanabilir.")
        case .undeclaredNetworkHost: return L10n.tr("Widget ağ adresini izin listesinde belirtmemiş.")
        case .missingCapability(let capability): return L10n.tr("Widget gerekli \(capability.rawValue) yetkisini bildirmemiş.")
        case .unsafeExecutable: return L10n.tr("Widget komutu mutlak ve güvenli bir çalıştırılabilir dosya yolu kullanmalı.")
        }
    }
}

public enum WidgetPackageValidator {
    private static let identifierPattern = #"^[a-z0-9]+(?:[.-][a-z0-9]+){2,}$"#
    private static let versionPattern = #"^[0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?$"#
    private static let systemImagePattern = #"^[a-z0-9]+(?:[.-][a-z0-9]+)*$"#
    private static let hostCapabilityPattern = #"^[a-z][A-Za-z0-9]{1,63}$"#
    private static let networkHostPattern = #"^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$"#
    private static let maximumTitleCharacters = 32
    private static let maximumSummaryCharacters = 120
    private static let maximumCategoryCharacters = 24
    private static let maximumPrimaryTextCharacters = 48
    private static let maximumSecondaryTextCharacters = 120
    private static let maximumRows = 12
    private static let maximumRowTitleCharacters = 40
    private static let maximumRowValueCharacters = 48
    private static let maximumRowDetailCharacters = 120

    /// `systemImageExists` is supplied by the macOS host so Core stays independent of AppKit.
    /// Installations use it to reject names that match the syntax but are not real SF Symbols.
    public static func validate(
        _ manifest: WidgetPackageManifest,
        systemImageExists: ((String) -> Bool)? = nil
    ) throws {
        guard manifest.schemaVersion == 1 else { throw WidgetPackageValidationError.unsupportedSchema }
        try validateIdentity(
            id: manifest.id,
            version: manifest.version,
            minimumHostVersion: manifest.minimumHostVersion,
            author: manifest.author
        )
        try validatePresentation(manifest.presentation, systemImageExists: systemImageExists)
        try validateRefreshInterval(manifest.refreshIntervalSeconds)

        try validateNetworkHosts(manifest.allowedNetworkHosts)

        switch manifest.source {
        case .staticSnapshot(let snapshot):
            try validate(snapshot)
        case .hostCapability(let name):
            guard name.range(of: hostCapabilityPattern, options: .regularExpression) != nil else {
                throw WidgetPackageValidationError.invalidHostCapability
            }
        case .httpJSON(let url):
            guard manifest.capabilities.contains(.network) else {
                throw WidgetPackageValidationError.missingCapability(.network)
            }
            guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else {
                throw WidgetPackageValidationError.insecureNetworkURL
            }
            let declaredHosts = Set(manifest.allowedNetworkHosts.map { $0.lowercased() })
            guard declaredHosts.contains(host) else {
                throw WidgetPackageValidationError.undeclaredNetworkHost
            }
            guard declaredHosts.count == 1 else {
                throw WidgetPackageValidationError.excessiveNetworkHosts
            }
        case .commandJSON(let executable, _):
            guard manifest.capabilities.contains(.shellCommand) else {
                throw WidgetPackageValidationError.missingCapability(.shellCommand)
            }
            guard executable.hasPrefix("/"), !executable.contains("..") else {
                throw WidgetPackageValidationError.unsafeExecutable
            }
        }
    }

    // Shared by the v1 and v2 validators so presentation/network rules live in one place.
    static func validateIdentity(
        id: WidgetPackageID,
        version: String,
        minimumHostVersion: String,
        author: WidgetPackageAuthor
    ) throws {
        guard id.rawValue.range(of: identifierPattern, options: .regularExpression) != nil,
              id.rawValue.count <= 120 else {
            throw WidgetPackageValidationError.invalidIdentifier
        }
        guard version.range(of: versionPattern, options: .regularExpression) != nil,
              minimumHostVersion.range(of: versionPattern, options: .regularExpression) != nil else {
            throw WidgetPackageValidationError.invalidVersion
        }
        guard isCleanText(author.name, maximum: 80),
              author.url.map({ $0.scheme?.lowercased() == "https" && $0.host != nil }) ?? true else {
            throw WidgetPackageValidationError.invalidAuthor
        }
    }

    static func validatePresentation(
        _ presentation: WidgetPackagePresentation,
        systemImageExists: ((String) -> Bool)? = nil
    ) throws {
        guard isCleanText(presentation.title, maximum: maximumTitleCharacters),
              isCleanText(presentation.summary, maximum: maximumSummaryCharacters),
              isCleanText(presentation.category, maximum: maximumCategoryCharacters),
              !presentation.allowedSizes.isEmpty,
              presentation.allowedSizes.contains(presentation.defaultSize) else {
            throw WidgetPackageValidationError.invalidPresentation
        }
        guard presentation.systemImageName.range(of: systemImagePattern, options: .regularExpression) != nil,
              presentation.systemImageName.count <= 64,
              systemImageExists?(presentation.systemImageName) ?? true else {
            throw WidgetPackageValidationError.invalidSystemImage
        }
        if let accentHex = presentation.accentHex,
           AppColorValue(rawValue: accentHex) == nil {
            throw WidgetPackageValidationError.invalidAccentColor
        }
        guard Set(presentation.allowedSizes).count == presentation.allowedSizes.count else {
            throw WidgetPackageValidationError.duplicateAllowedSize
        }
    }

    static func validateRefreshInterval(_ seconds: Int) throws {
        guard (5...86_400).contains(seconds) else {
            throw WidgetPackageValidationError.invalidRefreshInterval
        }
    }

    private static func validate(_ snapshot: WidgetSnapshotPayload) throws {
        guard isCleanText(snapshot.primaryText, maximum: maximumPrimaryTextCharacters),
              snapshot.secondaryText.map({ isCleanText($0, maximum: maximumSecondaryTextCharacters) }) ?? true,
              snapshot.rows.count <= maximumRows else {
            throw WidgetPackageValidationError.invalidSnapshot
        }

        var rowIDs = Set<String>()
        for row in snapshot.rows {
            guard isCleanText(row.id, maximum: 80),
                  rowIDs.insert(row.id).inserted,
                  isCleanText(row.title, maximum: maximumRowTitleCharacters),
                  isCleanText(row.value, maximum: maximumRowValueCharacters),
                  row.detail.map({ isCleanText($0, maximum: maximumRowDetailCharacters) }) ?? true else {
                throw WidgetPackageValidationError.invalidSnapshot
            }
        }
    }

    static func validateNetworkHosts(_ hosts: [String]) throws {
        let normalized = hosts.map { $0.lowercased() }
        guard Set(normalized).count == normalized.count,
              hosts.count <= 8,
              hosts.allSatisfy({ host in
                  host == host.trimmingCharacters(in: .whitespacesAndNewlines)
                      && host == host.lowercased()
                      && host.range(of: networkHostPattern, options: .regularExpression) != nil
              }) else {
            throw WidgetPackageValidationError.invalidNetworkHost
        }
    }

    private static func isCleanText(_ value: String, maximum: Int) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty
            && trimmed == value
            && value.count <= maximum
            && value.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }
}

public enum WidgetInstallationOrigin: String, Codable, Equatable, Sendable {
    case official
    case community
    case developer
    case bundled
}

public struct InstalledWidgetPackage: Codable, Equatable, Identifiable, Sendable {
    public var id: WidgetPackageID { manifest.id }
    public let manifest: WidgetPackageManifest
    public let origin: WidgetInstallationOrigin
    public let installedAt: Date
    public let grantedCapabilities: Set<WidgetPackageCapability>

    public init(
        manifest: WidgetPackageManifest,
        origin: WidgetInstallationOrigin,
        installedAt: Date,
        grantedCapabilities: Set<WidgetPackageCapability> = []
    ) {
        self.manifest = manifest
        self.origin = origin
        self.installedAt = installedAt
        self.grantedCapabilities = grantedCapabilities
    }
}
