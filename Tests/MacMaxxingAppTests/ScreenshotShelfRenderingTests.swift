import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class ScreenshotShelfRenderingTests: LocalizedTestCase {
    @MainActor
    func testFiveCardShelfRendersAtRealWindowSize() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-render-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = try sampleScreenshots(in: root)

        let model = ScreenshotShelfModel()
        model.items = paths.enumerated().map { index, path in
            ScreenshotHistoryItem(
                id: path,
                name: URL(fileURLWithPath: path).lastPathComponent,
                path: path,
                modifiedAt: Date().addingTimeInterval(Double(-index * 60))
            )
        }
        for item in model.items {
            let loaded = try await ScreenshotImageLoader.shared.load(URL(fileURLWithPath: item.path), thumbnail: true)
            XCTAssertLessThanOrEqual(max(loaded.image.width, loaded.image.height), 600)
            model.thumbnails[item.path] = NSImage(cgImage: loaded.image, size: .zero)
        }
        XCTAssertEqual(model.thumbnails.count, 5)

        let size = ScreenshotShelfLayout.windowSize(itemCount: model.items.count)
        let host = NSHostingView(
            rootView: ScreenshotShelfView(model: model)
                .frame(width: size.width, height: size.height)
                .preferredColorScheme(.dark)
        )
        host.frame = NSRect(origin: .zero, size: size)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layoutSubtreeIfNeeded()

        let image = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: image)
        XCTAssertGreaterThan(image.pixelsWide, 0)
        XCTAssertGreaterThan(image.pixelsHigh, 0)

        if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_SCREENSHOT_SHELF_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try XCTUnwrap(image.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("screenshot-shelf-five-cards.png"), options: .atomic)
        }
    }

    @MainActor
    private func sampleScreenshots(in directory: URL) throws -> [String] {
        // A clean checkout must not depend on private screenshots or Git history.
        let sizes = [NSSize(width: 1200, height: 840), NSSize(width: 600, height: 600),
                     NSSize(width: 480, height: 640), NSSize(width: 1000, height: 180),
                     NSSize(width: 1200, height: 840)]
        return try sizes.enumerated().map { index, size in
            let image = NSImage(size: size)
            image.lockFocus()
            NSColor(calibratedHue: CGFloat(index) / 5, saturation: 0.5, brightness: 0.35, alpha: 1).setFill()
            NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
            NSColor.white.withAlphaComponent(0.5).setFill()
            NSBezierPath(roundedRect: NSRect(x: 30, y: 30, width: size.width - 60, height: size.height - 60),
                         xRadius: 20, yRadius: 20).fill()
            image.unlockFocus()
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
            let jpeg = index == 1
            let url = directory.appendingPathComponent("sample-\(index)." + (jpeg ? "jpeg" : "png"))
            try XCTUnwrap(bitmap.representation(using: jpeg ? .jpeg : .png, properties: [:])).write(to: url)
            return url.path
        }
    }

    @MainActor
    func testPreviewRendersMoveAndFileActionToolbar() throws {
        let image = NSImage(size: NSSize(width: 640, height: 360))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 640, height: 360)).fill()
        image.unlockFocus()

        let size = NSSize(width: 760, height: 520)
        let host = NSHostingView(
            rootView: ScreenshotShelfPreviewView(
                image: image,
                filename: "Screenshot 2026-08-28 at 11.49.50 AM.png",
                fileURL: URL(fileURLWithPath: "/tmp/screenshot-preview.png"),
                onClose: {},
                onReveal: {},
                onCopy: { true },
                onDelete: {},
                initiallyAnnotating: true
            )
            .frame(width: size.width, height: size.height)
        )
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()

        let rendered = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rendered)
        XCTAssertGreaterThan(rendered.pixelsWide, 0)
        XCTAssertGreaterThan(rendered.pixelsHigh, 0)

        if let outputDirectory = ProcessInfo.processInfo.environment["MACMAXXING_SCREENSHOT_PREVIEW_QA_DIR"] {
            let directory = URL(fileURLWithPath: outputDirectory, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try XCTUnwrap(rendered.representation(using: .png, properties: [:]))
            try data.write(to: directory.appendingPathComponent("screenshot-preview-annotation-toolbar.png"), options: .atomic)
        }
    }

    @MainActor
    func testPreviewKeepsRealMinimumAndDefaultSizeForLongNamesAndAnnotation() throws {
        let image = NSImage(size: NSSize(width: 640, height: 360))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 640, height: 360)).fill()
        image.unlockFocus()
        for size in [NSSize(width: 480, height: 420), NSSize(width: 760, height: 520)] {
            for state in ["normal", "annotation", "drawn", "saved", "saving"] {
                let editor = ScreenshotAnnotationEditor(image: image)
                if state == "drawn" || state == "saving" {
                    editor.setAnnotations([ScreenshotAnnotation(stroke: .init(points: [.init(x: 0.1, y: 0.5), .init(x: 0.9, y: 0.5)], color: .red, widthFraction: 0.03))])
                }
                if state == "saved" { editor.savedName = "Screenshot çok uzun dosya adı — 日本語 — 2026-10-01-İşaretli.png" }
                let session = ScreenshotAnnotationSession(operation: { _ in
                    try await Task.sleep(for: .seconds(5)); throw CancellationError()
                })
                defer { session.cancel() }
                if state == "saving" {
                    session.save(try ScreenshotAnnotationService.request(image: image,
                        sourceURL: URL(fileURLWithPath: "/tmp/long-preview.heic"), annotations: editor.annotations, overwrite: true),
                        onSaved: { _ in XCTFail("Render must not write a file") }, onError: { _ in XCTFail("Render must not report a save error") })
                }
                let view = ScreenshotShelfPreviewView(image: image,
                    filename: "Screenshot çok uzun dosya adı — 日本語 — 2026-10-01 at 11.49.50 AM.heic",
                    fileURL: URL(fileURLWithPath: "/tmp/long-preview.heic"),
                    onClose: {}, onReveal: {}, onCopy: { true }, onDelete: {}, initiallyAnnotating: state != "normal",
                    annotationSession: session, editor: editor)
                let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                let rendered = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rendered)
                XCTAssertEqual(rendered.size.width, size.width, accuracy: 0.5)
                XCTAssertEqual(rendered.size.height, size.height, accuracy: 0.5)
                if state != "normal" {
                    // The old narrow toolbar clipped the first red control out
                    // of the window. Verify its pixels inside the real safe area.
                    let scale = rendered.pixelsWide / Int(size.width)
                    var redPixels = 0
                    for x in (18 * scale)..<(Int(size.width - 18) * scale) {
                        for y in (62 * scale)..<(110 * scale) {
                            if let color = rendered.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                               color.redComponent > 0.7, color.greenComponent < 0.5, color.blueComponent < 0.5 { redPixels += 1 }
                        }
                    }
                    XCTAssertGreaterThan(redPixels, 50, "Clipped color control: \(size.width), \(state)")
                }
                if let path = ProcessInfo.processInfo.environment["MACMAXXING_SCREENSHOT_PREVIEW_QA_DIR"] {
                    let directory = URL(fileURLWithPath: path)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(rendered.representation(using: .png, properties: [:])).write(
                        to: directory.appendingPathComponent("preview-\(Int(size.width))-\(state).png"))
                }
            }
        }
    }
}
