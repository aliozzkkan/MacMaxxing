import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class IslandShelfThumbnailTests: LocalizedTestCase {
    func testKeyChangesWithPathDateAndSize() {
        let d = Date(timeIntervalSince1970: 1_000)
        let a = IslandShelfThumbnailKey(path: "/a", modificationDate: d, pixelSize: 88)
        XCTAssertEqual(a, IslandShelfThumbnailKey(path: "/a", modificationDate: d, pixelSize: 88))
        XCTAssertNotEqual(a, IslandShelfThumbnailKey(path: "/b", modificationDate: d, pixelSize: 88))
        XCTAssertNotEqual(a, IslandShelfThumbnailKey(path: "/a", modificationDate: d.addingTimeInterval(2), pixelSize: 88))
        XCTAssertNotEqual(a, IslandShelfThumbnailKey(path: "/a", modificationDate: d, pixelSize: 44))
    }

    func testLRUEvictsLeastRecentlyUsed() {
        let cache = BoundedLRUCache<String, Int>(capacity: 2)
        cache.set(1, for: "a"); cache.set(2, for: "b")
        XCTAssertEqual(cache.value(for: "a"), 1)  // a artık en yeni
        cache.set(3, for: "c")
        XCTAssertNil(cache.value(for: "b"))
        XCTAssertEqual(cache.value(for: "a"), 1)
        XCTAssertEqual(cache.value(for: "c"), 3)
        XCTAssertEqual(cache.count, 2)
    }

    func testLoaderHandlesMissingAndExistingFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-thumb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let missing = await IslandShelfThumbnailLoader.load(path: dir.appendingPathComponent("yok.png").path)
        XCTAssertNil(missing)
        let txt = dir.appendingPathComponent("a.zip")
        try Data("x".utf8).write(to: txt)
        let loaded = await IslandShelfThumbnailLoader.load(path: txt.path)
        XCTAssertNotNil(loaded)
    }

    // MARK: Render

    @MainActor
    private func render(items: [FileShelfItem], dropTargeted: Bool, name: String) throws {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.setShelfItems(items)
        let grid = IslandLayoutMetrics.gridSize(settings: AppSettings.default)
        let body = IslandLayoutMetrics.bodySize(for: .shelf, gridSize: grid, content: IslandContentHint(shelfCount: items.count))
        let view = IslandShelfView(model: model)
            .environment(\.islandFileDropTargeted, dropTargeted)
            .frame(width: body.width, height: body.height)
            .background(Color(white: 0.12))
        let bitmap = try renderTestBitmap(AnyView(view), size: NSSize(width: body.width, height: body.height), scale: 2)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        if let dir = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("\(name).png"))
        }
    }

    @MainActor
    func testShelfRendersWithItemsAndEmptyStates() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-render-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let image = NSImage(size: NSSize(width: 200, height: 120), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemIndigo])?.draw(in: rect, angle: 40); return true
        }
        let png = try XCTUnwrap(NSBitmapImageRep(data: image.tiffRepresentation ?? Data())?.representation(using: .png, properties: [:]))
        var items: [FileShelfItem] = []
        for name in ["Resim.png", "kutu.zip", "Klip.mov", "çok-uzun-bir-dosya-adı-örneği-burada.txt"] {
            let url = dir.appendingPathComponent(name)
            try (name.hasSuffix(".png") ? png : Data("x".utf8)).write(to: url)
            items.append(FileShelfItem(name: name, path: url.path))
        }
        items.append(FileShelfItem(name: "Kayıp.pdf", path: dir.appendingPathComponent("kayip.pdf").path))
        items.append(FileShelfItem(name: "apple.com", path: "https://apple.com", kind: .link))
        for item in items where item.kind == .file { _ = await IslandShelfThumbnailLoader.load(path: item.path) }
        try render(items: items, dropTargeted: false, name: "raf-dolu")
        try render(items: items, dropTargeted: true, name: "raf-dolu-surukle")
        try render(items: [], dropTargeted: false, name: "raf-bos")
        try render(items: [], dropTargeted: true, name: "raf-bos-surukle")
    }
}
