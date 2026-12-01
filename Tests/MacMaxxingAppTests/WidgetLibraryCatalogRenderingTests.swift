import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

@MainActor
final class WidgetLibraryCatalogRenderingTests: LocalizedTestCase {
    private let long = String(repeating: "Çok uzun bir topluluk metni ", count: 6)

    private func entry(id: String, official: Bool, title: String) -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: id), version: "12.34.56", packagePath: "packages/\(id)/12.34.56.mxwidget",
            sha256: String(repeating: "a", count: 64), byteCount: 10, minimumHostVersion: "1.0.0",
            title: title, summary: long, category: "Araçlar", systemImageName: "heart",
            author: WidgetPackageAuthor(name: "Örnek"), githubLogin: "example", isOfficial: official,
            sourceURL: URL(string: "https://github.com/example/widget")!,
            capabilities: ["clipboard.history", "system.health", "calendar.events", "network.fetch.extra"],
            networkHosts: ["a-very-long-subdomain.api.example.com", "cdn.example.org"],
            releaseNotes: [:], previewPaths: ["2x2": "p.png"], publishedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func items() -> [WidgetLibraryPackageItem] {
        let official = entry(id: "app.macmaxxing.render-official", official: true, title: long)
        let community = entry(id: "com.example.render-community", official: false, title: long)
        let offer = WidgetUpdateOffer(
            entry: official, installedVersion: "1.0.0", newCapabilities: [], newHosts: [],
            needsHostUpdate: false, releaseNotes: long
        )
        let revocation = WidgetRevocation(
            id: community.id, versions: ["12.34.56"], reason: ["tr": long], revokedAt: Date(timeIntervalSince1970: 0)
        )
        let updated = WidgetLibraryPackageItem(
            manifest: WidgetLibraryPackageItem.manifest(for: official), origin: .official, isInstalled: true,
            catalogEntry: official, isOfficial: true, updateOffer: offer, canRollBack: true
        )
        let communityItem = WidgetLibraryPackageItem(
            manifest: WidgetLibraryPackageItem.manifest(for: community), origin: .community, isInstalled: false,
            catalogEntry: community, isOfficial: false, unavailable: .revoked(revocation)
        )
        let hostBlocked = WidgetLibraryPackageItem(
            manifest: WidgetLibraryPackageItem.manifest(for: community), origin: .community, isInstalled: false,
            catalogEntry: community, isOfficial: false, unavailable: .hostUpdateRequired(["MacMaxxing 9.0.0"])
        )
        return [updated, communityItem, hostBlocked]
    }

    func testLibraryCardsRenderUpdateBadgeAndOfficialBadgeWithoutOverflow() throws {
        let surface = DashboardAppearance.default.widgetColor.swiftUIColor
        var tallest: [Bool: CGFloat] = [:]
        for item in items() {
            for visible in [false, true] {
                // The narrowest grid column.
                let card = WidgetLibraryPackageCard(
                    item: item, isVisible: visible, isAddBlocked: false, size: .twoByTwo, slotSize: nil,
                    accent: item.isCommunity ? .indigo : .mint, surfaceColor: surface, helpText: "",
                    onAdd: {}, onRemove: {}, onSelectForSlot: {}
                )
                .environment(\.colorScheme, .dark)
                let width: CGFloat = 230
                let fitting = NSHostingView(rootView: card.frame(width: width)).fittingSize
                let name = "\(item.id.rawValue) visible=\(visible)"
                XCTAssertLessThanOrEqual(fitting.width, width + 0.5, "\(name): wider than its grid column")
                XCTAssertLessThan(fitting.height, 900, "\(name): cell grew unbounded")
                let image = try render(AnyView(card), size: NSSize(width: width, height: fitting.height))
                // Pixels per point of this render: 2 on a Retina Mac, 1 on CI's virtual display.
                let scale = max(1, Int((CGFloat(image.pixelsWide) / width).rounded()))
                XCTAssertEqual(foregroundPixels(image, inset: scale * 10, border: scale * 3, corner: scale * 18), 0,
                               "\(name): content crosses the cell padding")
                try writePreview(image, name: "library-catalog-card-\(item.isOfficial ? "official" : "community")-\(visible ? "on" : "off")-\(item.unavailable == nil ? "ok" : "unavailable")")
                tallest[item.isOfficial] = max(tallest[item.isOfficial] ?? 0, fitting.height)
            }
        }
        XCTAssertNotNil(tallest[true])
    }

    func testUpdateAllSheetListsPerPackageSections() throws {
        func pair(_ id: String) -> (WidgetUpdateOffer, PackageConsentRequest) {
            let entry = entry(id: id, official: id.hasPrefix("app.macmaxxing."), title: "Paket \(id)")
            let offer = WidgetUpdateOffer(
                entry: entry, installedVersion: "1.0.0", newCapabilities: ["clipboard.history"],
                newHosts: ["api.example.com"], needsHostUpdate: false, releaseNotes: "Yeni özellikler"
            )
            let request = PackageConsentRequest(
                manifest: WidgetLibraryPackageItem.manifest(for: entry),
                newCapabilities: [PackageConsentCapability(name: "clipboard.history", title: "Pano geçmişi", isSensitive: true)],
                newHosts: ["api.example.com"], grantedCapabilityNames: ["clipboard.history"],
                origin: entry.isOfficial ? .official : .community, isUpdate: true, releaseNotes: "Yeni özellikler"
            )
            return (offer, request)
        }
        let first = pair("app.macmaxxing.sheet-one")
        let second = pair("com.example.sheet-two")
        let third = pair("com.example.sheet-three")
        func fitting(_ pairs: [(WidgetUpdateOffer, PackageConsentRequest)]) -> CGSize {
            NSHostingView(rootView: PackageUpdateAllView(
                offers: pairs.map(\.0), requests: pairs.map(\.1), onApprove: {}, onCancel: {}
            )).fittingSize
        }
        let one = fitting([first])
        let two = fitting([first, second])
        let three = fitting([first, second, third])
        XCTAssertEqual(one.width, 440, accuracy: 0.5)
        XCTAssertGreaterThan(two.height, one.height, "every package gets its own section")
        XCTAssertGreaterThan(three.height, two.height)
        let image = try render(AnyView(PackageUpdateAllView(
            offers: [first.0, second.0], requests: [first.1, second.1], onApprove: {}, onCancel: {}
        )), size: NSSize(width: two.width, height: two.height))
        XCTAssertGreaterThan(image.pixelsHigh, 0)
        try writePreview(image, name: "library-update-all-sheet")
    }

    // MARK: Helpers

    private func render(_ view: AnyView, size: NSSize) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        return image
    }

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
