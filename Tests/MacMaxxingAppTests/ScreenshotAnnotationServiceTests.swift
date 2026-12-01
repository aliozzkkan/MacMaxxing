import AppKit
@testable import MacMaxxingApp
import XCTest

final class ScreenshotAnnotationServiceTests: LocalizedTestCase {
    @MainActor
    func testSaveOverSourceReplacesExistingScreenshot() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotAnnotationOverwriteTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceURL = directory.appendingPathComponent("Screenshot Test.png")
        let image = NSImage(size: NSSize(width: 120, height: 80))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 120, height: 80)).fill()
        image.unlockFocus()
        let sourceData = try XCTUnwrap(
            image.tiffRepresentation
                .flatMap(NSBitmapImageRep.init(data:))
                .flatMap { $0.representation(using: .png, properties: [:]) }
        )
        try sourceData.write(to: sourceURL)

        let savedURL = try ScreenshotAnnotationService.saveOverSource(
            image: image,
            sourceURL: sourceURL,
            strokes: [ScreenshotAnnotationStroke(
                points: [CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.9, y: 0.5)],
                color: .red,
                widthFraction: 0.04
            )]
        )

        XCTAssertEqual(savedURL, sourceURL)
        XCTAssertNotEqual(try Data(contentsOf: sourceURL), sourceData)
        let rendered = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: sourceURL)))
        let center = try XCTUnwrap(rendered.colorAt(x: rendered.pixelsWide / 2, y: rendered.pixelsHigh / 2))
        XCTAssertGreaterThan(center.redComponent, center.greenComponent)
    }

    @MainActor
    func testAnnotatedCopyPreservesOriginalAndUsesUniquePNGName() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScreenshotAnnotationServiceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let sourceURL = directory.appendingPathComponent("Screenshot Test.png")
        let image = NSImage(size: NSSize(width: 120, height: 80))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 120, height: 80)).fill()
        image.unlockFocus()
        let sourceData = try XCTUnwrap(
            image.tiffRepresentation
                .flatMap(NSBitmapImageRep.init(data:))
                .flatMap { $0.representation(using: .png, properties: [:]) }
        )
        try sourceData.write(to: sourceURL)

        let strokes = [ScreenshotAnnotationStroke(
            points: [CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.9, y: 0.5)],
            color: .red,
            widthFraction: 0.04
        )]
        let first = try ScreenshotAnnotationService.saveAnnotatedCopy(
            image: image,
            sourceURL: sourceURL,
            strokes: strokes
        )
        let second = try ScreenshotAnnotationService.saveAnnotatedCopy(
            image: image,
            sourceURL: sourceURL,
            strokes: strokes
        )

        XCTAssertEqual(first.lastPathComponent, "Screenshot Test-İşaretli.png")
        XCTAssertEqual(second.lastPathComponent, "Screenshot Test-İşaretli-2.png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceData)

        let rendered = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: first)))
        let center = try XCTUnwrap(rendered.colorAt(x: rendered.pixelsWide / 2, y: rendered.pixelsHigh / 2))
        XCTAssertGreaterThan(center.redComponent, center.greenComponent)
    }
}
