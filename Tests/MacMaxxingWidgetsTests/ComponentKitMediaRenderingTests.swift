import AppKit
import MacMaxxingCore
@testable import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Component Kit wave B: images, files and media.
@MainActor
final class ComponentKitMediaRenderingTests: LocalizedTestCase {
    /// A minimal content store: one image, one file, one editable text.
    private final class FakeContent: WidgetContentEditing {
        var images: [String: NSImage] = [:]
        var files: [String: URL] = [:]
        var texts: [String: String] = [:]
        func image(for handle: String) -> NSImage? { images[handle] }
        func fileURL(for handle: String) -> URL? { files[handle] }
        func text(for handle: String) -> String? { texts[handle] }
        func setText(_ text: String, for handle: String) -> Bool {
            guard texts[handle] != nil else { return false }
            texts[handle] = text
            return true
        }
    }

    private func solidImage(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        image.unlockFocus()
        return image
    }

    private func render(
        _ node: WidgetViewNode, state: JSONValue = .null, size: NSSize = NSSize(width: 120, height: 120),
        content: FakeContent? = nil, onAction: @escaping (String, JSONValue) -> Void = { _, _ in }
    ) throws -> NSBitmapImageRep {
        try renderTestBitmap(
            AnyView(WidgetRecipeView(
                node: node, state: state, locale: [:], accent: .green, fontScale: 1, onAction: onAction
            )
            .environment(\.widgetContentResolver, content)
            .background(Color.black)),
            size: size
        )
    }

    func testImageResolvesHandleAndFallsBackToSymbol() throws {
        let content = FakeContent()
        content.images["h_1"] = solidImage(.white)
        let node = WidgetViewNode.image(handle: "{{state.h}}", fallbackSymbol: "photo", shape: .rounded)
        let resolved = try render(node, state: .object(["h": .string("h_1")]), content: content)
        let fallback = try render(node, state: .object(["h": .string("h_revoked")]), content: content)
        let noStore = try render(node, state: .object(["h": .string("h_1")]), content: nil)
        // A real (white) image fills far more pixels than the dim fallback symbol.
        XCTAssertGreaterThan(renderTestForegroundPixelCount(resolved), 2_000)
        XCTAssertGreaterThan(renderTestForegroundPixelCount(fallback), 0, "the symbol is drawn")
        XCTAssertLessThan(renderTestForegroundPixelCount(fallback), renderTestForegroundPixelCount(resolved))
        XCTAssertEqual(renderTestForegroundPixelCount(noStore), renderTestForegroundPixelCount(fallback))
    }

    func testGridFitsEverySizeWithoutOverflow() throws {
        let content = FakeContent()
        var items: [JSONValue] = []
        for index in 0..<12 {
            content.images["h_\(index)"] = solidImage(.white)
            items.append(.object(["id": .string("s\(index)"), "thumb": .string("h_\(index)"), "name": .string("Ekran \(index)")]))
        }
        let node = WidgetViewNode.grid(items: "state.shots", columns: 3, thumbnail: "thumb", title: "name", action: "open", menu: [])
        for size in WidgetCatalog.allWidgetSizes {
            let frame = renderTestDashboardFrameSize(for: size)
            let image = try renderTestBitmap(
                AnyView(WidgetRecipeView(
                    node: node, state: .object(["shots": .array(items)]), locale: [:], accent: .green,
                    fontScale: 1, onAction: { _, _ in }
                )
                .padding(WidgetSurfaceMetrics.safeContentInset(for: size))
                .environment(\.widgetContentResolver, content)),
                size: frame
            )
            XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 30, size.rawValue)
            XCTAssertEqual(renderTestForegroundPixelsOutsideSafeInset(image, size: size), 0, "\(size.rawValue): grid overflows")
        }
        let cells = ComponentKitGrid.cells(items, thumbnailField: "thumb", titleField: "name", locale: [:])
        XCTAssertEqual(cells.count, 12)
        XCTAssertEqual(cells[3], .init(id: "s3", thumbnail: "h_3", title: "Ekran 3"))
    }

    func testDragSourceProvidesFileURLForHandle() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("kit-drag-\(UUID().uuidString).txt")
        try Data("merhaba".utf8).write(to: file)
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let content = FakeContent()
        content.files["h_file"] = file
        XCTAssertNotNil(ComponentKitMedia.dragProvider(handle: "h_file", resolver: content))
        XCTAssertNil(ComponentKitMedia.dragProvider(handle: "h_revoked", resolver: content), "no URL, no drag")
        XCTAssertNil(ComponentKitMedia.dragProvider(handle: "h_file", resolver: nil))
    }

    func testDropTargetRegistersItemsAndEmitsHandles() throws {
        var registered: [WidgetDroppedContent] = []
        let register: WidgetDropRegistrar = { content in
            registered.append(content)
            return "h_\(registered.count)"
        }
        let file = URL(fileURLWithPath: "/tmp/rapor.pdf")
        let page = URL(string: "https://example.com/a")!
        let payload = ComponentKitMedia.dropPayload(
            [.file(file), .url(page), .text("not"), .image(solidImage(.red))],
            accepts: [.file, .url, .text],
            register: register
        )
        XCTAssertEqual(registered.count, 3, "images are not accepted here")
        let items = try XCTUnwrap(payload?["items"])
        guard case .array(let list) = items else { return XCTFail("items is not an array") }
        XCTAssertEqual(list.compactMap { $0["kind"]?.stringValue }, ["file", "url", "text"])
        XCTAssertEqual(list.compactMap { $0["handle"]?.stringValue }, ["h_1", "h_2", "h_3"])
        XCTAssertEqual(list[0]["name"]?.stringValue, "rapor.pdf")
        XCTAssertNil(list[2]["name"])
        XCTAssertEqual(payload?["text"]?.stringValue, "https://example.com/a\nnot")
        XCTAssertNil(ComponentKitMedia.dropPayload([.text("x")], accepts: [.file], register: register))
        // The file itself never travels in the payload, only handles.
        XCTAssertFalse(String(describing: payload).contains("/tmp/rapor.pdf"))
    }

    func testScrubberAdvancesWithoutScriptAndEmitsSeekOnRelease() async throws {
        XCTAssertEqual(ComponentKitLiveTime.position(base: 30, rate: 1, at: 1_000, now: 1_010, duration: 240), 40)
        XCTAssertEqual(ComponentKitLiveTime.position(base: 30, rate: 1, at: 1_000, now: 1_020, duration: 240), 50)
        XCTAssertEqual(ComponentKitMedia.seekPosition(fraction: 0.25, duration: 200), 50)
        XCTAssertEqual(ComponentKitMedia.seekPosition(fraction: 2, duration: 200), 200)
        XCTAssertEqual(ComponentKitMedia.seekPosition(fraction: 0.5, duration: 0), 0)

        var emitted: [(String, JSONValue)] = []
        let node = WidgetViewNode.scrubber(elapsed: "state.e", duration: "state.d", rate: "state.r", at: "state.t", action: "seek")
        let state: JSONValue = .object([
            "e": .number(30), "d": .number(240), "r": .number(1), "t": .number(Date().timeIntervalSince1970)
        ])
        let image = try render(node, state: state, size: NSSize(width: 200, height: 40)) { emitted.append(($0, $1)) }
        XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 30)
        XCTAssertTrue(emitted.isEmpty, "only a drag release emits")
    }

    func testTextEditorSavesThroughHandleWithoutStateCopy() throws {
        let content = FakeContent()
        content.texts["h_note"] = "ilk"
        var emitted: [(String, JSONValue)] = []
        let saved = ComponentKitMedia.saveText(
            "gizli not", handle: "h_note", resolver: content, action: "save"
        ) { emitted.append(($0, $1)) }
        XCTAssertTrue(saved)
        XCTAssertEqual(content.texts["h_note"], "gizli not", "the text lives host-side")
        XCTAssertEqual(emitted.count, 1)
        XCTAssertEqual(emitted.first?.0, "save")
        XCTAssertEqual(emitted.first?.1, .object(["handle": .string("h_note")]))
        XCTAssertFalse(String(describing: emitted.first?.1 as Any).contains("gizli not"), "text never enters script state")

        // Unknown handle or a resolver that cannot edit: nothing saved, nothing emitted.
        emitted.removeAll()
        XCTAssertFalse(ComponentKitMedia.saveText("x", handle: "h_none", resolver: content, action: "save") { emitted.append(($0, $1)) })
        XCTAssertTrue(emitted.isEmpty)
    }

    func testMediaTransportFitsEightByFour() throws {
        let node = WidgetViewNode.mediaTransport(
            state: "state.playing",
            actions: WidgetMediaActions(
                playPause: "toggle", next: "next", previous: "previous", skipBack: "back", skipForward: "forward"
            )
        )
        let size = AppWidgetSize.eightByFour
        let frame = renderTestDashboardFrameSize(for: size)
        for playing in [true, false] {
            let image = try renderTestBitmap(
                AnyView(WidgetRecipeView(
                    node: node, state: .object(["playing": .bool(playing)]), locale: [:], accent: .green,
                    fontScale: 1, onAction: { _, _ in }
                ).padding(WidgetSurfaceMetrics.safeContentInset(for: size))),
                size: frame
            )
            XCTAssertGreaterThan(renderTestForegroundPixelCount(image), 100)
            XCTAssertEqual(renderTestForegroundPixelsOutsideSafeInset(image, size: size), 0)
        }
    }

    // MARK: - Artwork accent (Liquid Glass)

    private func cgImage(red: UInt8, green: UInt8, blue: UInt8) -> CGImage {
        var data = [UInt8](repeating: 0, count: 16 * 16 * 4)
        for index in 0..<(16 * 16) {
            data[index * 4] = red; data[index * 4 + 1] = green; data[index * 4 + 2] = blue; data[index * 4 + 3] = 255
        }
        let provider = CGDataProvider(data: Data(data) as CFData)!
        return CGImage(
            width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 64,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )!
    }

    func testArtworkAccentOfSolidRedIsReddishAndReadable() throws {
        let accent = try XCTUnwrap(ComponentKitArtworkAccent.components(from: cgImage(red: 255, green: 0, blue: 0)))
        XCTAssertTrue(accent.hue < 0.04 || accent.hue > 0.96, "hue \(accent.hue)")
        XCTAssertGreaterThan(accent.saturation, 0.8)
        XCTAssertGreaterThanOrEqual(accent.brightness, ComponentKitArtworkAccent.minimumBrightness)
    }

    func testArtworkAccentOfBlackIsClampedToReadable() throws {
        let accent = try XCTUnwrap(ComponentKitArtworkAccent.components(from: cgImage(red: 0, green: 0, blue: 0)))
        XCTAssertGreaterThanOrEqual(accent.brightness, ComponentKitArtworkAccent.minimumBrightness)
        XCTAssertLessThan(accent.saturation, 0.1)
    }

    func testArtworkAccentOfDarkGreyFallsBackToReadableSoftWhite() throws {
        let accent = try XCTUnwrap(ComponentKitArtworkAccent.components(from: cgImage(red: 40, green: 42, blue: 41)))
        XCTAssertLessThan(accent.saturation, 0.05)
        XCTAssertGreaterThanOrEqual(ComponentKitArtworkAccent.contrast(of: accent), 7)
    }

    func testArtworkAccentOfDeepBlueKeepsMinimumContrast() throws {
        let accent = try XCTUnwrap(ComponentKitArtworkAccent.components(from: cgImage(red: 0, green: 0, blue: 120)))
        XCTAssertGreaterThanOrEqual(ComponentKitArtworkAccent.contrast(of: accent), ComponentKitArtworkAccent.minimumContrast - 0.05)
        XCTAssertGreaterThan(accent.saturation, 0.15)
    }

    func testWaveformHeightsAreStaticWhenNotAnimated() {
        let still = ComponentKitWaveform.heights(phase: 0, animated: false)
        XCTAssertEqual(still, ComponentKitWaveform.heights(phase: 9, animated: false))
        XCTAssertEqual(still.count, ComponentKitWaveform.barCount)
        XCTAssertTrue(ComponentKitWaveform.heights(phase: 1.3, animated: true).allSatisfy { $0 > 0 && $0 <= 1 })
    }
}
