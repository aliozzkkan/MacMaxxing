import AppKit
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
@testable import MacMaxxingApp
import XCTest

final class SecureShelfPreviewAndDropTests: LocalizedTestCase {
    func testPDFIsLoadedAsAMultipageDocumentBeforeTheImageBranch() throws {
        let bytes = NSMutableData()
        let consumer = try XCTUnwrap(CGDataConsumer(data: bytes))
        var bounds = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        for _ in 0..<2 { context.beginPDFPage(nil); context.fill(bounds); context.endPDFPage() }
        context.closePDF()
        let data = bytes as Data
        for name in ["fixture.pdf", "fixture.PDF", "renamed.bin"] {
            guard case .pdf(let document) = try SecureShelfPreviewLoader.load(data, name: name) else {
                XCTFail("PDF must not become a flat image: \(name)"); continue
            }
            XCTAssertEqual(document.pageCount, 2)
        }
    }

    func testLargeImagePreviewIsDownsampledWithoutChangingOriginalData() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 3_000, height: 2_000, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 3_000, height: 2_000))
        let image = try XCTUnwrap(context.makeImage())
        let encoded = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(encoded, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let data = encoded as Data
        let digest = SHA256.hash(data: data)
        guard case .image(let preview) = try SecureShelfPreviewLoader.load(data, name: "fixture.png") else { return XCTFail("Missing image preview") }
        XCTAssertLessThanOrEqual(max(preview.width, preview.height), 1_200)
        XCTAssertEqual(preview.width * 2, preview.height * 3)
        XCTAssertEqual(SHA256.hash(data: data), digest)
        guard case .unsupported = try SecureShelfPreviewLoader.load(Data("arbitrary file".utf8), name: "fixture.bin") else { return XCTFail("Generic content must not be decoded as an image") }
    }

    private final class ProviderGate: @unchecked Sendable {
        private let lock = NSLock()
        private var replies: [(Data?, Error?) -> Void] = []
        private var starts = 0
        func provider() -> NSItemProvider {
            let provider = NSItemProvider()
            provider.registerDataRepresentation(forTypeIdentifier: UTType.utf8PlainText.identifier, visibility: .all) { [self] reply in
                lock.lock(); starts += 1; replies.append(reply); lock.unlock()
                return Progress(totalUnitCount: 1)
            }
            return provider
        }
        var requested: Int { lock.lock(); defer { lock.unlock() }; return starts }
        func finish(_ text: String) {
            lock.lock(); let reply = replies.isEmpty ? nil : replies.removeFirst(); lock.unlock()
            reply?(Data(text.utf8), nil)
        }
    }

    @MainActor private func waitFor(_ condition: () -> Bool) async throws {
        for _ in 0..<2_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("A fixture provider did not complete")
        throw CancellationError()
    }

    @MainActor
    func testDropLoadsOneProviderAtATimeAndKeepsEveryAcceptedText() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VaultDrop-" + UUID().uuidString)
        let board = NSPasteboard(name: .init("vault-drop-" + UUID().uuidString))
        let store = SecureShelfStore(directory: folder, observeSystem: false, pasteboard: board)
        defer { store.lock(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        try store.openForTesting(key: SymmetricKey(size: .bits256))
        let gate = ProviderGate()
        XCTAssertTrue(store.acceptDrop([gate.provider(), gate.provider(), gate.provider()]))
        try await waitFor { gate.requested == 1 }
        XCTAssertEqual(store.pendingDropUsage.providers, 3)
        gate.finish("first private fixture")
        try await waitFor { gate.requested == 2 }
        XCTAssertEqual(store.entries.count, 1)
        gate.finish("second private fixture")
        try await waitFor { gate.requested == 3 }
        gate.finish("third private fixture")
        try await waitFor { store.entries.count == 3 }
        XCTAssertEqual(Set(try store.entries.map { String(decoding: try store.content(for: $0.id), as: UTF8.self) }),
                       ["first private fixture", "second private fixture", "third private fixture"])
    }

    @MainActor
    func testDropCountIsBoundedBeforeProvidersLoadAndLateCompletionAfterLockIsDiscarded() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("VaultDropBound-" + UUID().uuidString)
        let board = NSPasteboard(name: .init("vault-drop-bound-" + UUID().uuidString))
        let store = SecureShelfStore(directory: folder, observeSystem: false, pasteboard: board)
        defer { store.lock(); board.releaseGlobally(); try? FileManager.default.removeItem(at: folder) }
        try store.openForTesting(key: SymmetricKey(size: .bits256))
        let gate = ProviderGate()
        XCTAssertTrue(store.acceptDrop((0..<101).map { _ in gate.provider() }))
        try await waitFor { gate.requested == 1 }
        XCTAssertEqual(store.pendingDropUsage.providers, 100)
        XCTAssertNotNil(store.displayMessage)
        store.lock()
        gate.finish("must not survive the lock")
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(gate.requested, 1)
        XCTAssertEqual(store.pendingDropUsage.providers, 0)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertNil(store.displayMessage)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["vault.check"])
    }
}
