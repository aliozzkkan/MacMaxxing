import Combine
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// An available update for an installed package, as the library lists it.
struct WidgetUpdateOffer: Equatable, Identifiable {
    let entry: WidgetCatalogEntry
    let installedVersion: String
    /// Capabilities / hosts of the new version that the earlier grant does not cover.
    let newCapabilities: [String]
    let newHosts: [String]
    /// The new version needs a newer MacMaxxing than the running one; updating is refused until then.
    let needsHostUpdate: Bool
    /// In the app language, else English, else Turkish.
    let releaseNotes: String

    var id: WidgetPackageID { entry.id }

    static func releaseNote(from notes: [String: String], languages: [String]) -> String {
        func note(_ code: String) -> String? {
            guard let text = notes.first(where: { $0.key.lowercased() == code })?.value
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            return text
        }
        for language in languages {
            let code = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if let text = note(code) { return text }
        }
        return note("en") ?? note("tr") ?? ""
    }
}

enum WidgetUpdateError: Error, Equatable, LocalizedError {
    /// No explicit user approval was supplied.
    case approvalRequired
    /// The approval does not cover the downloaded package (other id/version, or more permissions than shown).
    case approvalMismatch

    var errorDescription: String? {
        switch self {
        case .approvalRequired: return L10n.tr("Güncelleme için onay gerekli.")
        case .approvalMismatch: return L10n.tr("İndirilen widget onaylanan sürümle eşleşmiyor.")
        }
    }
}

/// What the update service needs from the catalog client (an actor in the app, a stub in tests).
protocol WidgetUpdateCatalog: Sendable {
    func snapshot() async -> WidgetCatalogSnapshot?
    func download(_ entry: WidgetCatalogEntry) async throws -> Data
}

extension WidgetCatalogClient: WidgetUpdateCatalog {}

/// Detects catalog updates for installed packages and installs them only after the user approved them.
/// Nothing is installed automatically; a refresh only changes `offers`.
@MainActor
final class WidgetUpdateService: ObservableObject {
    @Published private(set) var offers: [WidgetUpdateOffer] = []

    var availableCount: Int { offers.count }

    private let catalog: any WidgetUpdateCatalog
    private let store: WidgetPackageStore
    private let consent: PackageConsentGate
    private let permissions: WidgetPermissionStore
    private let revocations: WidgetRevocationGate?
    private let hostVersion: String
    private let languages: () -> [String]
    private var recomputeTask: Task<Void, Never>?
    private var recomputeGeneration = 0
    private var cancellables = Set<AnyCancellable>()

    init(
        catalog: any WidgetUpdateCatalog,
        store: WidgetPackageStore,
        consent: PackageConsentGate,
        permissions: WidgetPermissionStore,
        revocations: WidgetRevocationGate? = nil,
        hostVersion: String = WidgetPackageStore.currentHostVersion,
        languages: @escaping () -> [String] = { PackageWidgetLocale.currentLanguages },
        observesNotifications: Bool = true
    ) {
        self.catalog = catalog
        self.store = store
        self.consent = consent
        self.permissions = permissions
        self.revocations = revocations
        self.hostVersion = hostVersion
        self.languages = languages
        guard observesNotifications else { return }
        let center = NotificationCenter.default
        center.publisher(for: .macMaxxingWidgetCatalogDidChange)
            .merge(with: center.publisher(for: .macMaxxingWidgetPackagesDidChange))
            .sink { [weak self] _ in Task { @MainActor [weak self] in self?.recompute() } }
            .store(in: &cancellables)
        revocations?.changes
            .sink { [weak self] in self?.recompute() }
            .store(in: &cancellables)
    }

    /// Recomputes the offers in the background; `refreshOffers()` is the awaitable form.
    func recompute() {
        recomputeTask?.cancel()
        recomputeTask = Task { [weak self] in await self?.refreshOffers() }
    }

    func refreshOffers() async {
        recomputeGeneration += 1
        let generation = recomputeGeneration
        let computed = await computeOffers()
        // A newer recompute started meanwhile: its result wins.
        guard generation == recomputeGeneration else { return }
        if computed != offers { offers = computed }
    }

    func offer(for id: WidgetPackageID) -> WidgetUpdateOffer? { offers.first { $0.id == id } }

    /// URL of the "Şikâyet et" link for a library card.
    func reportURL(for id: WidgetPackageID, version: String) -> URL { WidgetReportURL.make(id: id, version: version) }

    // MARK: - Update

    /// Downloads the offered package and builds the consent request the sheet shows (new permissions + notes).
    func prepare(_ offer: WidgetUpdateOffer) async throws -> PackageConsentRequest {
        let data = try await catalog.download(offer.entry)
        let manifest = try verifiedManifest(of: data, for: offer.entry)
        return consent.requestForUpdating(entry: offer.entry, manifest: manifest, languages: languages())
    }

    /// Installs the offer after the user approved `request` (nil = no approval, nothing happens). The bytes are
    /// downloaded again and verified against the signed digest; the grant grows only by what the request showed.
    func update(_ offer: WidgetUpdateOffer, approving request: PackageConsentRequest?) async throws {
        guard let request else { throw WidgetUpdateError.approvalRequired }
        let entry = offer.entry
        guard request.isUpdate, request.manifest.id == entry.id, request.manifest.version == entry.version else {
            throw WidgetUpdateError.approvalMismatch
        }
        let data = try await catalog.download(entry)
        guard WidgetPackageStore.sha256(data) == entry.sha256.lowercased() else {
            throw WidgetPackageStoreError.digestMismatch
        }
        let manifest = try verifiedManifest(of: data, for: entry)
        // The downloaded package may not ask for more than the user saw.
        let current = consent.requestForUpdating(entry: entry, manifest: manifest, languages: languages())
        guard current.grantedCapabilityNames.isSubset(of: request.grantedCapabilityNames),
              Set(current.newHosts).isSubset(of: Set(request.newHosts)),
              request.grantedCapabilityNames.isSubset(of: Set(manifest.capabilities.map(\.name))) else {
            throw WidgetUpdateError.approvalMismatch
        }
        try await store.installFromCatalog(entry: entry, data: data)
        consent.approve(request)
        NotificationCenter.default.post(name: .macMaxxingWidgetPackagesDidChange, object: nil)
        await refreshOffers()
    }

    /// Updates every offer that has an approved request (matched by package id); one failure does not stop the rest.
    func updateAll(
        _ offers: [WidgetUpdateOffer],
        approving requests: [PackageConsentRequest]
    ) async -> [WidgetPackageID: Result<Void, Error>] {
        let byID = Dictionary(requests.map { ($0.manifest.id, $0) }, uniquingKeysWith: { first, _ in first })
        var results: [WidgetPackageID: Result<Void, Error>] = [:]
        for offer in offers {
            do {
                try await update(offer, approving: byID[offer.id])
                results[offer.id] = .success(())
            } catch {
                results[offer.id] = .failure(error)
            }
        }
        return results
    }

    /// Makes the kept previous version current again; the offer for the version rolled back from stays hidden.
    func rollback(_ id: WidgetPackageID) async throws {
        try await store.rollback(id: id)
        NotificationCenter.default.post(name: .macMaxxingWidgetPackagesDidChange, object: nil)
        await refreshOffers()
    }

    // MARK: - Offers

    private func computeOffers() async -> [WidgetUpdateOffer] {
        guard let snapshot = await catalog.snapshot(),
              let records = try? await store.installedEnvelopes() else { return [] }
        var newest: [WidgetPackageID: WidgetCatalogEntry] = [:]
        for entry in snapshot.index.packages {
            if let known = newest[entry.id], !VersionComparator.is(entry.version, newerThan: known.version) { continue }
            newest[entry.id] = entry
        }
        let languages = languages()
        var result: [WidgetUpdateOffer] = []
        for record in records {
            let manifest = record.envelope.manifest
            guard record.origin != .developer, let entry = newest[manifest.id],
                  VersionComparator.is(entry.version, newerThan: manifest.version) else { continue }
            if let rolledBack = record.rolledBackFrom, !VersionComparator.is(entry.version, newerThan: rolledBack) { continue }
            if revocations?.revocation(for: entry.id, version: entry.version) != nil { continue }
            if snapshot.revocations?.revocation(for: entry.id, version: entry.version) != nil { continue }
            let grant = permissions.grant(for: entry.id)
            result.append(WidgetUpdateOffer(
                entry: entry,
                installedVersion: manifest.version,
                newCapabilities: entry.capabilities.filter { !(grant?.capabilities.contains($0) ?? false) },
                newHosts: entry.networkHosts.filter { !(grant?.networkHosts.contains($0) ?? false) },
                needsHostUpdate: VersionComparator.is(entry.minimumHostVersion, newerThan: hostVersion),
                releaseNotes: WidgetUpdateOffer.releaseNote(from: entry.releaseNotes, languages: languages)
            ))
        }
        return result.sorted { $0.entry.title.localizedCaseInsensitiveCompare($1.entry.title) == .orderedAscending }
    }

    private func verifiedManifest(of data: Data, for entry: WidgetCatalogEntry) throws -> WidgetPackageV2Manifest {
        guard let document = try? WidgetPackageDocument.decode(data) else { throw WidgetPackageStoreError.catalogMetadataMismatch }
        let manifest = document.upgradedEnvelope().manifest
        guard manifest.id == entry.id else { throw WidgetPackageStoreError.identifierMismatch }
        guard manifest.version == entry.version else { throw WidgetPackageStoreError.versionMismatch }
        return manifest
    }
}
