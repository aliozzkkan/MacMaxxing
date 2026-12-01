import AppKit
@testable import MacMaxxingApp
import XCTest

final class ScreenshotImageLoaderTests: XCTestCase {
    @MainActor
    func testThumbnailIsBoundedAndFullPreviewRetainsDimensions() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let image = NSImage(size: .init(width: 1200, height: 800))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: .init(x: 0, y: 0, width: 1200, height: 800)).fill()
        image.unlockFocus()
        let source = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let data = try XCTUnwrap(source.representation(using: .png, properties: [:]))
        try data.write(to: url)
        let small = try await ScreenshotImageLoader.shared.load(url, thumbnail: true)
        XCTAssertEqual(small.image.width, 600)
        XCTAssertEqual(small.image.height, 400)
        let full = try await ScreenshotImageLoader.shared.load(url, thumbnail: false)
        XCTAssertEqual(full.image.width, source.pixelsWide)
        XCTAssertEqual(full.image.height, source.pixelsHigh)
    }

    func testOversizedFileIsRejectedBeforeImageDecoding() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        FileManager.default.createFile(atPath: url.path, contents: Data())
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(ScreenshotImageLoader.maximumFileBytes + 1))
        try handle.close()
        do {
            _ = try await ScreenshotImageLoader.shared.load(url, thumbnail: false)
            XCTFail("Oversized data must never reach image decoding")
        } catch { XCTAssertEqual((error as NSError).code, NSFileReadTooLargeError) }
    }
}
