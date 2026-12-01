import AppKit
import MacMaxxingCore
import SwiftUI
import XCTest
@testable import MacMaxxingApp

/// The clipboard detail with its filter chips and tag prompt at the real popup size (600 pt wide,
/// `NotchPanelLayout.dashboardPopupHeight` high) and the island shelf's "Az önce eklendi" strip.
@MainActor
final class ClipboardAndShelfStripRenderingTests: LocalizedTestCase {
    private static let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
    private static let long = String(repeating: " çok uzun ayrıntı metni", count: 8)

    // MARK: Clipboard detail

    private func entry(_ index: Int, kind: String = "text", title: String? = nil, tags: [String] = []) -> ClipboardHistoryEntry {
        ClipboardHistoryEntry(
            id: "c\(index)", kind: kind, title: title ?? "Kopyalanan metin \(index)", detail: nil,
            copiedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)), pinned: index == 0, tags: tags
        )
    }

    private func detail(_ entries: [ClipboardHistoryEntry], filter: ClipboardListFilter = .init(), prompt: Bool = false) -> ClipboardHistoryDetailView {
        var view = ClipboardHistoryDetailView(entries: entries, onCopy: { _ in true }, onCopyCleanLink: { _ in true },
                                              onSetTags: { _, _ in true }, onClose: {})
        view.initialFilter = filter
        view.showsTagPromptInitially = prompt
        return view
    }

    func testClipboardDetailWithChipsRendersEveryState() throws {
        let tagged: [ClipboardHistoryEntry] = (0..<12).map {
            entry($0, kind: ["text", "link", "image", "file"][$0 % 4], tags: $0 % 2 == 0 ? ["İş", "Fatura"] : ["Okuma"])
        }
        let manyTags: [ClipboardHistoryEntry] = (0..<8).map {
            entry($0, tags: ["Etiket numara \($0)", "Çok uzun bir etiket adı burada", "Okuma", "İş", "Ev"])
        }
        try assertRenders("tags-filled", detail(tagged))
        try assertRenders("tags-many", detail(manyTags))
        try assertRenders("tags-empty", detail([]))
        try assertRenders("tags-no-tags", detail((0..<6).map { entry($0) }))
        try assertRenders("tags-long", detail((0..<5).map { entry($0, title: Self.long + Self.long, tags: ["İş"]) }))
        try assertRenders("tags-filtered", detail(tagged, filter: ClipboardListFilter(type: .link, tag: "Okuma")))
        try assertRenders("tags-no-match", detail(tagged, filter: ClipboardListFilter(type: .file, tag: "Okuma")))
        try assertRenders("tags-prompt", detail(tagged, prompt: true))
    }

    // MARK: Shelf strip

    private func shelfBitmap(strip: Bool, itemCount: Int) throws -> (NSBitmapImageRep, CGSize) {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        let items = (0..<itemCount).map { FileShelfItem(name: "Resim \($0).png", path: "/Users/test/Resim \($0).png") }
        model.setShelfItems(items)
        if strip { model.noteDroppedShelfFiles(items.prefix(2).map { URL(fileURLWithPath: $0.path) }) }
        let grid = IslandLayoutMetrics.gridSize(settings: AppSettings.default)
        let body = IslandLayoutMetrics.bodySize(for: .shelf, gridSize: grid, content: IslandContentHint(shelfCount: itemCount))
        let view = IslandShelfView(model: model)
            .frame(width: body.width, height: body.height)
            .background(Color(white: 0.12))
            .environment(\.colorScheme, .dark)
        return (try renderTestBitmap(AnyView(view), size: NSSize(width: body.width, height: body.height)), body)
    }

    func testShelfStripFitsAndDoesNotShiftTiles() throws {
        for count in [2, 5, 8] {
            let (with, body) = try shelfBitmap(strip: true, itemCount: count)
            let (without, _) = try shelfBitmap(strip: false, itemCount: count)
            XCTAssertEqual(with.pixelsWide, without.pixelsWide)
            let scale = CGFloat(with.pixelsWide) / body.width

            // Nothing bright in the outer 12 pt left/right bands: the strip stays inside the padding.
            let band = Int(12 * scale)
            for y in 0..<with.pixelsHigh {
                for x in list(band, with.pixelsWide) {
                    guard let color = with.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    XCTAssertLessThan(max(color.redComponent, color.greenComponent, color.blueComponent), 0.5,
                                      "strip content touches the side edge at \(x),\(y) (\(count) items)")
                }
            }

            // Below the header row (20 pt padding + 20 pt header + 8 pt gap) both renders are identical.
            let firstTileY = Int((IslandLayoutMetrics.outerPadding + IslandLayoutMetrics.shelfHeaderHeight
                                  + IslandLayoutMetrics.shelfHeaderGap) * scale)
            var different = 0
            var firstDifference = ""
            for y in stride(from: firstTileY, to: with.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: with.pixelsWide, by: 2) {
                    let a = with.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                    let b = without.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                    if let a, let b, abs(a.redComponent - b.redComponent) + abs(a.greenComponent - b.greenComponent)
                        + abs(a.blueComponent - b.blueComponent) > 0.02 {
                        different += 1
                        if firstDifference.isEmpty { firstDifference = "first at \(x),\(y) of \(with.pixelsWide)x\(with.pixelsHigh), tiles start \(firstTileY)" }
                    }
                }
            }
            // A few anti-aliased text pixels may differ between two renders; a shifted tile row would
            // change hundreds of samples.
            XCTAssertLessThan(different, 25, "tiles moved when the strip appeared (\(count) items) \(firstDifference)")

            // The strip is really there: the header row differs.
            var headerDifferent = 0
            for y in 0..<firstTileY {
                for x in stride(from: 0, to: with.pixelsWide, by: 2) {
                    let a = with.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                    let b = without.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)
                    if let a, let b, abs(a.redComponent - b.redComponent) > 0.05 { headerDifferent += 1 }
                }
            }
            XCTAssertGreaterThan(headerDifferent, 20, "the strip did not render (\(count) items)")
        }
    }

    private func list(_ band: Int, _ width: Int) -> [Int] { Array(0..<band) + Array((width - band)..<width) }

    // MARK: Support

    private func assertRenders<Content: View>(_ name: String, _ content: Content, file: StaticString = #filePath, line: UInt = #line) throws {
        let surface = OfficialDetailSurface(entry: OfficialDetailEntry(make: { _ in AnyView(EmptyView()) }), content: AnyView(content))
        let framed = surface.frame(width: Self.size.width, height: Self.size.height).environment(\.colorScheme, .dark)
        let image = try renderTestBitmap(AnyView(framed), size: Self.size)
        XCTAssertEqual(image.pixelsWide, 1_200, file: file, line: line)
        XCTAssertEqual(image.pixelsHigh, Int(Self.size.height * 2), file: file, line: line)
        XCTAssertGreaterThan(Self.visiblePixelCount(in: image), 1_000, name, file: file, line: line)
        XCTAssertEqual(Self.brightPixelsInEdgeBand(image, points: 6), 0, "\(name) draws content against the popup edge", file: file, line: line)

        if let path = ProcessInfo.processInfo.environment["MACMAXXING_OFFICIAL_DETAIL_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
        }
    }

    private static func visiblePixelCount(in image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                count += 1
            }
        }
        return count
    }

    private static func brightPixelsInEdgeBand(_ image: NSBitmapImageRep, points: CGFloat) -> Int {
        let scale = CGFloat(image.pixelsWide) / size.width
        let band = Int((points * scale).rounded())
        let border = Int((2 * scale).rounded(.up))
        let corner = Int((28 * scale).rounded())
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                let inBand = x < band || y < band || x >= image.pixelsWide - band || y >= image.pixelsHigh - band
                let onBorder = x < border || y < border || x >= image.pixelsWide - border || y >= image.pixelsHigh - border
                let inCorner = (x < corner || x >= image.pixelsWide - corner) && (y < corner || y >= image.pixelsHigh - corner)
                guard inBand, !onBorder, !inCorner, let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.alphaComponent > 0.5, max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36 { count += 1 }
            }
        }
        return count
    }
}
