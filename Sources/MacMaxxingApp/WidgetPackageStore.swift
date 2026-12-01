import CryptoKit
import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

extension Notification.Name {
    static let macMaxxingWidgetPackagesDidChange = Notification.Name("MacMaxxingWidgetPackagesDidChange")
}

enum WidgetPackageStoreError: Error, Equatable, LocalizedError {
    case packageTooLarge
    case digestMismatch
    case identifierMismatch
    case versionMismatch
    case capabilityApprovalRequired(Set<WidgetPackageCapability>)
    case capabilityNotDeclared(Set<WidgetPackageCapability>)
    case developerModeRequired
    case hostUpdateRequired(Set<String>)
    case noPreviousVersion
    case reservedIdentifier
    case officialIdentifierRequired
    case catalogMetadataMismatch
    case revoked(WidgetRevocation)

    var errorDescription: String? {
        switch self {
        case .packageTooLarge:
            return L10n.tr("Widget paketi izin verilen boyuttan büyük.")
        case .digestMismatch:
            return L10n.tr("Widget paketinin bütünlük kontrolü başarısız oldu.")
        case .identifierMismatch:
            return L10n.tr("İndirilen widget kimliği katalog kaydıyla eşleşmiyor.")
        case .versionMismatch:
            return L10n.tr("İndirilen widget sürümü katalog kaydıyla eşleşmiyor.")
        case .capabilityApprovalRequired(let capabilities):
            return L10n.tr("Widget şu yetkiler için onay istiyor: \(Self.names(capabilities)).")
        case .capabilityNotDeclared(let capabilities):
            return L10n.tr("Onaylanan yetkiler pakette bildirilmemiş: \(Self.names(capabilities)).")
        case .developerModeRequired:
            return L10n.tr("Yerel veya imzasız widget kurmak için geliştirici modu gerekli.")
        case .hostUpdateRequired:
            return L10n.tr("Bu widget için MacMaxxing güncellemesi gerekiyor.")
        case .noPreviousVersion:
            return L10n.tr("Bu widget için geri dönülecek önceki sürüm yok.")
        case .reservedIdentifier:
            return L10n.tr("Bu widget kimliği yalnızca MacMaxxing ile gelen paketlere ayrılmıştır.")
        case .officialIdentifierRequired:
            return L10n.tr("Resmi kaynaktan gelen widget'ın kimliği MacMaxxing önekiyle başlamalı.")
        case .catalogMetadataMismatch:
            return L10n.tr("İndirilen widget'ın yetenekleri veya alan adları katalog kaydıyla eşleşmiyor.")
        case .revoked:
            return L10n.tr("Bu widget sürümü iptal edildi ve kurulamaz.")
        }
    }

    private static func names(_ capabilities: Set<WidgetPackageCapability>) -> String {
        capabilities.map(\.title).sorted().joined(separator: ", ")
    }
}

/// A v2 package as installed: the envelope plus where it came from and which version it replaced.
struct InstalledPackageRecord: Codable, Equatable, Sendable {
    let envelope: WidgetPackageEnvelope
    let origin: WidgetInstallationOrigin
    let installedAt: Date
    let previousVersion: String?
    /// Set by `rollback`: the version the user rolled back from, so bundled installs don't undo it.
    let rolledBackFrom: String?

    init(
        envelope: WidgetPackageEnvelope,
        origin: WidgetInstallationOrigin,
        installedAt: Date,
        previousVersion: String?,
        rolledBackFrom: String? = nil
    ) {
        self.envelope = envelope
        self.origin = origin
        self.installedAt = installedAt
        self.previousVersion = previousVersion
        self.rolledBackFrom = rolledBackFrom
    }

    /// "Resmi" is a property of the record, never of the id prefix alone: the id is official
    /// **and** the package came from the app bundle or from an official entry of the signed catalog.
    var isTrustedOfficial: Bool {
        envelope.manifest.id.isOfficial && (origin == .bundled || origin == .official)
    }
}

actor WidgetPackageStore {
    static let maximumManifestBytes = 512 * 1_024
    private static let maximumRecordBytes = WidgetPackageV2Validator.maximumEnvelopeBytes * 2

    private let fileManager: FileManager
    private let rootURL: URL
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let supportsCapability: @Sendable (WidgetCapabilityRequirement) async -> Bool
    private let hostVersion: String
    private let revocationCheck: @Sendable (WidgetPackageID, String) async -> WidgetRevocation?
    private let log: @Sendable (String) -> Void

    static var currentHostVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    /// `supportsCapability` decides whether the host provides a capability a v2 package requires.
    /// The default supports nothing, so packages that declare capabilities are rejected; the app
    /// must pass the real `WidgetCapabilityRegistry.supports`.
    init(
        fileManager: FileManager = .default,
        rootURL: URL? = nil,
        supportsCapability: @escaping @Sendable (WidgetCapabilityRequirement) async -> Bool = { _ in false },
        hostVersion: String = WidgetPackageStore.currentHostVersion,
        revocationCheck: @escaping @Sendable (WidgetPackageID, String) async -> WidgetRevocation? = { _, _ in nil },
        log: @escaping @Sendable (String) -> Void = { NSLog("MacMaxxing: %@", $0) }
    ) {
        self.fileManager = fileManager
        self.supportsCapability = supportsCapability
        self.hostVersion = hostVersion
        self.revocationCheck = revocationCheck
        self.log = log
        self.rootURL = rootURL ?? Self.defaultRootURL(fileManager: fileManager)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        self.encoder = encoder
    }

    func installedPackages() throws -> [InstalledWidgetPackage] {
        guard fileManager.fileExists(atPath: rootURL.path) else { return [] }
        return try fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension == "mxwidget" }
        .compactMap { url in
            guard let data = try? BoundedFileReader.read(url, maximumBytes: Self.maximumManifestBytes) else { return nil }
            guard let package = try? decoder.decode(InstalledWidgetPackage.self, from: data),
                  (try? Self.validateForHost(package.manifest)) != nil else {
                return nil
            }
            return package
        }
        .sorted { $0.manifest.presentation.title.localizedCaseInsensitiveCompare($1.manifest.presentation.title) == .orderedAscending }
    }

    func package(id: WidgetPackageID) throws -> InstalledWidgetPackage? {
        try installedPackages().first { $0.id == id }
    }

    @discardableResult
    func installDeveloperManifest(
        data: Data,
        approvedCapabilities: Set<WidgetPackageCapability> = [],
        developerModeEnabled: Bool
    ) throws -> InstalledWidgetPackage {
        guard developerModeEnabled else { throw WidgetPackageStoreError.developerModeRequired }
        guard data.count <= Self.maximumManifestBytes else { throw WidgetPackageStoreError.packageTooLarge }
        let manifest = try decoder.decode(WidgetPackageManifest.self, from: data)
        return try install(
            manifest: manifest,
            origin: .developer,
            approvedCapabilities: approvedCapabilities,
            developerModeEnabled: developerModeEnabled
        )
    }

    func remove(id: WidgetPackageID) throws {
        try Self.requireValidIdentifier(id)
        for url in [packageURL(for: id), try packageDirectoryURL(for: id)]
        where fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    // MARK: - v2 envelopes

    /// Every installed package as an envelope: v2 directories first, then legacy top-level v1 files
    /// (upgraded with `upgradedEnvelope()`), unless a v2 directory already holds the same id.
    func installedEnvelopes() throws -> [InstalledPackageRecord] {
        var records: [InstalledPackageRecord] = []
        if fileManager.fileExists(atPath: rootURL.path) {
            let entries = try fileManager.contentsOfDirectory(
                at: rootURL,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            for url in entries where (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                guard let record = readRecord(in: url) else { continue }
                if let violation = Self.loadViolation(of: record, directory: url, fileManager: fileManager) {
                    quarantine(url, reason: violation)
                    continue
                }
                records.append(record)
            }
        }
        let known = Set(records.map(\.envelope.manifest.id))
        for package in try installedPackages() where !known.contains(package.id) {
            // Legacy v1 files are re-validated like directories: an official id needs a bundled or official origin.
            do {
                try Self.checkIdentifier(package.id, origin: package.origin)
            } catch {
                quarantine(packageURL(for: package.id), reason: "legacy record \(package.id.rawValue) has origin \(package.origin.rawValue)")
                continue
            }
            guard let data = try? encoder.encode(package.manifest),
                  let document = try? WidgetPackageDocument.decode(data) else { continue }
            records.append(InstalledPackageRecord(
                envelope: document.upgradedEnvelope(),
                origin: package.origin,
                installedAt: package.installedAt,
                previousVersion: nil
            ))
        }
        return records.sorted {
            $0.envelope.manifest.presentation.title
                .localizedCaseInsensitiveCompare($1.envelope.manifest.presentation.title) == .orderedAscending
        }
    }

    /// Why a persisted record may not be listed (nil when it passes): the record's id must be the directory
    /// name and match `current.mxwidget`, and its origin must be allowed for the id.
    private static func loadViolation(of record: InstalledPackageRecord, directory: URL, fileManager: FileManager) -> String? {
        let id = record.envelope.manifest.id
        guard id.rawValue == directory.lastPathComponent else {
            return "record id \(id.rawValue) differs from directory \(directory.lastPathComponent)"
        }
        guard let data = try? BoundedFileReader.read(
                directory.appendingPathComponent("current.mxwidget"),
                maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes
              ),
              let document = try? WidgetPackageDocument.decode(data) else {
            return "current.mxwidget of \(id.rawValue) is missing or unreadable"
        }
        let current = document.upgradedEnvelope().manifest
        guard current.id == id, current.version == record.envelope.manifest.version else {
            return "current.mxwidget of \(id.rawValue) does not match its record"
        }
        do {
            try checkIdentifier(id, origin: record.origin)
        } catch {
            return "origin \(record.origin.rawValue) is not allowed for \(id.rawValue)"
        }
        return nil
    }

    /// Moves a rule-breaking record out of `Widgets/` into `Widgets/.quarantine/<name>-<date>/`; it is never listed.
    private func quarantine(_ url: URL, reason: String) {
        log("Widget quarantined (\(url.lastPathComponent)): \(reason)")
        let stamp = Self.quarantineStamp.string(from: Date())
        let base = rootURL.appendingPathComponent(".quarantine", isDirectory: true)
        var target = base.appendingPathComponent("\(url.lastPathComponent)-\(stamp)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
            if fileManager.fileExists(atPath: target.path) {
                target = base.appendingPathComponent("\(url.lastPathComponent)-\(stamp)-\(UUID().uuidString.prefix(8))", isDirectory: true)
            }
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
                try fileManager.moveItem(at: url, to: target.appendingPathComponent(url.lastPathComponent))
            } else {
                try fileManager.moveItem(at: url, to: target)
            }
        } catch {
            log("Widget quarantine of \(url.lastPathComponent) failed: \(error.localizedDescription)")
        }
    }

    private static let quarantineStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    /// Installs a package downloaded for a signed catalog `entry`. The manifest must match the entry
    /// (id, version, capability names, network hosts), the host must be new enough, a revoked version
    /// is refused, and the origin follows the entry: `.official` only for an official entry (whose id
    /// then must carry the official prefix), otherwise `.community`.
    @discardableResult
    func installFromCatalog(entry: WidgetCatalogEntry, data: Data) async throws -> InstalledPackageRecord {
        let origin: WidgetInstallationOrigin = entry.isOfficial ? .official : .community
        try Self.checkIdentifier(entry.id, origin: origin)
        guard data.count <= WidgetPackageV2Validator.maximumEnvelopeBytes else {
            throw WidgetPackageStoreError.packageTooLarge
        }
        guard Self.sha256(data) == entry.sha256.lowercased() else { throw WidgetPackageStoreError.digestMismatch }
        let manifest = try WidgetPackageDocument.decode(data).upgradedEnvelope().manifest
        guard manifest.id == entry.id else { throw WidgetPackageStoreError.identifierMismatch }
        guard manifest.version == entry.version else { throw WidgetPackageStoreError.versionMismatch }
        guard Set(manifest.capabilities.map(\.name)) == Set(entry.capabilities),
              Set(manifest.allowedNetworkHosts.map { $0.lowercased() }) == Set(entry.networkHosts.map { $0.lowercased() }) else {
            throw WidgetPackageStoreError.catalogMetadataMismatch
        }
        for required in [entry.minimumHostVersion, manifest.minimumHostVersion]
        where VersionComparator.is(required, newerThan: hostVersion) {
            throw WidgetPackageStoreError.hostUpdateRequired(["MacMaxxing \(required)"])
        }
        if let revocation = await revocationCheck(entry.id, entry.version) {
            throw WidgetPackageStoreError.revoked(revocation)
        }
        return try await installEnvelope(data: data, origin: origin, expectedSHA256: entry.sha256)
    }

    /// Validates and installs a v1 or v2 package file. The previous current version (if any, and a
    /// different version) is kept for `rollback`.
    @discardableResult
    func installEnvelope(
        data: Data,
        origin: WidgetInstallationOrigin,
        expectedSHA256: String?
    ) async throws -> InstalledPackageRecord {
        guard data.count <= WidgetPackageV2Validator.maximumEnvelopeBytes else {
            throw WidgetPackageStoreError.packageTooLarge
        }
        if let expectedSHA256, Self.sha256(data) != expectedSHA256.lowercased() {
            throw WidgetPackageStoreError.digestMismatch
        }
        let document = try WidgetPackageDocument.decode(data)
        if case .v2(let envelope) = document {
            try WidgetPackageV2Validator.validate(envelope, byteCount: data.count) { symbolName in
                NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil
            }
        }
        let envelope = document.upgradedEnvelope()
        try Self.checkIdentifier(envelope.manifest.id, origin: origin)
        let unsupported = await unsupportedCapabilities(in: envelope.manifest)
        guard unsupported.isEmpty else { throw WidgetPackageStoreError.hostUpdateRequired(unsupported) }

        // No suspension points below: the write sequence is not interleaved with other store calls.
        let id = envelope.manifest.id
        let directory = try packageDirectoryURL(for: id)
        let existing = readRecord(in: directory)
        let legacy = existing == nil ? readLegacyPackage(id: id) : nil
        var previousVersion: String?
        if let existing {
            previousVersion = existing.previousVersion
            if existing.envelope.manifest.version != envelope.manifest.version,
               let currentData = try? BoundedFileReader.read(
                   directory.appendingPathComponent("current.mxwidget"),
                   maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes
               ) {
                try writePrevious(data: currentData, record: existing, in: directory)
                previousVersion = existing.envelope.manifest.version
            }
        } else if let legacy, legacy.manifest.version != envelope.manifest.version,
                  let legacyData = try? encoder.encode(legacy.manifest),
                  let document = try? WidgetPackageDocument.decode(legacyData) {
            let legacyRecord = InstalledPackageRecord(
                envelope: document.upgradedEnvelope(),
                origin: legacy.origin,
                installedAt: legacy.installedAt,
                previousVersion: nil
            )
            try writePrevious(data: legacyData, record: legacyRecord, in: directory)
            previousVersion = legacy.manifest.version
        }
        let record = InstalledPackageRecord(
            envelope: envelope,
            origin: origin,
            installedAt: Date(),
            previousVersion: previousVersion
        )
        try PrivateFileWriter.write(data, to: directory.appendingPathComponent("current.mxwidget"), fileManager: fileManager)
        try PrivateFileWriter.write(try encoder.encode(record), to: directory.appendingPathComponent("record.json"), fileManager: fileManager)
        if legacy != nil { try? fileManager.removeItem(at: packageURL(for: id)) }
        return record
    }

    /// Capabilities the manifest requires that this host cannot provide; installing such a
    /// package fails with `hostUpdateRequired`. Lets callers reject before asking for consent.
    func unsupportedCapabilities(in manifest: WidgetPackageV2Manifest) async -> Set<String> {
        var unsupported: Set<String> = []
        for requirement in manifest.capabilities where await !supportsCapability(requirement) {
            unsupported.insert(requirement.name)
        }
        return unsupported
    }

    private func writePrevious(data: Data, record: InstalledPackageRecord, in directory: URL) throws {
        try PrivateFileWriter.write(data, to: directory.appendingPathComponent("previous.mxwidget"), fileManager: fileManager)
        try PrivateFileWriter.write(try encoder.encode(record), to: directory.appendingPathComponent("previous.json"), fileManager: fileManager)
    }

    private func readLegacyPackage(id: WidgetPackageID) -> InstalledWidgetPackage? {
        guard let data = try? BoundedFileReader.read(packageURL(for: id), maximumBytes: Self.maximumManifestBytes),
              let package = try? decoder.decode(InstalledWidgetPackage.self, from: data),
              package.id == id,
              (try? Self.validateForHost(package.manifest)) != nil else { return nil }
        return package
    }

    /// Makes the single kept previous version current again. The version rolled back from is discarded.
    @discardableResult
    func rollback(id: WidgetPackageID) throws -> InstalledPackageRecord {
        try Self.requireValidIdentifier(id)
        let directory = try packageDirectoryURL(for: id)
        let previousURL = directory.appendingPathComponent("previous.mxwidget")
        let previousRecordURL = directory.appendingPathComponent("previous.json")
        guard let previousData = try? BoundedFileReader.read(previousURL, maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes),
              let previousRecordData = try? BoundedFileReader.read(previousRecordURL, maximumBytes: Self.maximumRecordBytes),
              let previous = try? decoder.decode(InstalledPackageRecord.self, from: previousRecordData),
              previous.envelope.manifest.id == id,
              let previousDocument = try? WidgetPackageDocument.decode(previousData),
              previousDocument.upgradedEnvelope().manifest.id == id,
              previousDocument.upgradedEnvelope().manifest.version == previous.envelope.manifest.version else {
            throw WidgetPackageStoreError.noPreviousVersion
        }
        let restored = InstalledPackageRecord(
            envelope: previous.envelope,
            origin: previous.origin,
            installedAt: previous.installedAt,
            previousVersion: nil,
            rolledBackFrom: readRecord(in: directory)?.envelope.manifest.version
        )
        try PrivateFileWriter.write(previousData, to: directory.appendingPathComponent("current.mxwidget"), fileManager: fileManager)
        try PrivateFileWriter.write(try encoder.encode(restored), to: directory.appendingPathComponent("record.json"), fileManager: fileManager)
        try? fileManager.removeItem(at: previousURL)
        try? fileManager.removeItem(at: previousRecordURL)
        return restored
    }

    private func readRecord(in directory: URL) -> InstalledPackageRecord? {
        guard let data = try? BoundedFileReader.read(
            directory.appendingPathComponent("record.json"),
            maximumBytes: Self.maximumRecordBytes
        ) else { return nil }
        return try? decoder.decode(InstalledPackageRecord.self, from: data)
    }

    private static let identifierPattern = #"^[a-z0-9]+(?:[.-][a-z0-9]+){2,}$"#

    /// Ids become directory/file names, so only well-formed reverse-domain ids may reach the disk.
    private static func requireValidIdentifier(_ id: WidgetPackageID) throws {
        guard id.rawValue.count <= 120,
              id.rawValue.range(of: identifierPattern, options: .regularExpression) != nil else {
            throw WidgetPackageValidationError.invalidIdentifier
        }
    }

    private func packageDirectoryURL(for id: WidgetPackageID) throws -> URL {
        try Self.requireValidIdentifier(id)
        return rootURL.appendingPathComponent(id.rawValue, isDirectory: true)
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func boundedData(from url: URL, session: URLSession, maximumBytes: Int = maximumManifestBytes) async throws -> Data {
        guard url.scheme?.lowercased() == "https" else { throw WidgetPackageValidationError.insecureNetworkURL }
        let (bytes, response) = try await session.bytes(from: url)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              http.url?.scheme?.lowercased() == "https" else { throw URLError(.badServerResponse) }
        guard maximumBytes >= 0, response.expectedContentLength <= maximumBytes else {
            throw WidgetPackageStoreError.packageTooLarge
        }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < maximumBytes else { throw WidgetPackageStoreError.packageTooLarge }
            data.append(byte)
        }
        return data
    }

    /// Trust follows the record, not the id: an id with the official prefix (`WidgetPackageID.officialPrefix`)
    /// may only be installed from the app bundle or from an official entry of the signed catalog;
    /// an `.official` origin needs the prefix; community installs never carry it, and developer installs
    /// do not either, except in debug builds (`#if DEBUG`) where a local package may take it for testing.
    static func checkIdentifier(_ id: WidgetPackageID, origin: WidgetInstallationOrigin) throws {
        switch origin {
        case .bundled:
            return
        case .official:
            guard id.isOfficial else { throw WidgetPackageStoreError.officialIdentifierRequired }
        case .community:
            guard !id.isOfficial else { throw WidgetPackageStoreError.reservedIdentifier }
        case .developer:
            #if DEBUG
            // Debug builds only: the team can test official packages from a local file or folder.
            // The record keeps origin `.developer`, so `isTrustedOfficial` stays false.
            return
            #else
            guard !id.isOfficial else { throw WidgetPackageStoreError.reservedIdentifier }
            #endif
        }
    }

    private func install(
        manifest: WidgetPackageManifest,
        origin: WidgetInstallationOrigin,
        approvedCapabilities: Set<WidgetPackageCapability>,
        developerModeEnabled: Bool
    ) throws -> InstalledWidgetPackage {
        try Self.validateForHost(manifest)
        try Self.checkIdentifier(manifest.id, origin: origin)
        let undeclared = approvedCapabilities.subtracting(manifest.capabilities)
        guard undeclared.isEmpty else { throw WidgetPackageStoreError.capabilityNotDeclared(undeclared) }
        let sensitive = Set(manifest.capabilities.filter(\.isSensitive))
        let missingApprovals = sensitive.subtracting(approvedCapabilities)
        guard missingApprovals.isEmpty else {
            throw WidgetPackageStoreError.capabilityApprovalRequired(missingApprovals)
        }
        if origin == .developer, !developerModeEnabled {
            throw WidgetPackageStoreError.developerModeRequired
        }

        let record = InstalledWidgetPackage(
            manifest: manifest,
            origin: origin,
            installedAt: Date(),
            grantedCapabilities: approvedCapabilities.intersection(manifest.capabilities)
        )
        let data = try encoder.encode(record)
        try PrivateFileWriter.write(data, to: packageURL(for: manifest.id), fileManager: fileManager)
        return record
    }

    private func packageURL(for id: WidgetPackageID) -> URL {
        let safeName = id.rawValue.replacingOccurrences(of: "/", with: "-")
        return rootURL.appendingPathComponent(safeName).appendingPathExtension("mxwidget")
    }

    private static func validateForHost(_ manifest: WidgetPackageManifest) throws {
        try WidgetPackageValidator.validate(manifest) { symbolName in
            NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil
        }
    }

    private static func defaultRootURL(fileManager: FileManager) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("Widgets", isDirectory: true)
    }
}

@MainActor
final class WidgetMarketplacePreferences {
    private enum Key {
        static let developerMode = "widgetDeveloperMode"
        static let librarySortOrder = "widgetLibrarySortOrder"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
    }

    var developerModeEnabled: Bool {
        get { defaults.bool(forKey: Key.developerMode) }
        set { defaults.set(newValue, forKey: Key.developerMode) }
    }

    /// The Widget Library's card order; an unknown stored value falls back to the default.
    var librarySortOrder: WidgetLibrarySortOrder {
        get { defaults.string(forKey: Key.librarySortOrder).flatMap(WidgetLibrarySortOrder.init(rawValue:)) ?? .recommended }
        set { defaults.set(newValue.rawValue, forKey: Key.librarySortOrder) }
    }
}
