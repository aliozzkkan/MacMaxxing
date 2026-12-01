import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetTooling
import UniformTypeIdentifiers

extension UTType {
    /// A single-file widget package (`.mxwidget`), declared in Info.plist so Finder opens it with MacMaxxing.
    static let macMaxxingWidgetPackage = UTType(exportedAs: "com.local.macmaxxing.widget-package")
}

/// Why a `.mxwidget` file was refused before the consent sheet.
enum WidgetFileInstallError: Error, Equatable, LocalizedError {
    case unreadable
    case checksFailed([String])
    case notReady

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return L10n.tr("Widget dosyası okunamadı veya geçerli değil.")
        case .checksFailed(let messages):
            let details = messages.joined(separator: " ")
            return L10n.tr("Widget dosyası kontrollerden geçmedi: \(details)")
        case .notReady:
            return L10n.tr("MacMaxxing henüz hazır değil; birkaç saniye sonra yeniden deneyin.")
        }
    }
}

/// Installs a single `.mxwidget` file (drop, Finder double-click, developer pack) through the same
/// validation and consent as a catalog install. Nothing reaches the package store before `approve()`.
///
/// Trust is decided by the file's bytes, not by its name or location: a file whose id, version and
/// SHA-256 match an entry of the signed catalog installs exactly like that entry (official or community,
/// no developer mode). Any other file is a local, unsigned package: origin `.developer`, developer mode required.
@MainActor
final class WidgetFileInstaller: ObservableObject {
    enum Trust: Equatable {
        case catalog(WidgetCatalogEntry)
        case local
    }

    struct Pending: Equatable, Identifiable {
        let request: PackageConsentRequest
        let data: Data
        let trust: Trust
        var id: String { request.id }
    }

    typealias Checks = @Sendable (WidgetPackageEnvelope) async -> WidgetCheckReport

    nonisolated static let fileExtension = "mxwidget"

    nonisolated static func isWidgetFile(_ url: URL) -> Bool {
        url.isFileURL && url.pathExtension.lowercased() == fileExtension
    }

    /// The checks every folder or file goes through: static checks, script analysis and the dry run.
    nonisolated static let defaultChecks: Checks = { envelope in
        await WidgetValidationPipeline.run(
            package: envelope,
            systemImageExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
        )
    }

    @Published private(set) var pending: Pending?
    @Published var statusText: String?
    /// True when the last refusal was the missing developer mode: the library offers the developer panel.
    @Published private(set) var offersDeveloperPanel = false
    private(set) var lastError: (any Error)?

    private let catalog: any WidgetUpdateCatalog
    private let store: WidgetPackageStore
    private let consent: PackageConsentGate
    private let developerModeEnabled: @MainActor () -> Bool
    private let revocation: @MainActor (WidgetPackageID, String) -> WidgetRevocation?
    private let checks: Checks
    private var queue: [URL] = []
    private var isPreparing = false

    init(
        catalog: any WidgetUpdateCatalog,
        store: WidgetPackageStore,
        consent: PackageConsentGate,
        developerModeEnabled: @escaping @MainActor () -> Bool = { WidgetMarketplacePreferences().developerModeEnabled },
        revocation: @escaping @MainActor (WidgetPackageID, String) -> WidgetRevocation? = { _, _ in nil },
        checks: @escaping Checks = WidgetFileInstaller.defaultChecks
    ) {
        self.catalog = catalog
        self.store = store
        self.consent = consent
        self.developerModeEnabled = developerModeEnabled
        self.revocation = revocation
        self.checks = checks
    }

    /// Reads, checks and (if everything passes) asks for consent. Files other than `.mxwidget` are ignored;
    /// a file that arrives while another waits for the user is queued and handled after it.
    func prepare(fileURL: URL) async {
        guard Self.isWidgetFile(fileURL) else { return }
        queue.append(fileURL)
        await drain()
    }

    func cancel() {
        guard pending != nil else { return }
        pending = nil
        scheduleDrain()
    }

    /// Installs the approved file, records the grant the sheet showed and returns the installed id.
    @discardableResult
    func approve() async -> [WidgetPackageID] {
        guard let action = pending else { return [] }
        pending = nil
        var installed: [WidgetPackageID] = []
        do {
            switch action.trust {
            case .catalog(let entry):
                try await store.installFromCatalog(entry: entry, data: action.data)
            case .local:
                // Developer mode may have been switched off while the sheet was open.
                guard developerModeEnabled() else { throw WidgetPackageStoreError.developerModeRequired }
                try await store.installEnvelope(data: action.data, origin: .developer, expectedSHA256: nil)
            }
            consent.approve(action.request)
            NotificationCenter.default.post(name: .macMaxxingWidgetPackagesDidChange, object: nil)
            let title = action.request.manifest.presentation.title
            statusText = L10n.tr("\(title) kuruldu.")
            installed = [action.request.manifest.id]
        } catch {
            fail(error)
        }
        scheduleDrain()
        return installed
    }

    // MARK: Preparation

    private func scheduleDrain() {
        guard !queue.isEmpty else { return }
        Task { [weak self] in await self?.drain() }
    }

    private func drain() async {
        guard !isPreparing, pending == nil else { return }
        isPreparing = true
        defer { isPreparing = false }
        while pending == nil, !queue.isEmpty {
            let url = queue.removeFirst()
            await prepareNow(url)
        }
    }

    private func prepareNow(_ url: URL) async {
        statusText = nil
        offersDeveloperPanel = false
        lastError = nil
        do {
            // Capability registration must be done before consent: it decides what the sheet lists.
            var waited = 0
            while !consent.isReady, waited < 50 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                waited += 1
            }
            guard consent.isReady else { throw WidgetFileInstallError.notReady }

            let data = try Self.read(url)
            guard let document = try? WidgetPackageDocument.decode(data) else { throw WidgetFileInstallError.unreadable }
            let envelope = document.upgradedEnvelope()
            let manifest = envelope.manifest

            let snapshot = await catalog.snapshot()
            let digest = WidgetPackageStore.sha256(data)
            let entry = snapshot?.index.packages.first {
                $0.id == manifest.id && $0.version == manifest.version && $0.sha256.lowercased() == digest
            }
            let trust: Trust = entry.map(Trust.catalog) ?? .local
            let origin: WidgetInstallationOrigin
            switch trust {
            case .catalog(let entry): origin = entry.isOfficial ? .official : .community
            case .local:
                guard developerModeEnabled() else { throw WidgetPackageStoreError.developerModeRequired }
                origin = .developer
            }
            try WidgetPackageStore.checkIdentifier(manifest.id, origin: origin)

            let report = await checks(envelope)
            guard report.passed else {
                throw WidgetFileInstallError.checksFailed(report.findings.map(\.message))
            }
            let unsupported = await store.unsupportedCapabilities(in: manifest)
            guard unsupported.isEmpty else { throw WidgetPackageStoreError.hostUpdateRequired(unsupported) }
            if let revoked = revocation(manifest.id, manifest.version)
                ?? snapshot?.revocations?.revocation(for: manifest.id, version: manifest.version) {
                throw WidgetPackageStoreError.revoked(revoked)
            }
            pending = Pending(
                request: consent.requestForInstalling(document, origin: origin),
                data: data,
                trust: trust
            )
        } catch {
            fail(error)
        }
    }

    private static func read(_ url: URL) throws -> Data {
        do {
            return try BoundedFileReader.read(url, maximumBytes: WidgetPackageV2Validator.maximumEnvelopeBytes)
        } catch let error as CocoaError where error.code == .fileReadTooLarge {
            throw WidgetPackageStoreError.packageTooLarge
        } catch {
            throw WidgetFileInstallError.unreadable
        }
    }

    private func fail(_ error: any Error) {
        lastError = error
        var text = error.localizedDescription
        if let store = error as? WidgetPackageStoreError, store == .developerModeRequired {
            text += " " + L10n.tr("Widget Geliştirici panelinden geliştirici modunu açın.")
            offersDeveloperPanel = true
        }
        statusText = text
    }
}
