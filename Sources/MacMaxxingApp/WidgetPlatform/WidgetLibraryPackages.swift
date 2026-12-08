import Foundation
import MacMaxxingCore

/// Whether the signed catalog could be read when the library was built.
enum WidgetLibraryCatalogState: Equatable {
    /// A fresh signed catalog is the source of the installable list.
    case live
    /// The catalog is the cached copy of an earlier fetch.
    case stale
    /// No catalog is known: the library lists the packages shipped inside the app.
    case offline
    /// The catalog is being fetched and nothing is known yet.
    case loading
    /// The catalog could not be read or verified.
    case failed

    init(snapshot: WidgetCatalogSnapshot?) {
        guard let snapshot else {
            self = .offline
            return
        }
        self = snapshot.isStale ? .stale : .live
    }

    /// The note the library shows; nil while the catalog is fresh.
    var note: String? {
        switch self {
        case .live, .loading: return nil
        case .failed: return L10n.tr("Katalog okunamadı — son bilinen liste gösteriliyor.")
        case .stale: return L10n.tr("Katalog güncel değil — son bilinen liste gösteriliyor.")
        case .offline: return L10n.tr("Katalog çevrimdışı — uygulamayla gelen widgetlar gösteriliyor.")
        }
    }
}

/// A package as the Widget Library lists it: installed, offered by the signed catalog, or shipped in the app.
struct WidgetLibraryPackageItem: Equatable, Identifiable {
    let manifest: WidgetPackageV2Manifest
    let origin: WidgetInstallationOrigin
    /// The manifest presentation with the package's own translation of title and summary.
    let presentation: WidgetPackagePresentation
    /// False for a package the library offers before it is installed (catalog entry or migration set);
    /// adding it installs it first.
    let isInstalled: Bool
    /// The newest signed catalog entry for this package, if the catalog lists it.
    let catalogEntry: WidgetCatalogEntry?
    /// "Resmi": the package is the app's own (bundled or from an official catalog entry). A badge, not extra authority.
    let isOfficial: Bool
    /// A newer catalog version the user can approve.
    let updateOffer: WidgetUpdateOffer?
    /// A kept previous version exists.
    let canRollBack: Bool
    /// Why this package cannot be installed or added right now (revoked, needs a newer MacMaxxing).
    let unavailable: PackageUnavailableReason?
    /// When the installed version was installed; nil for a package that is only offered.
    let installedAt: Date?

    init(
        manifest: WidgetPackageV2Manifest,
        origin: WidgetInstallationOrigin,
        presentation: WidgetPackagePresentation? = nil,
        isInstalled: Bool = true,
        catalogEntry: WidgetCatalogEntry? = nil,
        isOfficial: Bool? = nil,
        updateOffer: WidgetUpdateOffer? = nil,
        canRollBack: Bool = false,
        unavailable: PackageUnavailableReason? = nil,
        installedAt: Date? = nil
    ) {
        self.manifest = manifest
        self.origin = origin
        self.presentation = presentation ?? manifest.presentation
        self.isInstalled = isInstalled
        self.catalogEntry = catalogEntry
        self.isOfficial = isOfficial
            ?? (manifest.id.isOfficial && (origin == .bundled || origin == .official))
        self.updateOffer = updateOffer
        self.canRollBack = canRollBack
        self.unavailable = unavailable
        self.installedAt = installedAt
    }

    var id: WidgetPackageID { manifest.id }
    var widget: DashboardWidgetID { .package(manifest.id) }
    var category: WidgetCategory { Self.category(for: manifest.presentation.category) }
    var isCommunity: Bool { PackageConsentRequest.isCommunity(manifest.id, origin: origin) }
    /// Offered by the catalog and not installed yet.
    var isCatalogInstall: Bool { !isInstalled && catalogEntry != nil }
    /// The host version the 2.0 widget set shipped with. An embedded package that needs a newer host
    /// arrived after that set, so the library lists it under "Yeni widgetlar" until it is installed.
    static let launchSetHostVersion = "2.0.0"
    /// Listed under "Yeni widgetlar": a signed catalog package or a newly embedded one, not installed yet.
    var isNew: Bool {
        guard !isInstalled else { return false }
        if catalogEntry != nil { return true }
        return origin == .bundled
            && VersionComparator.is(manifest.minimumHostVersion, newerThan: Self.launchSetHostVersion)
    }
    /// What the package may use, for the card's capability and domain lines.
    var capabilityNames: [String] { manifest.capabilities.map(\.name).sorted() }
    var networkHosts: [String] { manifest.allowedNetworkHosts.sorted() }
    /// Where a community card links to: the signed entry's source repository.
    var sourceURL: URL? { catalogEntry?.sourceURL }
    /// Catalog-listed and community packages can be reported.
    var canReport: Bool { catalogEntry != nil || (isInstalled && origin == .community) }
    var version: String { manifest.version }

    /// Library rows. Source priority: installed > signed catalog > the migration set shipped in the app.
    /// `catalog` nil (offline) leaves the embedded packages as the only addable sources.
    static func items(
        from records: [InstalledPackageRecord],
        migrationSet: [WidgetPackageEnvelope] = [],
        catalog: WidgetCatalogSnapshot? = nil,
        offers: [WidgetUpdateOffer] = [],
        hostVersion: String = WidgetPackageStore.currentHostVersion,
        languages: [String] = PackageWidgetLocale.currentLanguages,
        revocation: (WidgetPackageID, String) -> WidgetRevocation? = { _, _ in nil }
    ) -> [WidgetLibraryPackageItem] {
        var newest: [WidgetPackageID: WidgetCatalogEntry] = [:]
        for entry in catalog?.index.packages ?? [] {
            if let known = newest[entry.id], !VersionComparator.is(entry.version, newerThan: known.version) { continue }
            newest[entry.id] = entry
        }
        func revoked(_ id: WidgetPackageID, _ version: String) -> WidgetRevocation? {
            revocation(id, version) ?? catalog?.revocations?.revocation(for: id, version: version)
        }
        let offersByID = Dictionary(offers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        let installed = records.map { record -> WidgetLibraryPackageItem in
            let manifest = record.envelope.manifest
            let entry = newest[manifest.id]
            return WidgetLibraryPackageItem(
                manifest: manifest,
                origin: record.origin,
                presentation: PackageWidgetLocale.presentation(of: record.envelope, languages: languages),
                catalogEntry: entry,
                isOfficial: record.isTrustedOfficial
                    || (record.origin != .developer && entry?.isOfficial == true),
                updateOffer: offersByID[manifest.id],
                canRollBack: record.previousVersion != nil,
                unavailable: revoked(manifest.id, manifest.version).map(PackageUnavailableReason.revoked),
                installedAt: record.installedAt
            )
        }
        let installedIDs = Set(records.map(\.envelope.manifest.id))
        let embeddedByID = Dictionary(migrationSet.map { ($0.manifest.id, $0) }, uniquingKeysWith: { first, _ in first })
        let fromCatalog = newest.values
            .filter { !installedIDs.contains($0.id) }
            .map { entry -> WidgetLibraryPackageItem in
                var unavailable: PackageUnavailableReason?
                if let revocation = revoked(entry.id, entry.version) {
                    unavailable = .revoked(revocation)
                } else if VersionComparator.is(entry.minimumHostVersion, newerThan: hostVersion) {
                    unavailable = .hostUpdateRequired(["MacMaxxing \(entry.minimumHostVersion)"])
                }
                let manifest = Self.manifest(for: entry)
                return WidgetLibraryPackageItem(
                    manifest: manifest,
                    origin: entry.isOfficial ? .official : .community,
                    presentation: Self.catalogPresentation(
                        manifest.presentation, embedded: embeddedByID[entry.id],
                        catalogText: entry.localizedText, languages: languages
                    ),
                    isInstalled: false,
                    catalogEntry: entry,
                    isOfficial: entry.isOfficial,
                    unavailable: unavailable
                )
            }
        let addable = migrationSet
            .filter { !installedIDs.contains($0.manifest.id) && newest[$0.manifest.id] == nil }
            .map {
                WidgetLibraryPackageItem(
                    manifest: $0.manifest,
                    origin: .bundled,
                    presentation: PackageWidgetLocale.presentation(of: $0, languages: languages),
                    isInstalled: false
                )
            }
        return installed + fromCatalog + addable
    }

    /// A catalog entry's `title` and `summary` are written in the author's language. When the app
    /// ships the same package (every official one is in the migration set), its translation for the
    /// selected language replaces them. Otherwise the entry's own `localizedText` (taken from the
    /// package's `locales` when the catalog was built) does. A key without a translation keeps the
    /// catalog text.
    static func catalogPresentation(
        _ base: WidgetPackagePresentation,
        embedded: WidgetPackageEnvelope?,
        catalogText: [String: WidgetCatalogLocalizedText]? = nil,
        languages: [String]
    ) -> WidgetPackagePresentation {
        let locales: [String: [String: String]]
        if let embedded {
            locales = embedded.locales
        } else {
            locales = (catalogText ?? [:]).mapValues { text in
                var texts: [String: String] = [:]
                texts[PackageWidgetLocale.titleKey] = text.title
                texts[PackageWidgetLocale.summaryKey] = text.summary
                return texts
            }
        }
        guard !locales.isEmpty else { return base }
        let locale = PackageWidgetLocale.select(from: locales, languages: languages)
        func text(_ key: String, fallback: String) -> String {
            guard let value = locale[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return fallback }
            return value
        }
        return WidgetPackagePresentation(
            title: text(PackageWidgetLocale.titleKey, fallback: base.title),
            summary: text(PackageWidgetLocale.summaryKey, fallback: base.summary),
            category: base.category,
            systemImageName: base.systemImageName,
            defaultSize: base.defaultSize,
            allowedSizes: base.allowedSizes,
            accentHex: base.accentHex
        )
    }

    /// A stand-in manifest for a package that is only known from its signed catalog entry. It is never
    /// installed: the real manifest comes from the downloaded, verified package.
    static func manifest(for entry: WidgetCatalogEntry) -> WidgetPackageV2Manifest {
        let sizes = entry.previewPaths.keys.compactMap(AppWidgetSize.init(rawValue:))
            .sorted { $0.rawValue < $1.rawValue }
        let allowed = sizes.isEmpty ? [AppWidgetSize.twoByTwo] : sizes
        return WidgetPackageV2Manifest(
            id: entry.id,
            version: entry.version,
            minimumHostVersion: entry.minimumHostVersion,
            author: entry.author,
            presentation: WidgetPackagePresentation(
                title: entry.title,
                summary: entry.summary,
                category: entry.category,
                systemImageName: entry.systemImageName,
                defaultSize: allowed.contains(.twoByTwo) ? .twoByTwo : allowed[0],
                allowedSizes: allowed
            ),
            capabilities: entry.capabilities.map { WidgetCapabilityRequirement(name: $0, version: 1) },
            allowedNetworkHosts: entry.networkHosts
        )
    }

    /// Package categories are free text. They join the heading whose identifier or
    /// Turkish/English/current-language title matches; anything else is listed under Tools.
    static func category(for text: String) -> WidgetCategory {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let aliases: [WidgetCategory: [String]] = [
            .power: ["power", "güç"],
            .productivity: ["productivity", "üretkenlik"],
            .media: ["media", "medya"],
            .planning: ["planning", "planlama"],
            .tools: ["tools", "araçlar"]
        ]
        return WidgetCategory.allCases.first { category in
            category.rawValue == key
                || category.title.lowercased() == key
                || aliases[category, default: []].contains(key)
        } ?? .tools
    }
}

struct WidgetLibraryEntryGroup: Equatable {
    let category: WidgetCategory
    let packages: [WidgetLibraryPackageItem]
}

enum WidgetLibraryListing {
    /// The packages under their category headings, sorted by title; packages with an update come first.
    static func groups(packages: [WidgetLibraryPackageItem]) -> [WidgetLibraryEntryGroup] {
        WidgetCategory.allCases.compactMap { category in
            let entries = updatesFirst(packages.filter { $0.category == category })
            return entries.isEmpty ? nil : WidgetLibraryEntryGroup(category: category, packages: entries)
        }
    }

    /// Packages with an update offer first, each part sorted by title.
    static func updatesFirst(_ packages: [WidgetLibraryPackageItem]) -> [WidgetLibraryPackageItem] {
        func byTitle(_ items: [WidgetLibraryPackageItem]) -> [WidgetLibraryPackageItem] {
            items.sorted { $0.presentation.title.localizedCaseInsensitiveCompare($1.presentation.title) == .orderedAscending }
        }
        return byTitle(packages.filter { $0.updateOffer != nil }) + byTitle(packages.filter { $0.updateOffer == nil })
    }

    /// The packages in the order the user picked. Every order breaks ties by title, so the list never
    /// jumps between refreshes; packages without an install date (only offered) come after the
    /// installed ones in the date orders.
    static func sorted(
        _ packages: [WidgetLibraryPackageItem],
        by order: WidgetLibrarySortOrder,
        visibleWidgets: Set<DashboardWidgetID> = []
    ) -> [WidgetLibraryPackageItem] {
        func titleOrder(_ lhs: WidgetLibraryPackageItem, _ rhs: WidgetLibraryPackageItem) -> ComparisonResult {
            lhs.presentation.title.localizedCaseInsensitiveCompare(rhs.presentation.title)
        }
        switch order {
        case .recommended:
            return updatesFirst(packages)
        case .nameAscending:
            return packages.sorted { titleOrder($0, $1) == .orderedAscending }
        case .nameDescending:
            return packages.sorted { titleOrder($0, $1) == .orderedDescending }
        case .newestInstalled, .oldestInstalled:
            let newestFirst = order == .newestInstalled
            return packages.sorted { lhs, rhs in
                switch (lhs.installedAt, rhs.installedAt) {
                case let (left?, right?) where left != right:
                    return newestFirst ? left > right : left < right
                case (.some, nil): return true
                case (nil, .some): return false
                default: return titleOrder(lhs, rhs) == .orderedAscending
                }
            }
        case .onDashboardFirst:
            let byTitle = packages.sorted { titleOrder($0, $1) == .orderedAscending }
            return byTitle.filter { visibleWidgets.contains($0.widget) }
                + byTitle.filter { !visibleWidgets.contains($0.widget) }
        }
    }

    /// The number the library entry shows as its update mark.
    static func updateCount(_ packages: [WidgetLibraryPackageItem]) -> Int {
        packages.filter { $0.updateOffer != nil }.count
    }
}

/// How the Widget Library orders its cards; the choice is remembered (`WidgetMarketplacePreferences`).
enum WidgetLibrarySortOrder: String, CaseIterable, Identifiable {
    /// Packages with an update first, then by title (the library's original order).
    case recommended
    case nameAscending
    case nameDescending
    case newestInstalled
    case oldestInstalled
    case onDashboardFirst

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recommended: return L10n.tr("Önerilen")
        case .nameAscending: return L10n.tr("Ada göre (A–Z)")
        case .nameDescending: return L10n.tr("Ada göre (Z–A)")
        case .newestInstalled: return L10n.tr("En son kurulan")
        case .oldestInstalled: return L10n.tr("İlk kurulan")
        case .onDashboardFirst: return L10n.tr("Paneldekiler önce")
        }
    }

    var symbol: String {
        switch self {
        case .recommended: return "sparkle"
        case .nameAscending: return "textformat.abc"
        case .nameDescending: return "textformat.abc"
        case .newestInstalled: return "clock.arrow.circlepath"
        case .oldestInstalled: return "clock"
        case .onDashboardFirst: return "rectangle.3.group"
        }
    }
}

/// The count of available package updates, for the small mark on the library entries (dashboard menu).
@MainActor
final class WidgetLibraryUpdateBadge: ObservableObject {
    static let shared = WidgetLibraryUpdateBadge()
    @Published var count = 0
}

/// Adding a widget to, or removing it from, the active dashboard page.
enum DashboardWidgetVisibilityEdit {
    /// The settings after the change, or nil when an added widget has no free cell.
    /// A new widget gets `insertionSize` when allowed, else its stored or default size, at the
    /// first free cell. Removing a bundled package that is then on no page records it in
    /// `removedBundledPackages`, so launch does not reinstall it; adding it again clears that record.
    static func apply(
        to settings: AppSettings,
        widget: DashboardWidgetID,
        isVisible: Bool,
        insertionSize: AppWidgetSize?,
        packages: [WidgetPackageID: WidgetPackagePresentation],
        origin: (WidgetPackageID) -> WidgetInstallationOrigin?
    ) -> AppSettings? {
        var visibleWidgets = settings.visibleWidgets
        var widgetSizes = settings.widgetSizes
        var widgetPlacements = settings.widgetPlacements
        if isVisible {
            if !visibleWidgets.contains(widget) {
                if let insertionSize,
                   WidgetCatalog.allowedSizes(for: widget, canvasSize: settings.canvasSize, packages: packages)
                    .contains(insertionSize) {
                    widgetSizes[widget] = insertionSize
                }
                if widgetPlacements[widget] == nil {
                    let size = widgetSizes[widget]
                        ?? WidgetGridLayout.defaultSize(for: widget, packages: packages)
                    widgetSizes[widget] = size
                    guard let placement = WidgetGridLayout.firstAvailablePlacement(
                        for: WidgetGridLayout.span(for: size),
                        occupied: occupiedCells(
                            placements: widgetPlacements,
                            widgetSizes: widgetSizes,
                            visibleWidgets: visibleWidgets.filter(WidgetCatalog.isDashboardCanvasWidget),
                            packages: packages
                        ),
                        canvasSize: WidgetCanvasSize.sanitized(settings.canvasSize)
                    ) else {
                        return nil
                    }
                    widgetPlacements[widget] = placement
                }
                visibleWidgets.append(widget)
            }
        } else {
            visibleWidgets.removeAll { $0 == widget }
        }

        let updated = AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            mediaPlayerOpacity: settings.mediaPlayerOpacity,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: settings.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: settings.activeDashboardPageID,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            preferredWidget: isVisible ? widget : nil,
            packages: packages
        )
        guard let packageID = widget.packageID else { return updated }
        if isVisible {
            guard updated.removedBundledPackages.contains(packageID) else { return updated }
            return updated.replacingPackageState(
                removedBundledPackages: updated.removedBundledPackages.subtracting([packageID])
            )
        }
        // Only this widget is considered: anything else the sanitizer dropped was not the user's choice.
        let removed = PackageWidgetHost.removedBundledPackages(
            previous: settings.dashboardPages,
            next: updated.dashboardPages,
            removed: [],
            origin: origin
        )
        guard removed.contains(packageID) else { return updated }
        return updated.replacingPackageState(
            removedBundledPackages: updated.removedBundledPackages.union([packageID])
        )
    }

    static func occupiedCells(
        placements: [DashboardWidgetID: AppWidgetPlacement],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        visibleWidgets: [DashboardWidgetID],
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> Set<WidgetGridCell> {
        var occupied: Set<WidgetGridCell> = []
        for widget in visibleWidgets {
            guard let placement = placements[widget] else { continue }
            let size = widgetSizes[widget] ?? WidgetGridLayout.defaultSize(for: widget, packages: packages)
            occupied.formUnion(WidgetGridLayout.cells(placement: placement, span: WidgetGridLayout.span(for: size)))
        }
        return occupied
    }
}
