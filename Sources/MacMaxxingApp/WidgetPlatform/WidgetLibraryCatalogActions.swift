import AppKit
import Foundation
import MacMaxxingCore

/// What the Widget Library does with the signed catalog: install, update, update all, roll back, report.
/// Every install or update waits for the user's approval of the consent request this object hands out;
/// nothing reaches the package store before `approve()`.
@MainActor
final class WidgetLibraryCatalogActions: ObservableObject {
    enum Pending: Equatable, Identifiable {
        case install(WidgetCatalogEntry, PackageConsentRequest)
        case update(WidgetUpdateOffer, PackageConsentRequest)
        case updateAll([WidgetUpdateOffer], [PackageConsentRequest])

        var id: String { requests.map(\.id).joined(separator: ",") }

        var requests: [PackageConsentRequest] {
            switch self {
            case .install(_, let request), .update(_, let request): return [request]
            case .updateAll(_, let requests): return requests
            }
        }
    }

    @Published private(set) var pending: Pending?
    @Published private(set) var busy: Set<WidgetPackageID> = []
    @Published var statusText: String?

    private let catalog: any WidgetUpdateCatalog
    private let store: WidgetPackageStore
    private let consent: PackageConsentGate
    private let updates: WidgetUpdateService
    private let openURL: @MainActor (URL) -> Void

    init(
        catalog: any WidgetUpdateCatalog,
        store: WidgetPackageStore,
        consent: PackageConsentGate,
        updates: WidgetUpdateService,
        openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) {
        self.catalog = catalog
        self.store = store
        self.consent = consent
        self.updates = updates
        self.openURL = openURL
    }

    // MARK: Install from the catalog

    /// Downloads and verifies the package of `entry`, then asks for consent. Nothing is installed yet.
    func requestInstall(_ entry: WidgetCatalogEntry) async {
        guard pending == nil, !busy.contains(entry.id) else { return }
        busy.insert(entry.id)
        defer { busy.remove(entry.id) }
        do {
            let data = try await catalog.download(entry)
            guard WidgetPackageStore.sha256(data) == entry.sha256.lowercased() else {
                throw WidgetPackageStoreError.digestMismatch
            }
            guard let document = try? WidgetPackageDocument.decode(data) else {
                throw WidgetPackageStoreError.catalogMetadataMismatch
            }
            let manifest = document.upgradedEnvelope().manifest
            guard manifest.id == entry.id else { throw WidgetPackageStoreError.identifierMismatch }
            guard manifest.version == entry.version else { throw WidgetPackageStoreError.versionMismatch }
            let unsupported = await store.unsupportedCapabilities(in: manifest)
            guard unsupported.isEmpty else { throw WidgetPackageStoreError.hostUpdateRequired(unsupported) }
            statusText = nil
            pending = .install(entry, consent.requestForInstalling(document, origin: entry.isOfficial ? .official : .community))
        } catch {
            statusText = error.localizedDescription
        }
    }

    // MARK: Updates

    func requestUpdate(_ offer: WidgetUpdateOffer) async {
        guard pending == nil, !busy.contains(offer.id) else { return }
        guard !offer.needsHostUpdate else {
            statusText = L10n.tr("Bu güncelleme için önce MacMaxxing'i güncelleyin.")
            return
        }
        busy.insert(offer.id)
        defer { busy.remove(offer.id) }
        do {
            let request = try await updates.prepare(offer)
            statusText = nil
            pending = .update(offer, request)
        } catch {
            statusText = error.localizedDescription
        }
    }

    /// One consent sheet for every update that does not need a newer MacMaxxing; a package that cannot be
    /// prepared is left out and named in the status line.
    func requestUpdateAll() async {
        guard pending == nil else { return }
        let offers = updates.offers.filter { !$0.needsHostUpdate }
        guard !offers.isEmpty else { return }
        var prepared: [WidgetUpdateOffer] = []
        var requests: [PackageConsentRequest] = []
        var failed: [String] = []
        busy.formUnion(offers.map(\.id))
        defer { busy.subtract(offers.map(\.id)) }
        for offer in offers {
            do {
                requests.append(try await updates.prepare(offer))
                prepared.append(offer)
            } catch {
                failed.append(offer.entry.title)
            }
        }
        statusText = failed.isEmpty ? nil : L10n.tr("Hazırlanamadı: \(failed.joined(separator: ", "))")
        if !prepared.isEmpty { pending = .updateAll(prepared, requests) }
    }

    // MARK: Approval

    func cancel() {
        pending = nil
    }

    /// Runs the approved action and returns the ids that are now installed or updated.
    @discardableResult
    func approve() async -> [WidgetPackageID] {
        guard let action = pending else { return [] }
        pending = nil
        switch action {
        case .install(let entry, let request):
            busy.insert(entry.id)
            defer { busy.remove(entry.id) }
            do {
                let data = try await catalog.download(entry)
                try await store.installFromCatalog(entry: entry, data: data)
                consent.approve(request)
                NotificationCenter.default.post(name: .macMaxxingWidgetPackagesDidChange, object: nil)
                statusText = L10n.tr("\(entry.title) kuruldu.")
                return [entry.id]
            } catch {
                statusText = error.localizedDescription
                return []
            }
        case .update(let offer, let request):
            busy.insert(offer.id)
            defer { busy.remove(offer.id) }
            do {
                try await updates.update(offer, approving: request)
                statusText = L10n.tr("\(offer.entry.title) güncellendi.")
                return [offer.id]
            } catch {
                statusText = error.localizedDescription
                return []
            }
        case .updateAll(let offers, let requests):
            busy.formUnion(offers.map(\.id))
            defer { busy.subtract(offers.map(\.id)) }
            let results = await updates.updateAll(offers, approving: requests)
            let done = offers.filter { if case .success = results[$0.id] { return true } else { return false } }
            let failed = offers.filter { !done.contains($0) }
            statusText = failed.isEmpty
                ? L10n.tr("\(done.count) widget güncellendi.")
                : L10n.tr("\(done.count) widget güncellendi, güncellenemeyenler: \(failed.map(\.entry.title).joined(separator: ", "))")
            return done.map(\.id)
        }
    }

    // MARK: Rollback and links

    func rollback(_ id: WidgetPackageID) async {
        guard !busy.contains(id) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        do {
            try await updates.rollback(id)
            statusText = L10n.tr("Önceki sürüme dönüldü.")
        } catch {
            statusText = error.localizedDescription
        }
    }

    func reportURL(for item: WidgetLibraryPackageItem) -> URL {
        updates.reportURL(for: item.id, version: item.version)
    }

    /// Opens the report form in the browser; only called from the user's click on "Şikâyet et".
    func report(_ item: WidgetLibraryPackageItem) {
        openURL(reportURL(for: item))
    }

    /// Opens the signed entry's source repository; only called from the user's click.
    func openSource(of item: WidgetLibraryPackageItem) {
        guard let url = item.sourceURL, url.scheme?.lowercased() == "https" else { return }
        openURL(url)
    }
}
