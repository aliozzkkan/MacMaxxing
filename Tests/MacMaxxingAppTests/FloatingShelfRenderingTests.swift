import AppKit
import MacMaxxingCore
import SwiftUI
@testable import MacMaxxingApp
import XCTest

final class FloatingShelfRenderingTests: LocalizedTestCase {
    private let margin: CGFloat = 24

    @MainActor
    private func makeModel(_ items: [FileShelfItem]) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.setShelfItems(items)
        return model
    }

    /// Renders the content inside a transparent margin and returns how many margin pixels were painted.
    @MainActor
    private func paintedMarginPixels(items: [FileShelfItem], name: String, pinned: Bool = false) throws -> Int {
        let state = FloatingShelfState()
        state.isPinned = pinned
        let panel = FloatingShelfPlacement.panelSize
        let size = NSSize(width: panel.width + margin * 2, height: panel.height + margin * 2)
        let view = FloatingShelfContentView(model: makeModel(items), state: state)
            .background(Color(white: 0.12))
            .padding(margin)
            .environment(\.colorScheme, .dark)
        let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
        if let dir = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("\(name).png"))
        }
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let inner = CGRect(x: margin * scale, y: margin * scale, width: panel.width * scale, height: panel.height * scale)
        var painted = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where !inner.contains(CGPoint(x: x, y: y)) {
                if (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.01 { painted += 1 }
            }
        }
        return painted
    }

    @MainActor
    func testPanelStaysInsideItsBoundsForEmptyFewAndManyItems() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("floating-shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        func item(_ name: String) throws -> FileShelfItem {
            let url = directory.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            return FileShelfItem(name: name, path: url.path)
        }

        let one = [try item("Rapor.pdf")]
        let twelve = try (1...12).map { try item("Belge \($0).txt") }
        let long = try [
            item("çok-uzun-bir-dosya-adı-örneği-burada-ve-daha-da-uzun-devam-ediyor-sürekli.txt"),
            item("bir-baska-cok-uzun-dosya-adi-ornegi-gorsel-taslak-son-hali-final-v7.png")
        ] + [FileShelfItem(name: String(repeating: "Uzun metin ", count: 6), path: "uzun metin", kind: .text),
             FileShelfItem(name: "example.com", path: "https://example.com", kind: .link)]

        for (name, items) in [("yuzen-raf-bos", [FileShelfItem]()), ("yuzen-raf-tek", one),
                              ("yuzen-raf-12", twelve), ("yuzen-raf-uzun", long)] {
            let painted = try paintedMarginPixels(items: items, name: name)
            XCTAssertEqual(painted, 0, "\(name) paints outside the panel")
        }
        XCTAssertEqual(try paintedMarginPixels(items: one, name: "yuzen-raf-sabit", pinned: true), 0)
    }

    @MainActor
    func testGlassPanelViewRenders() throws {
        let state = FloatingShelfState()
        let view = FloatingShelfPanelView(model: makeModel([]), state: state, onClose: {}, onDrop: { _ in false })
        let size = FloatingShelfPlacement.panelSize
        let bitmap = try renderTestBitmap(AnyView(view), size: NSSize(width: size.width, height: size.height), scale: 2)
        XCTAssertGreaterThan(bitmap.pixelsWide, 0)
    }
}
