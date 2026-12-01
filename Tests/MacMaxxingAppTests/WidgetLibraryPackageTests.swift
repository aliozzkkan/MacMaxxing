import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

@MainActor
final class WidgetLibraryPackageTests: LocalizedTestCase {
    private var root: URL!
    private var defaults: InMemoryTestDefaults!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetLibraryPackages-\(UUID().uuidString)", isDirectory: true)
        defaults = InMemoryTestDefaults()
    }

    override func tearDownWithError() throws {
        if let root, FileManager.default.fileExists(atPath: root.path) {
            try FileManager.default.removeItem(at: root)
        }
        defaults = nil
        try super.tearDownWithError()
    }

    private let packageID = PackageWidgetTestFixture.packageID
    private var package: DashboardWidgetID { .package(packageID) }
    private var presentations: [WidgetPackageID: WidgetPackagePresentation] {
        [packageID: PackageWidgetTestFixture.envelope().manifest.presentation]
    }

    private func settings(
        visible: [DashboardWidgetID],
        sizes: [DashboardWidgetID: AppWidgetSize],
        placements: [DashboardWidgetID: AppWidgetPlacement]
    ) -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: visible, widgetSizes: sizes, widgetPlacements: placements,
            canvasSize: .default, packages: presentations
        )
    }

    private func gate(categories: [String: WidgetPackageCapability] = [:]) -> (PackageConsentGate, WidgetPermissionStore) {
        let permissions = WidgetPermissionStore(defaults: defaults)
        return (PackageConsentGate(permissions: permissions, permissionCategories: { categories }), permissions)
    }

    // MARK: Listing

    func testLibraryListsInstalledPackagesByCategory() throws {
        let aiUsage = PackageWidgetTestFixture.record(
            PackageWidgetTestFixture.envelope(id: WidgetPackageID(rawValue: "app.macmaxxing.ai-usage")),
            origin: .official
        )
        let items = WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record(), aiUsage])
        XCTAssertEqual(Set(items.map(\.id)), [packageID, WidgetPackageID(rawValue: "app.macmaxxing.ai-usage")])
        XCTAssertEqual(items.first?.category, .tools, "\"Araçlar\" joins the Tools heading")
        XCTAssertEqual(WidgetLibraryPackageItem.category(for: "Güç"), .power)
        XCTAssertEqual(WidgetLibraryPackageItem.category(for: "Media"), .media)
        XCTAssertEqual(WidgetLibraryPackageItem.category(for: "Bilinmeyen"), .tools)

        let groups = WidgetLibraryListing.groups(packages: items)
        let tools = try XCTUnwrap(groups.first { $0.category == .tools })
        XCTAssertEqual(tools.packages.count, 2)
        XCTAssertTrue(tools.packages.contains { $0.widget == package })
    }

    /// The package cell at the grid's real column widths, without the built-in previews:
    /// nothing crosses the cell padding or the 2x2 thumbnail's safe inset, in every state.
    func testPackageLibraryCardFitsGridCellWithoutOverflow() throws {
        let long = String(repeating: "Çok uzun bir topluluk paketi metni ", count: 5)
        func item(_ id: String) -> WidgetLibraryPackageItem {
            WidgetLibraryPackageItem(
                manifest: WidgetPackageV2Manifest(
                    id: WidgetPackageID(rawValue: id),
                    version: "1.0.0",
                    author: WidgetPackageAuthor(name: "Örnek"),
                    presentation: WidgetPackagePresentation(
                        title: long, summary: long, category: "Araçlar",
                        systemImageName: "gauge.with.dots.needle.33percent",
                        defaultSize: .threeByTwo, allowedSizes: PackageWidgetTestFixture.sizes
                    )
                ),
                origin: .community
            )
        }
        let surface = DashboardAppearance.default.widgetColor.swiftUIColor
        for package in [item("com.example.long-card"), item("app.macmaxxing.long-card"),
                        WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record()])[0]] {
            let thumbnail = try renderTestBitmap(
                AnyView(WidgetLibraryPackageThumbnail(item: package, accent: .indigo, surfaceColor: surface)
                    .environment(\.colorScheme, .dark)),
                size: NSSize(width: WidgetLibraryPreviewData.side, height: WidgetLibraryPreviewData.side)
            )
            XCTAssertGreaterThan(foregroundPixels(thumbnail, inset: Int.max / 4, border: 0), 300, "thumbnail drew nothing")
            let safeInset = Int(WidgetSurfaceMetrics.safeContentInset(for: .twoByTwo) * 2)
            XCTAssertEqual(foregroundPixels(thumbnail, inset: safeInset, border: 4), 0,
                           "\(package.id.rawValue): thumbnail content crosses the safe inset")

            for (state, visible, blocked) in [("off", false, false), ("on", true, false), ("blocked", false, true)] {
                for width in [CGFloat(230), 280] {
                    let card = WidgetLibraryPackageCard(
                        item: package, isVisible: visible, isAddBlocked: blocked, size: .threeByTwo, slotSize: nil,
                        accent: package.isCommunity ? .indigo : .mint, surfaceColor: surface, helpText: "",
                        onAdd: {}, onRemove: {}, onSelectForSlot: {}
                    )
                    .environment(\.colorScheme, .dark)
                    let fitting = NSHostingView(rootView: card.frame(width: width)).fittingSize
                    let name = "\(package.id.rawValue) \(state) @\(Int(width))"
                    XCTAssertLessThanOrEqual(fitting.width, width + 0.5, "\(name): wider than its grid column")
                    XCTAssertLessThan(fitting.height, 480, "\(name): cell grew unbounded")
                    let image = try renderTestBitmap(AnyView(card), size: NSSize(width: width, height: fitting.height))
                    // The 18 pt corners hold the cell's own rounded border stroke (surface, not content).
                    XCTAssertEqual(foregroundPixels(image, inset: 2 * 10, border: 2 * 3, corner: 2 * 18), 0,
                                   "\(name): content crosses the cell padding")
                    try writePreview(image, name: "library-package-card-\(state)-\(Int(width))-\(package.isCommunity ? "community" : "official")")
                }
            }
        }
    }

    // MARK: Adding and removing

    func testAddingPackagePlacesAtFirstFreeCellWithDefaultSize() throws {
        let calendar = DashboardWidgetID.legacy("calendar")
        let start = settings(
            visible: [calendar], sizes: [calendar: .twoByTwo],
            placements: [calendar: AppWidgetPlacement(column: 0, row: 0)]
        )

        // The library asks for the package's declared default size.
        let model = WidgetLibraryViewModel()
        var additions: [(DashboardWidgetID, AppWidgetSize)] = []
        model.configure(
            settings: start,
            packages: WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record()]),
            consentGate: gate().0,
            targetSlot: nil,
            onVisibilityChanged: { _, _ in }, onWidgetAdded: { additions.append(($0, $1)); return true },
            onWidgetSelected: { _, _ in false }, onClose: {}
        )
        model.add(package)
        XCTAssertEqual(additions.count, 1)
        XCTAssertEqual(additions.first?.0, package)
        XCTAssertEqual(additions.first?.1, .threeByTwo)
        XCTAssertNil(model.pendingConsent, "No permission-bearing capability, no consent")

        let added = try XCTUnwrap(DashboardWidgetVisibilityEdit.apply(
            to: start, widget: package, isVisible: true, insertionSize: .threeByTwo,
            packages: presentations, origin: { _ in .community }
        ))
        let expected = WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridLayout.span(for: .threeByTwo),
            occupied: Set(WidgetGridLayout.cells(placement: AppWidgetPlacement(column: 0, row: 0), span: WidgetGridLayout.span(for: .twoByTwo))),
            canvasSize: .default
        )
        XCTAssertNotNil(expected)
        XCTAssertTrue(added.visibleWidgets.contains(package))
        XCTAssertEqual(added.widgetSizes[package], .threeByTwo)
        XCTAssertEqual(added.widgetPlacements[package], expected)
        XCTAssertEqual(added.widgetPlacements[calendar], AppWidgetPlacement(column: 0, row: 0), "Existing widgets keep their cell")

        // No two free rows for a 3x2 tile keeps today's "no room" behaviour: nothing changes.
        let power = DashboardWidgetID.legacy("powerCenter")
        let full = settings(
            visible: [power, calendar], sizes: [power: .fourByTwo, calendar: .fourByTwo],
            placements: [power: AppWidgetPlacement(column: 0, row: 0), calendar: AppWidgetPlacement(column: 4, row: 0)]
        )
        XCTAssertEqual(full.widgetPlacements[calendar], AppWidgetPlacement(column: 4, row: 0))
        XCTAssertNil(DashboardWidgetVisibilityEdit.apply(
            to: full, widget: package, isVisible: true, insertionSize: .threeByTwo,
            packages: presentations, origin: { _ in .community }
        ))
    }

    func testRemovingBundledPackageFromAllPagesRecordsRemoval() throws {
        let placed = settings(
            visible: [package], sizes: [package: .threeByTwo],
            placements: [package: AppWidgetPlacement(column: 0, row: 0)]
        )
        XCTAssertTrue(placed.visibleWidgets.contains(package))

        let removed = try XCTUnwrap(DashboardWidgetVisibilityEdit.apply(
            to: placed, widget: package, isVisible: false, insertionSize: nil,
            packages: presentations, origin: { _ in .bundled }
        ))
        XCTAssertFalse(removed.visibleWidgets.contains(package))
        XCTAssertEqual(removed.removedBundledPackages, [packageID], "Launch must not reinstall it")

        let community = try XCTUnwrap(DashboardWidgetVisibilityEdit.apply(
            to: placed, widget: package, isVisible: false, insertionSize: nil,
            packages: presentations, origin: { _ in .community }
        ))
        XCTAssertEqual(community.removedBundledPackages, [], "Only bundled packages are recorded")
    }

    func testReAddingRemovedBundledPackageClearsRemoval() throws {
        let removed = settings(visible: [], sizes: [:], placements: [:])
            .replacingPackageState(removedBundledPackages: [packageID])
        let added = try XCTUnwrap(DashboardWidgetVisibilityEdit.apply(
            to: removed, widget: package, isVisible: true, insertionSize: nil,
            packages: presentations, origin: { _ in .bundled }
        ))
        XCTAssertTrue(added.visibleWidgets.contains(package))
        XCTAssertEqual(added.removedBundledPackages, [], "Later bundled updates must reach a re-added package")
    }

    // MARK: Consent

    func testConsentShowsCommunityNoticeOnlyForNonOfficialIDs() throws {
        XCTAssertEqual(PackageConsentView.communityNotice, L10n.tr("Topluluk widget'ı — kendi sorumluluğunuzda kullanın."))
        let (gate, _) = gate(categories: ["test.calendar": .calendar])
        let community = PackageWidgetTestFixture.envelope(
            capabilities: [WidgetCapabilityRequirement(name: "test.calendar", version: 1), WidgetCapabilityRequirement(name: "test.clock", version: 1)],
            allowedNetworkHosts: ["api.example.com"]
        )
        let request = gate.requestForInstalling(.v2(community))
        XCTAssertTrue(request.isCommunity)
        XCTAssertEqual(request.newCapabilities.map(\.title), [WidgetPackageCapability.calendar.title, "test.clock"],
                       "Permission category title when the capability has one, its name otherwise")
        XCTAssertEqual(request.newHosts, ["api.example.com"])

        let official = gate.requestForInstalling(.v2(PackageWidgetTestFixture.envelope(id: WidgetPackageID(rawValue: "app.macmaxxing.sample-widget"))), origin: .official)
        XCTAssertFalse(official.isCommunity)
        let prefixOnly = gate.requestForInstalling(.v2(PackageWidgetTestFixture.envelope(id: WidgetPackageID(rawValue: "app.macmaxxing.sample-widget"))), origin: .developer)
        XCTAssertTrue(prefixOnly.isCommunity, "The id prefix alone is not trust")

        // The notice (and its source link) only adds content for the community package.
        let communityImage = try render(consent(request, sourceURL: true), size: nil)
        let officialImage = try render(consent(official, sourceURL: true), size: nil)
        XCTAssertGreaterThan(communityImage.pixelsHigh, officialImage.pixelsHigh)
        try writePreview(communityImage, name: "package-consent-community")
        try writePreview(officialImage, name: "package-consent-official")
    }

    func testInstallWithoutApprovalDoesNotGrant() async throws {
        // Adding a package that needs a permission waits for consent; cancelling places nothing.
        let (gate, permissions) = gate(categories: ["test.calendar": .calendar])
        let sensitive = PackageWidgetTestFixture.envelope(capabilities: [WidgetCapabilityRequirement(name: "test.calendar", version: 1)])
        let model = WidgetLibraryViewModel()
        var additions: [DashboardWidgetID] = []
        model.configure(
            settings: .default,
            packages: WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record(sensitive, origin: .bundled)]),
            consentGate: gate, targetSlot: nil,
            onVisibilityChanged: { _, _ in }, onWidgetAdded: { widget, _ in additions.append(widget); return true },
            onWidgetSelected: { _, _ in false }, onClose: {}
        )
        model.add(package)
        XCTAssertEqual(model.pendingConsent?.newCapabilities.map(\.name), ["test.calendar"])
        XCTAssertEqual(additions, [])
        model.cancelConsent()
        XCTAssertNil(model.pendingConsent)
        XCTAssertNil(permissions.grant(for: packageID))
        XCTAssertEqual(additions, [], "package not placed")

        model.add(package)
        model.approveConsent()
        XCTAssertEqual(permissions.grant(for: packageID)?.capabilities, ["test.calendar"])
        XCTAssertEqual(additions, [package])
        model.add(package)
        XCTAssertNil(model.pendingConsent, "Granted once, not asked again")

    }

    func testBundledPackageWithHostsNeedsConsentAndGrantsOnlyWhatWasShown() {
        let (gate, permissions) = gate(categories: ["test.calendar": .calendar])
        let model = WidgetLibraryViewModel()
        var additions: [DashboardWidgetID] = []
        func configure(_ envelope: WidgetPackageEnvelope) {
            model.configure(
                settings: .default,
                packages: WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record(envelope, origin: .bundled)]),
                consentGate: gate, targetSlot: nil,
                onVisibilityChanged: { _, _ in }, onWidgetAdded: { widget, _ in additions.append(widget); return true },
                onWidgetSelected: { _, _ in false }, onClose: {}
            )
        }

        // No sensitive capability, but a network host: the user must see the domain first.
        configure(PackageWidgetTestFixture.envelope(allowedNetworkHosts: ["data.example.com"]))
        model.add(package)
        XCTAssertEqual(model.pendingConsent?.newHosts, ["data.example.com"])
        XCTAssertEqual(model.pendingConsent?.newCapabilities, [])
        XCTAssertEqual(additions, [])
        model.cancelConsent()
        XCTAssertNil(permissions.grant(for: packageID), "Without a grant the host rejects its fetches (PackageWidgetHostTests)")

        // Only the shown items are granted: the sensitive capability and the hosts, not the
        // non-sensitive capability (which needs no grant).
        configure(PackageWidgetTestFixture.envelope(
            capabilities: [WidgetCapabilityRequirement(name: "test.calendar", version: 1), WidgetCapabilityRequirement(name: "test.clock", version: 1)],
            allowedNetworkHosts: ["data.example.com"]
        ))
        model.add(package)
        XCTAssertEqual(model.pendingConsent?.newCapabilities.map(\.name), ["test.calendar"])
        model.approveConsent()
        XCTAssertEqual(additions, [package])
        XCTAssertEqual(permissions.grant(for: packageID)?.capabilities, ["test.calendar"])
        XCTAssertEqual(permissions.grant(for: packageID)?.networkHosts, ["data.example.com"])
    }

    func testConsentWaitsForRegistrationPlacementAndAPresentPackage() {
        let permissions = WidgetPermissionStore(defaults: defaults)
        var categories: [String: WidgetPackageCapability]?
        let gate = PackageConsentGate(permissions: permissions, permissionCategories: { categories })
        let envelope = PackageWidgetTestFixture.envelope(capabilities: [WidgetCapabilityRequirement(name: "test.calendar", version: 1)])
        let items = WidgetLibraryPackageItem.items(from: [PackageWidgetTestFixture.record(envelope, origin: .bundled)])
        let model = WidgetLibraryViewModel()
        var placementSucceeds = true
        var additions: [DashboardWidgetID] = []
        model.configure(
            settings: .default, packages: items,
            consentGate: gate, targetSlot: nil,
            onVisibilityChanged: { _, _ in },
            onWidgetAdded: { widget, _ in
                guard placementSucceeds else { return false }
                additions.append(widget)
                return true
            },
            onWidgetSelected: { _, _ in false }, onClose: {}
        )

        // Registration not finished: it is unknown what needs consent, so nothing is placed.
        XCTAssertFalse(gate.isReady)
        model.add(package)
        XCTAssertNil(model.pendingConsent)
        XCTAssertEqual(additions, [])

        categories = ["test.calendar": .calendar]
        XCTAssertTrue(gate.isReady)

        // No free cell: approving grants nothing.
        placementSucceeds = false
        model.add(package)
        XCTAssertNotNil(model.pendingConsent)
        model.approveConsent()
        XCTAssertNil(permissions.grant(for: packageID))
        XCTAssertEqual(additions, [])

        // The package goes away while its sheet is open: the consent is dropped.
        placementSucceeds = true
        model.add(package)
        XCTAssertNotNil(model.pendingConsent)
        model.update(settings: .default, packages: [])
        XCTAssertNil(model.pendingConsent)
        model.approveConsent()
        XCTAssertNil(permissions.grant(for: packageID))
        XCTAssertEqual(additions, [])
    }

    // MARK: Helpers

    private func consent(_ request: PackageConsentRequest, sourceURL: Bool) -> PackageConsentView {
        let manifest = request.manifest
        let withURL = WidgetPackageV2Manifest(
            id: manifest.id, version: manifest.version,
            author: WidgetPackageAuthor(name: manifest.author.name, url: sourceURL ? URL(string: "https://github.com/example/widget") : nil),
            presentation: manifest.presentation, capabilities: manifest.capabilities,
            allowedNetworkHosts: manifest.allowedNetworkHosts
        )
        return PackageConsentView(
            manifest: withURL, newCapabilities: request.newCapabilities, newHosts: request.newHosts,
            isCommunity: request.isCommunity, onApprove: {}, onCancel: {}
        )
    }

    private func render(_ view: some View, size: NSSize?) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: AnyView(view.fixedSize(horizontal: false, vertical: size == nil)))
        host.frame = NSRect(origin: .zero, size: size ?? host.fittingSize)
        host.wantsLayer = true
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        XCTAssertGreaterThan(image.pixelsWide, 0)
        XCTAssertGreaterThan(image.pixelsHigh, 0)
        return image
    }

    /// Bright, opaque pixels in the band `inset` px wide inside the outer `border` px.
    private func foregroundPixels(_ image: NSBitmapImageRep, inset: Int, border: Int, corner: Int = 0) -> Int {
        var count = 0
        let width = image.pixelsWide, height = image.pixelsHigh
        for y in border..<(height - border) {
            for x in border..<(width - border)
            where (x < inset || x >= width - inset || y < inset || y >= height - inset)
                && !((x < corner || x >= width - corner) && (y < corner || y >= height - corner)) {
                guard let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      color.alphaComponent > 0.5,
                      max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36 else { continue }
                count += 1
            }
        }
        return count
    }

    private func writePreview(_ image: NSBitmapImageRep, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["MACMAXXING_PACKAGE_PREVIEW_DIR"] else { return }
        let url = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url.appendingPathComponent("\(name).png"))
    }
}
