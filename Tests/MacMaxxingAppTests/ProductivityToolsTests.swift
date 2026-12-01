import AppKit
import AudioToolbox
import CoreImage
import SwiftUI
import XCTest
import MacMaxxingCore
@testable import MacMaxxingApp

final class ProductivityToolsTests: XCTestCase {
    @MainActor
    func testClipboardExclusionAndRetentionPersistWithoutChangingSystemClipboard() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let storage = HistoryPersistenceStore(fileURL: directory.appendingPathComponent("history.json"))
        let old = ClipboardHistoryItem(id: "old", kind: .text, title: "expired", detail: nil,
            copiedAt: Date().addingTimeInterval(-7200), deduplicationKey: "old")
        let recent = ClipboardHistoryItem(id: "recent", kind: .text, title: "keep", detail: nil,
            copiedAt: Date(), deduplicationKey: "recent")
        storage.save(PersistedHistoryData(clipboardEntries: [
            PersistedClipboardEntry(item: old, payload: .text("expired")),
            PersistedClipboardEntry(item: recent, payload: .text("keep"))
        ], screenshots: []))
        let board = NSPasteboard(name: .init("MacMaxxing.Tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let store = ClipboardHistoryStore(pasteboard: board, persistenceStore: storage, frontmostAppID: { "com.example.Private" })
        var p = LegacyTestDefaults.clipboardHistory
        p.integerOptions[ProductivityPreferences.clipboardRetention] = 1
        p.textOptions[ProductivityPreferences.ignoredClipboardApps] = "com.example.Private"
        store.updatePreferences(p)
        let saved = await store.flush()
        XCTAssertTrue(saved)
        XCTAssertEqual(store.snapshot().items.map(\.id), ["recent"])
        XCTAssertEqual(storage.load().clipboardEntries.map(\.item.id), ["recent"])
        board.clearContents(); board.setString("must not be stored", forType: .string)
        XCTAssertFalse(store.poll())
        XCTAssertEqual(store.snapshot().items.count, 1)
        p.textOptions[ProductivityPreferences.ignoredClipboardApps] = ""
        store.updatePreferences(p)
        board.clearContents(); board.setString("allowed", forType: .string)
        XCTAssertTrue(store.poll())
        XCTAssertEqual(store.snapshot().items.first?.title, "allowed")
        _ = await store.flush()
    }

    @MainActor
    func testFastSwitchAfterExcludedAppDoesNotCaptureItsClipboard() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let board = NSPasteboard(name: .init("MacMaxxing.Tests.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let store = ClipboardHistoryStore(pasteboard: board, persistenceStore: HistoryPersistenceStore(fileURL: url), frontmostAppID: { "com.example.Allowed" })
        var p = LegacyTestDefaults.clipboardHistory
        p.textOptions[ProductivityPreferences.ignoredClipboardApps] = "com.example.Private"
        store.updatePreferences(p)
        store.noteAppActivation("com.example.Private")
        store.noteAppActivation("com.example.Allowed")
        board.clearContents(); board.setString("excluded source", forType: .string)
        XCTAssertFalse(store.poll())
        XCTAssertTrue(store.snapshot().items.isEmpty)
        board.clearContents(); board.setString("next allowed copy", forType: .string)
        XCTAssertTrue(store.poll())
        _ = await store.flush()
    }

    func testQRReadingFromGeneratedImage() throws {
        try VisionAvailability.skipUnlessAvailable()
        let generator = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
        generator.setValue(Data("https://example.com/macmaxxing".utf8), forKey: "inputMessage")
        let qr = try XCTUnwrap(generator.outputImage).transformed(by: .init(scaleX: 10, y: 10))
        let image = try XCTUnwrap(CIContext().createCGImage(qr, from: qr.extent))
        let rep = NSBitmapImageRep(cgImage: image)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("qr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        let result = try ScreenReadingService.recognize(url: url)
        XCTAssertEqual(result.codes, ["https://example.com/macmaxxing"])
    }

    @MainActor
    func testTextReadingFromGeneratedImage() throws {
        try VisionAvailability.skipUnlessAvailable()
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1000, pixelsHigh: 160, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 1000, height: 160).fill()
        ("MacMaxxing 2026" as NSString).draw(at: NSPoint(x: 30, y: 50), withAttributes: [.font: NSFont.systemFont(ofSize: 64), .foregroundColor: NSColor.black])
        NSGraphicsContext.restoreGraphicsState()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ocr-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        let result = try ScreenReadingService.recognize(url: url)
        XCTAssertTrue(result.text.contains("2026"), result.text)
        XCTAssertTrue(result.text.localizedCaseInsensitiveContains("MacMaxxing"), result.text)
    }

    func testAudioGainAndChannelMappingDoesNotLeakOtherInputs() {
        let input = AudioBufferList.allocate(maximumBuffers: 2)
        let output = AudioBufferList.allocate(maximumBuffers: 1)
        defer { input.unsafeMutablePointer.deallocate(); output.unsafeMutablePointer.deallocate() }
        var unrelated: [Float] = [9, 9, 9, 9]
        var stereo: [Float] = [0.8, -0.6, 0.4, -0.2]
        var result: [Float] = [7, 7, 7, 7]
        unrelated.withUnsafeMutableBytes { other in
            stereo.withUnsafeMutableBytes { source in
                result.withUnsafeMutableBytes { destination in
                    input[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(other.count), mData: other.baseAddress)
                    input[1] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(source.count), mData: source.baseAddress)
                    output[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(destination.count), mData: destination.baseAddress)
                    AudioPCMTransfer.copy(input: input.unsafePointer, output: output.unsafeMutablePointer, gain: 0.5, planar: false)
                }
            }
        }
        XCTAssertEqual(result, [0.4, -0.3, 0.2, -0.1])
    }

    func testAudioPlanarInputAndMute() {
        let input = AudioBufferList.allocate(maximumBuffers: 2)
        let output = AudioBufferList.allocate(maximumBuffers: 1)
        defer { input.unsafeMutablePointer.deallocate(); output.unsafeMutablePointer.deallocate() }
        var left: [Float] = [0.2, 0.6]
        var right: [Float] = [-0.4, -0.8]
        var result: [Float] = [9, 9, 9, 9]
        left.withUnsafeMutableBytes { l in
            right.withUnsafeMutableBytes { r in
                result.withUnsafeMutableBytes { destination in
                    input[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(l.count), mData: l.baseAddress)
                    input[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(r.count), mData: r.baseAddress)
                    output[0] = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(destination.count), mData: destination.baseAddress)
                    AudioPCMTransfer.copy(input: input.unsafePointer, output: output.unsafeMutablePointer, gain: 1, planar: true)
                }
            }
        }
        XCTAssertEqual(result, [0.2, -0.4, 0.6, -0.8])
        left.withUnsafeMutableBytes { l in
            right.withUnsafeMutableBytes { r in
                result.withUnsafeMutableBytes { destination in
                    input[0].mData = l.baseAddress; input[1].mData = r.baseAddress; output[0].mData = destination.baseAddress
                    AudioPCMTransfer.copy(input: input.unsafePointer, output: output.unsafeMutablePointer, gain: 0, planar: true)
                }
            }
        }
        XCTAssertEqual(result, [0, 0, 0, 0])
    }

    @MainActor
    func testProductivityWindowsRenderAtMinimumSizes() throws {
        let views: [(String, AnyView, NSSize)] = [
            ("command-palette", AnyView(CommandPaletteView(commands: [PaletteCommand(id: "test", title: "Ekrandan metin ve QR oku", subtitle: "Alan seçerek cihaz üzerinde metin tanıma", symbol: "text.viewfinder", action: {})], perform: { _ in })), NSSize(width: 600, height: 460)),
            ("mixer-empty", AnyView(ApplicationMixerView(model: ApplicationAudioMixer())), NSSize(width: 480, height: 320))
        ]
        for (name, view, size) in views {
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(x: -3000, y: -3000, width: size.width, height: size.height), styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.appearance = NSAppearance(named: .aqua)
            window.orderFrontRegardless()
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.08))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            window.orderOut(nil)
            XCTAssertGreaterThanOrEqual(rep.pixelsWide, Int(size.width))
            XCTAssertGreaterThanOrEqual(rep.pixelsHigh, Int(size.height))
            if let path = ProcessInfo.processInfo.environment["MACMAXXING_UI_RENDER_OUTPUT"] {
                let directory = URL(fileURLWithPath: path)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
            }
        }
    }
}
