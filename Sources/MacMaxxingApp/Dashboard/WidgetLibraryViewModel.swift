import AppKit
import Charts
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WidgetLibraryViewModel: ObservableObject {
    struct Content {
        var settings = AppSettings.default
        var packages: [WidgetLibraryPackageItem] = []
        var targetSlot: DashboardLayoutSlot?
        var catalogState = WidgetLibraryCatalogState.live
        var developerModeEnabled = false
    }

    @Published private(set) var content = Content()
    /// The consent sheet waiting for the user; the package is placed only after approval.
    @Published private(set) var pendingConsent: PackageConsentRequest?

    /// The placement that waits for the consent sheet; true when the package was placed.
    private var pendingPlacement: (() -> Bool)?
    private var consentGate: PackageConsentGate?
    private var onVisibilityChanged: (DashboardWidgetID, Bool) -> Void = { _, _ in }
    private var onWidgetAdded: (DashboardWidgetID, AppWidgetSize) -> Bool = { _, _ in false }
    private var onWidgetSelected: (DashboardWidgetID, DashboardLayoutSlot) -> Bool = { _, _ in false }
    private var onOpenDeveloper: () -> Void = {}
    private var onPackagesChanged: () async -> Void = {}
    private var onClose: () -> Void = {}
    /// Install, update, rollback and report against the signed catalog; nil in contexts without a catalog.
    private(set) var catalogActions: WidgetLibraryCatalogActions?
    /// The placement that waits for a catalog install to finish.
    private var catalogPlacement: (() -> Bool)?
    /// Installs a `.mxwidget` file through the same checks and consent as the catalog; nil without a store.
    private(set) var fileInstaller: WidgetFileInstaller?

    func configure(
        settings: AppSettings,
        packages: [WidgetLibraryPackageItem] = [],
        consentGate: PackageConsentGate? = nil,
        targetSlot: DashboardLayoutSlot?,
        onVisibilityChanged: @escaping (DashboardWidgetID, Bool) -> Void,
        onWidgetAdded: @escaping (DashboardWidgetID, AppWidgetSize) -> Bool,
        onWidgetSelected: @escaping (DashboardWidgetID, DashboardLayoutSlot) -> Bool,
        catalogActions: WidgetLibraryCatalogActions? = nil,
        fileInstaller: WidgetFileInstaller? = nil,
        catalogState: WidgetLibraryCatalogState = .live,
        developerModeEnabled: Bool = false,
        onOpenDeveloper: @escaping () -> Void = {},
        onPackagesChanged: @escaping () async -> Void = {},
        onClose: @escaping () -> Void
    ) {
        self.catalogActions = catalogActions
        self.fileInstaller = fileInstaller
        self.onOpenDeveloper = onOpenDeveloper
        self.onPackagesChanged = onPackagesChanged
        catalogPlacement = nil
        catalogActions?.cancel()
        self.consentGate = consentGate
        self.onVisibilityChanged = onVisibilityChanged
        self.onWidgetAdded = onWidgetAdded
        self.onWidgetSelected = onWidgetSelected
        self.onClose = onClose
        pendingConsent = nil
        pendingPlacement = nil
        content = Content(
            settings: settings,
            packages: packages,
            targetSlot: targetSlot,
            catalogState: catalogState,
            developerModeEnabled: developerModeEnabled
        )
    }

    func update(
        settings: AppSettings,
        packages: [WidgetLibraryPackageItem]? = nil,
        catalogState: WidgetLibraryCatalogState? = nil
    ) {
        let packages = packages ?? content.packages
        let catalogState = catalogState ?? content.catalogState
        guard content.settings != settings || content.packages != packages || content.catalogState != catalogState else {
            return
        }
        var updatedContent = content
        updatedContent.settings = settings
        updatedContent.packages = packages
        updatedContent.catalogState = catalogState
        content = updatedContent
        // The package was removed or replaced while its sheet was open: that consent is stale.
        if let pending = pendingConsent,
           !packages.contains(where: { $0.manifest == pending.manifest }) {
            cancelConsent()
        }
    }

    func changeVisibility(of widget: DashboardWidgetID, to isVisible: Bool) {
        onVisibilityChanged(widget, isVisible)
    }

    /// Adds a package to the active page at its declared default size; one that declares
    /// permission-bearing capabilities the user has not granted waits for consent first.
    func add(_ widget: DashboardWidgetID) {
        guard let item = packageItem(for: widget) else { return }
        place(item) { [onWidgetAdded] in onWidgetAdded(widget, item.presentation.defaultSize) }
    }

    /// Places a package into a template slot, with the same consent rule as `add`.
    func select(_ widget: DashboardWidgetID, in slot: DashboardLayoutSlot) {
        guard let item = packageItem(for: widget) else { return }
        place(item) { [weak self] in
            guard let self, self.onWidgetSelected(widget, slot) else { return false }
            self.onClose()
            return true
        }
    }

    private func packageItem(for widget: DashboardWidgetID) -> WidgetLibraryPackageItem? {
        guard case .package(let id) = widget else { return nil }
        // Until capability registration finished it is unknown what needs consent.
        guard consentGate?.isReady != false else { return nil }
        return content.packages.first(where: { $0.id == id })
    }

    private func place(_ item: WidgetLibraryPackageItem, placement: @escaping () -> Bool) {
        if item.isCatalogInstall {
            // A catalog package is downloaded and verified first; the consent sheet comes before anything is installed.
            guard item.unavailable == nil, let entry = item.catalogEntry, let actions = catalogActions else { return }
            catalogPlacement = placement
            Task { await actions.requestInstall(entry) }
            return
        }
        if let request = consentGate?.requestForAdding(item.manifest, origin: item.origin) {
            pendingPlacement = placement
            pendingConsent = request
            return
        }
        _ = placement()
    }

    /// Places the package, then grants what the sheet showed; a failed placement grants nothing.
    func approveConsent() {
        guard let request = pendingConsent, let placement = pendingPlacement else { return }
        pendingConsent = nil
        pendingPlacement = nil
        if placement() {
            consentGate?.approve(request)
        }
    }

    func cancelConsent() {
        pendingConsent = nil
        pendingPlacement = nil
    }

    func openDeveloper() {
        onOpenDeveloper()
    }

    // MARK: Catalog

    /// Installs (or updates) after the user approved the catalog consent sheet; a new install is then placed.
    func approveCatalog() {
        guard let actions = catalogActions, let pending = actions.pending else { return }
        let placement = catalogPlacement
        catalogPlacement = nil
        Task { [weak self] in
            let ids = await actions.approve()
            await self?.onPackagesChanged()
            if case .install(let entry, _) = pending, ids.contains(entry.id) { _ = placement?() }
        }
    }

    func cancelCatalog() {
        catalogPlacement = nil
        catalogActions?.cancel()
    }

    // MARK: Widget files

    /// Hands dropped files to the installer; only `.mxwidget` files are taken.
    func installFiles(_ urls: [URL]) {
        guard let installer = fileInstaller else { return }
        let files = urls.filter(WidgetFileInstaller.isWidgetFile)
        guard !files.isEmpty else { return }
        Task { for file in files { await installer.prepare(fileURL: file) } }
    }

    /// Installs the approved file, then places the package like an approved catalog install:
    /// first free spot, default size. A package that is already on the dashboard keeps its place.
    func approveFile() {
        guard let installer = fileInstaller, installer.pending != nil else { return }
        Task { [weak self] in
            let ids = await installer.approve()
            await self?.onPackagesChanged()
            for id in ids { self?.placeInstalledFile(id) }
        }
    }

    func cancelFile() {
        fileInstaller?.cancel()
    }

    private func placeInstalledFile(_ id: WidgetPackageID) {
        let widget = DashboardWidgetID.package(id)
        guard !content.settings.visibleWidgets.contains(widget),
              let item = content.packages.first(where: { $0.id == id }) else { return }
        _ = onWidgetAdded(widget, item.presentation.defaultSize)
    }

    func update(_ id: WidgetPackageID) {
        guard let actions = catalogActions,
              let offer = content.packages.first(where: { $0.id == id })?.updateOffer else { return }
        Task { await actions.requestUpdate(offer) }
    }

    func updateAll() {
        guard let actions = catalogActions else { return }
        Task { await actions.requestUpdateAll() }
    }

    func rollback(_ id: WidgetPackageID) {
        guard let actions = catalogActions else { return }
        Task { [weak self] in
            await actions.rollback(id)
            await self?.onPackagesChanged()
        }
    }

    func report(_ id: WidgetPackageID) {
        guard let item = content.packages.first(where: { $0.id == id }) else { return }
        catalogActions?.report(item)
    }

    func openSource(_ id: WidgetPackageID) {
        guard let item = content.packages.first(where: { $0.id == id }) else { return }
        catalogActions?.openSource(of: item)
    }

    func close() {
        onClose()
    }

    /// Reads the catalog and installed packages again (the offline, error and empty states' action).
    func retryCatalog() {
        let refresh = onPackagesChanged
        Task { await refresh() }
    }
}
