import AppKit
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import PDFKit
import XCTest
@testable import MacMaxxingApp

final class ShelfOCRTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-ocr-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: directory) }

    private func textImage(_ text: String) -> NSImage {
        let size = NSSize(width: 900, height: 240)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 96, weight: .semibold), .foregroundColor: NSColor.black
        ]).draw(at: NSPoint(x: 30, y: 70))
        image.unlockFocus()
        return image
    }

    private func writePNG(_ text: String, name: String) throws -> URL {
        let tiff = try XCTUnwrap(textImage(text).tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        let url = directory.appendingPathComponent(name)
        try png.write(to: url)
        return url
    }

    func testImageOCRFindsRenderedText() throws {
        try VisionAvailability.skipUnlessAvailable()
        let url = try writePNG("MacMaxxing 2026", name: "metin.png")
        let blocks = try ShelfOCRService.recognize(url: url)
        XCTAssertEqual(blocks.count, 1)
        XCTAssertTrue(blocks[0].contains("MacMaxxing"), blocks[0])
    }

    func testPDFReturnsOneBlockPerPage() throws {
        try VisionAvailability.skipUnlessAvailable()
        let document = PDFDocument()
        for (index, text) in ["MacMaxxing 2026", "MacMaxxing sayfa iki"].enumerated() {
            document.insert(try XCTUnwrap(PDFPage(image: textImage(text))), at: index)
        }
        let url = directory.appendingPathComponent("iki.pdf")
        XCTAssertTrue(document.write(to: url))
        let blocks = try ShelfOCRService.recognize(url: url)
        XCTAssertEqual(blocks.count, 2)
        XCTAssertTrue(blocks.allSatisfy { $0.contains("MacMaxxing") }, "\(blocks)")
    }

    func testExtractTextWritesUniqueTxtAndHistory() async throws {
        try VisionAvailability.skipUnlessAvailable()
        let url = try writePNG("MacMaxxing 2026", name: "metin.png")
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "shelf-ocr-" + UUID().uuidString))
        let history = OCRHistoryStore(defaults: defaults)
        let first = try await ShelfOCRService.extractText(from: [url], history: history, copyToClipboard: false)
        let second = try await ShelfOCRService.extractText(from: [url], history: history, copyToClipboard: false)
        XCTAssertEqual(first.first?.lastPathComponent, "metin.txt")
        XCTAssertEqual(second.first?.lastPathComponent, "metin 2.txt")
        XCTAssertEqual(history.entries.count, 2)
        let entry = try XCTUnwrap(history.entries.first)
        XCTAssertEqual(entry.sourceName, "metin.png")
        XCTAssertTrue(entry.preview.contains("MacMaxxing"))
        XCTAssertEqual(entry.textPath, second.first?.path)
    }

    func testHistoryCapsAtFiftyAndTruncatesPreview() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "shelf-ocr-" + UUID().uuidString))
        let history = OCRHistoryStore(defaults: defaults)
        for index in 0..<60 {
            history.record(sourceName: "dosya \(index)", text: String(repeating: "a", count: 300), textPath: "/tmp/\(index).txt")
        }
        XCTAssertEqual(history.entries.count, 50)
        XCTAssertEqual(history.entries.first?.sourceName, "dosya 59")
        XCTAssertEqual(history.entries.first?.preview.count, 120)
    }

    func testLanguageSelectionKeepsSupportedOnesAndAddsDefaults() {
        let supported = ["en-US", "tr-TR", "de-DE", "fr-FR"]
        let chosen = OnDeviceTextRecognizer.languages(preferred: ["de-DE", "ja-JP"], supported: supported)
        XCTAssertEqual(chosen, ["de-DE", "tr-TR", "en-US"])
    }

    @MainActor
    func testFeatureOffersHistoryCommand() {
        XCTAssertEqual(ShelfOCRFeature().paletteCommands().map(\.id), ["ocr.history"])
    }

    func testTrayActionAppliesToImagesAndPDFs() {
        func item(_ name: String) -> FileShelfItem { FileShelfItem(name: name, path: "/tmp/" + name) }
        XCTAssertTrue(FileShelfTrayAction.extractText.isApplicable(to: [item("a.png")]))
        XCTAssertTrue(FileShelfTrayAction.extractText.isApplicable(to: [item("a.pdf")]))
        XCTAssertFalse(FileShelfTrayAction.extractText.isApplicable(to: [item("a.mov")]))
        XCTAssertEqual(FileShelfTrayAction.extractText.menuGroup(for: [item("a.pdf")]), .pdf)
        XCTAssertEqual(FileShelfTrayAction.extractText.menuGroup(for: [item("a.png")]), .image)
    }
}
