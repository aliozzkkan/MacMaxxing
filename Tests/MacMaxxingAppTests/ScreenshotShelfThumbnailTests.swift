import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
@testable import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

@MainActor
private final class DiskScreenshotService: ScreenshotHistoryServing {
    var shelfEnabled = true
    var entries: [ScreenshotEntry]
    init(entries: [ScreenshotEntry]) { self.entries = entries }
    func listing() -> ScreenshotListing { ScreenshotListing(entries: entries, status: .ok) }
    func refresh() async {}
    /// The same decoder the live service uses, on real files.
    func thumbnail(for url: URL) async -> NSImage? {
        guard let loaded = try? await ScreenshotImageLoader.shared.load(url, thumbnail: true) else { return nil }
        return NSImage(cgImage: loaded.image, size: .zero)
    }
    func preview(_ url: URL) {}
    func reveal(_ url: URL) {}
    func trash(_ url: URL) async -> Bool { true }
    func readText(_ url: URL) async throws -> (text: String, codes: [String]) { ("", []) }
    func requestFolderAccess() async -> Bool { true }
    func openShelfSettings() {}
}

/// The shipped Screenshot Shelf package, the real capability, the real content store and the
/// instance-scoped resolver the tiles use: every thumbnail the recipe's grid and 2x1 image show
/// must resolve to a real image (not the placeholder symbol).
@MainActor
final class ScreenshotShelfThumbnailTests: XCTestCase {
    func testShippedRecipeThumbnailHandlesResolveToImages() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfThumbs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }

        var entries: [ScreenshotEntry] = []
        for index in 0..<4 {
            let url = directory.appendingPathComponent("Screenshot \(index).png")
            let image = NSImage(size: NSSize(width: 320, height: 200), flipped: false) { rect in
                NSColor(calibratedHue: CGFloat(index) / 5, saturation: 0.7, brightness: 0.9, alpha: 1).setFill()
                rect.fill()
                return true
            }
            let png = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
            try png.write(to: url)
            entries.append(ScreenshotEntry(url: url, name: url.lastPathComponent, modifiedAt: Date().addingTimeInterval(-Double(index) * 60)))
        }

        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Resources/BundledWidgets/app.macmaxxing.screenshot-shelf.mxwidget")
        guard case .v2(let envelope) = try WidgetPackageDocument.decode(Data(contentsOf: file)) else { return XCTFail("not a v2 envelope") }

        let content = WidgetContentStore()
        let capability = ScreenshotsHistoryCapability(service: DiskScreenshotService(entries: entries), content: content, scanInterval: .milliseconds(50))
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let storage = directory.appendingPathComponent("storage", isDirectory: true)
        let permissions = WidgetPermissionStore(defaults: InMemoryTestDefaults())
        permissions.save(WidgetPackageGrant(packageID: envelope.manifest.id, version: envelope.manifest.version, capabilities: ["screenshots.history"], networkHosts: [], grantedAt: Date()))
        let host = PackageWidgetHost(
            registry: registry,
            permissions: permissions,
            storage: PackageWidgetStorage(directory: storage),
            languages: { ["tr"] },
            content: content
        )
        let packageID = envelope.manifest.id
        let widget = DashboardWidgetID.package(packageID)
        let page = PackageWidgetTestFixture.page(widgets: [widget])
        let instance = WidgetInstanceID(pageID: page.id, widget: widget)
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])

        func thumbnails() -> [String] {
            guard case .array(let items)? = host.tiles[instance]?.state["grid3"] else { return [] }
            var result: [String] = []
            for item in items { result.append(item["thumbnail"]?.stringValue ?? "") }
            return result
        }
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline, thumbnails().filter({ !$0.isEmpty }).count < 3 {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let handles = thumbnails()
        XCTAssertEqual(handles.count, 3, "the recipe's 3x2 grid slice is filled")
        let resolver = host.contentResolver(for: instance)
        for handle in handles {
            XCTAssertTrue(handle.hasPrefix("h_"), "a thumbnail handle reached the state (got \"\(handle)\")")
            let image = resolver.image(for: handle)
            XCTAssertNotNil(image, "the instance's resolver turns \(handle) into an image")
            XCTAssertGreaterThan(image?.size.width ?? 0, 1)
        }
        if case .array(let items)? = host.tiles[instance]?.state["items"] {
            XCTAssertEqual(items.count, 4)
        }
        XCTAssertFalse((host.tiles[instance]?.state["latestThumbnail"]?.stringValue ?? "").isEmpty, "the 2x1 image handle is set")

        // The drawn tile, with the host's own bridges: thumbnails must be pixels, not the grey placeholder.
        let model = try XCTUnwrap(host.tiles[instance])
        for size in [AppWidgetSize.threeByTwo, .twoByTwo, .fourByFour] {
            let span = WidgetGridLayout.span(for: size)
            let width = CGFloat(span.columns) * 81.5 + CGFloat(span.columns - 1) * 8
            let height = CGFloat(span.rows) * 81.5 + CGFloat(span.rows - 1) * 8
            let tile = PackageWidgetTile(model: model, size: size, surface: .card, onAction: { _, _ in }, onOpenDetails: {})
                .packageHostBridges(host: host, instance: instance)
                .frame(width: width, height: height)
                .background(Color.black)
                .environment(\.colorScheme, .dark)
            let bitmap = try renderTestBitmap(AnyView(tile), size: NSSize(width: width, height: height))
            var colourful = 0
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
                    if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.saturationComponent > 0.4, color.brightnessComponent > 0.5 { colourful += 1 }
                }
            }
            XCTAssertGreaterThan(colourful, 400, "\(size.rawValue): the drawn thumbnails are real images")
        }
        await host.waitForLifecycle()
    }

    /// The content store shares one image budget between capabilities. When it evicts a thumbnail the
    /// capability must hand out a fresh handle on the next list, not the dead one (a dead handle draws
    /// the grey placeholder for good).
    func testEvictedThumbnailsAreRegeneratedNotServedStale() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ShelfEvict-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        var entries: [ScreenshotEntry] = []
        for index in 0..<3 {
            let url = directory.appendingPathComponent("Shot \(index).png")
            let image = NSImage(size: NSSize(width: 320, height: 200), flipped: false) { rect in NSColor.systemPink.setFill(); rect.fill(); return true }
            try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:])).write(to: url)
            entries.append(ScreenshotEntry(url: url, name: url.lastPathComponent, modifiedAt: Date()))
        }
        let content = WidgetContentStore(imageBudgetBytes: 10_000_000)
        let capability = ScreenshotsHistoryCapability(service: DiskScreenshotService(entries: entries), content: content, scanInterval: .seconds(60))
        func handles() async throws -> [String] {
            let result = try await capability.invoke(method: "list", arguments: .object(["limit": .number(3)]))
            guard case .array(let items)? = result["items"] else { return [] }
            return items.map { $0["thumbnail"]?.stringValue ?? "" }
        }
        _ = try await handles()
        try await Task.sleep(nanoseconds: 500_000_000)
        let first = try await handles()
        XCTAssertTrue(first.allSatisfy { content.image(for: $0) != nil }, "thumbnails loaded")

        // Another capability's big image pushes the thumbnails out of the budget.
        _ = content.register(.image(NSImage(size: NSSize(width: 2000, height: 2000))), owner: .capability("other"))
        XCTAssertTrue(first.contains { content.image(for: $0) == nil }, "the budget evicted at least one thumbnail")

        var recovered = false
        for _ in 0..<20 where !recovered {
            let current = try await handles()
            try await Task.sleep(nanoseconds: 100_000_000)
            recovered = !current.isEmpty && current.allSatisfy { content.image(for: $0) != nil }
        }
        XCTAssertTrue(recovered, "evicted thumbnails are loaded again")
    }
}
