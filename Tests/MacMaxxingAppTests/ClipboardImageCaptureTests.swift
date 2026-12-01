import AppKit
import CoreGraphics
import Foundation
import ImageIO
import MacMaxxingCore
@testable import MacMaxxingApp
import UniformTypeIdentifiers
import XCTest

@MainActor
final class ClipboardImageCaptureTests: LocalizedTestCase {
    private final class Probe: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var mainThread = false
        let release = DispatchSemaphore(value: 0)
        let blockedCall: Int
        let fails: Bool
        init(blockedCall: Int = 1, fails: Bool = false) { self.blockedCall = blockedCall; self.fails = fails }
        var calls: Int { lock.withLock { count } }
        var ranOnMain: Bool { lock.withLock { mainThread } }
        func capture(_ request: ClipboardImageCaptureRequest) throws -> CapturedClipboardImage? {
            let call = lock.withLock { count += 1; mainThread = mainThread || Thread.isMainThread; return count }
            if call == blockedCall, release.wait(timeout: .now() + 3) != .success { throw CocoaError(.fileReadUnknown) }
            if fails { throw CocoaError(.fileReadCorruptFile) }
            return .init(data: request.data, width: 8, height: 8, deduplicationKey: ClipboardImageIdentity.key(for: request.data))
        }
    }

    private struct Fixture {
        let store: ClipboardHistoryStore
        let board: NSPasteboard
        let disk: HistoryPersistenceStore
    }

    private func withFixture(worker: ClipboardImageCaptureWorker, budget: Int = 512 * 1_024 * 1_024,
                             _ body: @MainActor (Fixture) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("clipboard-images-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let suite = "clipboard-images-" + UUID().uuidString
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        let board = NSPasteboard(name: .init(suite))
        let disk = HistoryPersistenceStore(fileURL: root.appendingPathComponent("history.json"))
        let store = ClipboardHistoryStore(pasteboard: board, persistenceStore: disk, pinDefaults: defaults,
                                         imageWorker: worker, maximumQueuedImageBytes: budget, frontmostAppID: { nil })
        defer { defaults.removePersistentDomain(forName: suite); board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
        do { try await body(Fixture(store: store, board: board, disk: disk)) }
        catch { await store.drainImageCaptures(); _ = await store.flush(); throw error }
        await store.drainImageCaptures()
        _ = await store.flush()
    }

    private func png(_ color: CGFloat = 0.2, size: Int = 8) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: color, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let bytes = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return bytes as Data
    }

    private func putImage(_ bytes: Data, on board: NSPasteboard, marker: NSPasteboard.PasteboardType? = nil) {
        let item = NSPasteboardItem()
        item.setData(bytes, forType: .png)
        if let marker { item.setData(Data(), forType: marker) }
        board.clearContents()
        XCTAssertTrue(board.writeObjects([item]))
    }

    private func started(_ probe: Probe, call: Int = 1) async throws {
        for _ in 0..<200 where probe.calls < call { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertGreaterThanOrEqual(probe.calls, call)
    }

    func testSlowImageKeepsMainActorResponsiveAndStaysBehindNewerTextOnDisk() async throws {
        let probe = Probe(); defer { probe.release.signal() }
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            putImage(try png(), on: f.board)
            XCTAssertFalse(f.store.poll())
            try await started(probe)
            XCTAssertFalse(probe.ranOnMain)
            f.board.clearContents(); f.board.setString("newer text", forType: .string)
            XCTAssertTrue(f.store.poll())
            XCTAssertEqual(f.store.snapshot().items.first?.kind, .text)
            probe.release.signal()
            let saved = await f.store.flush(); XCTAssertTrue(saved)
            XCTAssertEqual(f.store.snapshot().items.map(\.kind), [.text, .image])
            XCTAssertEqual(f.disk.load().clipboardEntries.map(\.item.kind), [.text, .image])
            XCTAssertEqual(f.board.string(forType: .string), "newer text")
        }
    }

    func testObservedImagesKeepTheirOwnedBytesWhenThePasteboardChangesAgain() async throws {
        let probe = Probe(); defer { probe.release.signal() }
        let first = try png(0.1), second = try png(0.8)
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            putImage(first, on: f.board); _ = f.store.poll()
            try await started(probe)
            putImage(second, on: f.board); _ = f.store.poll()
            probe.release.signal()
            _ = await f.store.flush()
            XCTAssertEqual(probe.calls, 2)
            XCTAssertEqual(f.disk.load().clipboardEntries.compactMap(\.payload.imageData), [second, first])
            XCTAssertEqual(f.board.data(forType: .png), second)
        }
    }

    func testClearDiscardsLateAndQueuedImagesButAllowsANewCopy() async throws {
        let probe = Probe(); defer { probe.release.signal() }
        let fresh = try png(0.9)
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            putImage(try png(0.1), on: f.board); _ = f.store.poll()
            try await started(probe)
            putImage(try png(0.2), on: f.board); _ = f.store.poll()
            f.store.clear()
            putImage(fresh, on: f.board); _ = f.store.poll()
            probe.release.signal()
            _ = await f.store.flush()
            XCTAssertEqual(f.disk.load().clipboardEntries.compactMap(\.payload.imageData), [fresh])
        }
    }

    func testDeletedImageIsNotResurrectedByItsPendingDuplicate() async throws {
        let probe = Probe(blockedCall: 2); defer { probe.release.signal() }
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            let bytes = try png()
            putImage(bytes, on: f.board); _ = f.store.poll(); _ = await f.store.flush()
            let id = try XCTUnwrap(f.store.snapshot().items.first?.id)
            putImage(bytes, on: f.board); _ = f.store.poll(); try await started(probe, call: 2)
            f.store.deleteItem(id: id)
            probe.release.signal(); _ = await f.store.flush()
            XCTAssertTrue(f.store.snapshot().items.isEmpty)
            XCTAssertTrue(f.disk.load().clipboardEntries.isEmpty)
        }
    }

    func testDeliberateCopyAfterDeletionCanReturnWhileOlderDuplicateIsPending() async throws {
        let probe = Probe(blockedCall: 2); defer { probe.release.signal() }
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            let bytes = try png()
            putImage(bytes, on: f.board); _ = f.store.poll(); _ = await f.store.flush()
            let old = try XCTUnwrap(f.store.snapshot().items.first?.id)
            putImage(bytes, on: f.board); _ = f.store.poll(); try await started(probe, call: 2)
            f.store.deleteItem(id: old)
            putImage(bytes, on: f.board); _ = f.store.poll()
            probe.release.signal(); _ = await f.store.flush()
            XCTAssertEqual(f.store.snapshot().items.count, 1)
            XCTAssertNotEqual(f.store.snapshot().items.first?.id, old)
            XCTAssertEqual(f.disk.load().clipboardEntries.count, 1)
        }
    }

    func testDisablingImageCaptureInvalidatesPendingWorkWithoutChangingClipboard() async throws {
        let probe = Probe(); defer { probe.release.signal() }
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            let bytes = try png()
            putImage(bytes, on: f.board); _ = f.store.poll(); try await started(probe)
            var prefs = LegacyTestDefaults.clipboardHistory
            prefs.booleanOptions["captureImages"] = false
            f.store.updatePreferences(prefs)
            probe.release.signal(); _ = await f.store.flush()
            XCTAssertTrue(f.store.snapshot().items.isEmpty)
            XCTAssertEqual(f.board.data(forType: .png), bytes)
        }
    }

    func testVaultAndConcealedImagesAreExcludedBeforeWorkerAdmission() async throws {
        let probe = Probe(blockedCall: 0)
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            var prefs = LegacyTestDefaults.clipboardHistory
            prefs.booleanOptions["ignoreConcealed"] = false; f.store.updatePreferences(prefs)
            putImage(try png(), on: f.board, marker: SecureShelfStore.privatePasteboardType)
            _ = f.store.poll(); await f.store.drainImageCaptures()
            XCTAssertEqual(probe.calls, 0)
            prefs.booleanOptions["ignoreConcealed"] = true; f.store.updatePreferences(prefs)
            putImage(try png(), on: f.board, marker: .init("org.nspasteboard.ConcealedType"))
            _ = f.store.poll(); await f.store.drainImageCaptures()
            XCTAssertEqual(probe.calls, 0)
            prefs.booleanOptions["ignoreConcealed"] = false; f.store.updatePreferences(prefs)
            putImage(try png(), on: f.board, marker: .init("org.nspasteboard.ConcealedType"))
            _ = f.store.poll(); _ = await f.store.flush()
            XCTAssertEqual(probe.calls, 1)
        }
    }

    func testQueueBudgetRefusesExtraImagesOnceAndPreservesClipboardAndAcceptedImage() async throws {
        let probe = Probe(); defer { probe.release.signal() }
        let accepted = try png(0.1), rejected = try png(0.8)
        try await withFixture(worker: .init(operation: { try probe.capture($0) }), budget: accepted.count) { f in
            var issues = 0; f.store.onCaptureIssue = { _ in issues += 1 }
            putImage(accepted, on: f.board); _ = f.store.poll(); try await started(probe)
            for _ in 0..<3 { putImage(rejected, on: f.board); _ = f.store.poll() }
            XCTAssertEqual(issues, 1)
            XCTAssertEqual(f.board.data(forType: .png), rejected)
            probe.release.signal(); _ = await f.store.flush()
            XCTAssertEqual(probe.calls, 1)
            XCTAssertEqual(f.disk.load().clipboardEntries.compactMap(\.payload.imageData), [accepted])
        }
    }

    func testFlushWaitsForAllAcceptedImageWorkWhileMainActorCanRun() async throws {
        let probe = Probe(); defer { probe.release.signal() }
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            putImage(try png(), on: f.board); _ = f.store.poll(); try await started(probe)
            var completed = false
            let flushing = Task { let saved = await f.store.flush(); completed = true; return saved }
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertFalse(completed)
            probe.release.signal()
            let saved = await flushing.value; XCTAssertTrue(saved)
            XCTAssertEqual(f.disk.load().clipboardEntries.count, 1)
        }
    }

    func testRealWorkerPreservesTIFFIdentityDimensionsAndCopyRoundTrip() async throws {
        try await withFixture(worker: .init()) { f in
            putImage(try png(), on: f.board)
            let expected = try XCTUnwrap(NSImage(pasteboard: f.board)?.tiffRepresentation)
            _ = f.store.poll(); _ = await f.store.flush()
            let item = try XCTUnwrap(f.store.snapshot().items.first)
            XCTAssertEqual(item.detail, "8x8")
            XCTAssertEqual(item.deduplicationKey, ClipboardImageIdentity.key(for: expected))
            XCTAssertEqual(f.disk.load().clipboardEntries.first?.payload.imageData, expected)
            XCTAssertTrue(f.store.copyItem(id: item.id))
            XCTAssertEqual(f.board.data(forType: .tiff), expected)
            XCTAssertNotNil(NSImage(pasteboard: f.board))
            XCTAssertFalse(f.store.poll())
        }
    }

    func testWorkerEnforcesSourcePixelAndOutputLimitsAndRejectsCorruptData() throws {
        let bytes = try png()
        let request = ClipboardImageCaptureRequest(data: bytes)
        XCTAssertThrowsError(try ClipboardImageCaptureWorker.read(request, maximumSourceBytes: bytes.count - 1))
        XCTAssertThrowsError(try ClipboardImageCaptureWorker.read(request, maximumPixels: 63))
        XCTAssertThrowsError(try ClipboardImageCaptureWorker.read(request, maximumOutputBytes: 1))
        XCTAssertThrowsError(try ClipboardImageCaptureWorker.read(.init(data: Data("not an image".utf8))))
    }

    func testFailedWorkerPreservesPreviousHistoryAndReportsIssue() async throws {
        let probe = Probe(fails: true); defer { probe.release.signal() }
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            f.board.clearContents(); f.board.setString("existing", forType: .string); _ = f.store.poll()
            var issues = 0; f.store.onCaptureIssue = { _ in issues += 1 }
            let bytes = try png(); putImage(bytes, on: f.board); _ = f.store.poll(); try await started(probe)
            probe.release.signal(); _ = await f.store.flush()
            XCTAssertEqual(issues, 1)
            XCTAssertEqual(f.disk.load().clipboardEntries.map(\.item.kind), [.text])
            XCTAssertEqual(f.board.data(forType: .png), bytes)
        }
    }

    func testLateImageCannotEvictNewerTextAtCapacityOrPinnedItem() async throws {
        let probe = Probe(); defer { probe.release.signal() }
        try await withFixture(worker: .init(operation: { try probe.capture($0) })) { f in
            var prefs = LegacyTestDefaults.clipboardHistory; prefs.maximumRows = 1
            f.store.updatePreferences(prefs)
            putImage(try png(), on: f.board); _ = f.store.poll(); try await started(probe)
            f.board.clearContents(); f.board.setString("newer", forType: .string); _ = f.store.poll()
            let id = try XCTUnwrap(f.store.snapshot().items.first?.id); f.store.togglePin(id: id)
            probe.release.signal(); _ = await f.store.flush()
            XCTAssertEqual(f.store.snapshot().items.map(\.id), [id])
            XCTAssertTrue(f.store.isPinned(id: id))
            XCTAssertEqual(f.disk.load().clipboardEntries.map(\.item.id), [id])
        }
    }

    func testDelayedCoordinatorRecordKeepsNewerDuplicateAndColdHistoryOrdering() async throws {
        func entry(_ id: String, _ time: Double, key: String? = nil) -> PersistedClipboardEntry {
            .init(item: .init(id: id, kind: .text, title: id, detail: nil, copiedAt: Date(timeIntervalSince1970: time),
                             deduplicationKey: key ?? id), payload: .text(id))
        }
        let initial = PersistedHistoryData(clipboardEntries: [entry("new", 30, key: "same"), entry("old", 10)], screenshots: [])
        let worker = HistoryPersistenceCoordinator(read: { .init(data: initial, isAvailable: true) },
                                                  write: { _ in true }, availability: { _ in .present }, saveDelay: 10)
        worker.submit(.recordDelayedClipboard(entry("late duplicate", 20, key: "same"), capacity: 100, pins: []))
        worker.submit(.recordDelayedClipboard(entry("middle", 20), capacity: 100, pins: []))
        let saved = await worker.flush()
        XCTAssertEqual(saved.data.clipboardEntries.map(\.item.id), ["new", "middle", "old"])
        XCTAssertEqual(saved.data.clipboardEntries.first?.payload.text, "new")
    }
}
