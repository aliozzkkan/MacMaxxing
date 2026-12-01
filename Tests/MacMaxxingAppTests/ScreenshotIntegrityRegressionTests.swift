import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class ScreenshotIntegrityRegressionTests: LocalizedTestCase {
    private let strokes = [ScreenshotAnnotationStroke(points: [.init(x: 0.1, y: 0.25), .init(x: 0.9, y: 0.25)],
                                                     color: .red, widthFraction: 0.1)]

    private func image() throws -> LoadedScreenshotImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(.init(x: 0, y: 0, width: 120, height: 80))
        return LoadedScreenshotImage(image: try XCTUnwrap(context.makeImage()))
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ScreenshotIntegrity-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func source(in directory: URL, type: UTType = .png, extension suffix: String = "png") throws -> URL {
        let url = directory.appendingPathComponent("Screenshot ü." + suffix)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try image().image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testPNGJPEGHEICAndTIFFKeepTheirActualFormatDimensionsAndStrokeOrientation() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        for (type, suffix) in [(UTType.png, "png"), (.jpeg, "jpg"), (.heic, "heic"), (.tiff, "tiff")] {
            let url = try source(in: root, type: type, extension: suffix)
            let saved = try ScreenshotAnnotationService.perform(.init(image: try image(), sourceURL: url,
                                                                       strokes: strokes, overwrite: true))
            let output = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
            XCTAssertEqual(CGImageSourceGetType(output) as String?, type.identifier, suffix)
            XCTAssertEqual(saved.url, url)
            XCTAssertEqual(saved.image.image.width, 120)
            XCTAssertEqual(saved.image.image.height, 80)
            let rep = NSBitmapImageRep(cgImage: saved.image.image)
            let top = try XCTUnwrap(rep.colorAt(x: 60, y: 20)?.usingColorSpace(.deviceRGB))
            let bottom = try XCTUnwrap(rep.colorAt(x: 60, y: 60)?.usingColorSpace(.deviceRGB))
            XCTAssertGreaterThan(top.redComponent - top.greenComponent, 0.2, suffix)
            XCTAssertLessThan(abs(bottom.redComponent - bottom.greenComponent), 0.15, suffix)
        }
    }

    func testEncodedPreviewMatchesTheCommittedFileAndDoesNotNeedAPostSaveRead() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root)
        let access = AccessProbe()
        let saved = try ScreenshotAnnotationService.perform(.init(image: try image(), sourceURL: url, strokes: strokes, overwrite: true),
            access: access.access, write: { data, target, overwrite in
                XCTAssertTrue(access.isActive)
                try ScreenshotAnnotationService.writeAtomically(data, to: target, overwrite: overwrite)
                // Model access being revoked immediately after a successful commit.
                try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: target.path)
            })
        XCTAssertEqual(saved.url, url)
        XCTAssertEqual(saved.image.image.width, 120)
        XCTAssertEqual(access.events, ["begin", "end"])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        let actual = try ScreenshotImageLoader.read(url)
        XCTAssertEqual(actual.image.dataProvider?.data as Data?, saved.image.image.dataProvider?.data as Data?)
    }

    func testExclusiveCopyRetryPreservesAnExternalFileAndOriginal() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root); let original = try Data(contentsOf: url)
        var collision: URL?; let external = Data("another app's file".utf8)
        let saved = try ScreenshotAnnotationService.perform(.init(image: try image(), sourceURL: url, strokes: strokes, overwrite: false),
            write: { data, target, overwrite in
                if collision == nil { collision = target; try external.write(to: target) }
                try ScreenshotAnnotationService.writeAtomically(data, to: target, overwrite: overwrite)
            })
        XCTAssertNotEqual(saved.url, collision)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(collision)), external)
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(saved.url.lastPathComponent, "Screenshot ü-İşaretli-2.png")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".MacMaxxing-annotation-") })
    }

    func testCopyAndHEICOverwriteOnTheActualProjectVolume() throws {
        let project = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = project.appendingPathComponent(".build/screenshot-integrity-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root, type: .heic, extension: "heic")
        let request = ScreenshotAnnotationService.Request(image: try image(), sourceURL: url, strokes: strokes, overwrite: true)
        let saved = try ScreenshotAnnotationService.perform(request)
        XCTAssertEqual(CGImageSourceGetType(try XCTUnwrap(CGImageSourceCreateWithURL(saved.url as CFURL, nil))) as String?, UTType.heic.identifier)
        let heic = try Data(contentsOf: url)
        let copy = try ScreenshotAnnotationService.perform(.init(image: saved.image, sourceURL: url, strokes: strokes, overwrite: false))
        XCTAssertEqual(CGImageSourceGetType(try XCTUnwrap(CGImageSourceCreateWithURL(copy.url as CFURL, nil))) as String?, UTType.png.identifier)
        XCTAssertEqual(try Data(contentsOf: url), heic)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path).count, 2)
    }

    func testInvalidOversizedAndUnsupportedWritesKeepOriginalAndReleaseAccess() throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root); let original = try Data(contentsOf: url)
        for mode in 0..<5 {
            let access = AccessProbe(); var writes = 0
            let invalid = ScreenshotAnnotationStroke(points: [.init(x: .nan, y: 0.5)], color: .red, widthFraction: 0.1)
            let request = ScreenshotAnnotationService.Request(image: try image(), sourceURL: url,
                strokes: mode == 2 ? [invalid] : mode == 3 ? [] : strokes, overwrite: true)
            XCTAssertThrowsError(try ScreenshotAnnotationService.perform(request, access: access.access,
                maximumBytes: mode == 0 ? original.count - 1 : ScreenshotImageLoader.maximumFileBytes,
                maximumPixels: mode == 1 ? 9_599 : ScreenshotImageLoader.maximumDecodedPixels,
                write: { _, _, _ in writes += 1; throw CocoaError(.fileWriteNoPermission) }))
            XCTAssertEqual(writes, mode == 4 ? 1 : 0)
            XCTAssertEqual(access.events, ["begin", "end"])
            XCTAssertEqual(try Data(contentsOf: url), original)
        }
        let unsupported = root.appendingPathComponent("Screenshot.invalid-extension")
        try original.write(to: unsupported)
        XCTAssertThrowsError(try ScreenshotAnnotationService.perform(.init(image: try image(), sourceURL: unsupported,
                                                                           strokes: strokes, overwrite: true)))
        XCTAssertEqual(try Data(contentsOf: unsupported), original)
    }

    func testPreviewAndOCRUseFolderAccessAndEarlyByteAndPixelLimits() throws {
        try VisionAvailability.skipUnlessAvailable()
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root); let bytes = try Data(contentsOf: url).count
        for isOCR in [false, true] {
            for mode in 0..<3 {
                let access = AccessProbe()
                let operation = {
                    if isOCR { _ = try ScreenReadingService.recognize(url: url, access: access.access,
                        maximumBytes: mode == 1 ? bytes - 1 : bytes,
                        maximumPixels: mode == 2 ? 9_599 : 9_600) }
                    else { _ = try ScreenshotImageLoader.read(url, access: access.access,
                        maximumBytes: mode == 1 ? bytes - 1 : bytes,
                        maximumPixels: mode == 2 ? 9_599 : 9_600) }
                }
                if mode == 0 { XCTAssertNoThrow(try operation()) }
                else { XCTAssertThrowsError(try operation()) { XCTAssertEqual(($0 as NSError).code, NSFileReadTooLargeError) } }
                XCTAssertEqual(access.events, ["begin", "end"])
                XCTAssertEqual(access.folders.map(\.path), [root.path])
            }
        }
    }

    func testDeniedImageAndOCRRecoverAfterFolderAccessReturns() throws {
        try VisionAvailability.skipUnlessAvailable()
        let root = try directory(); defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path); try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        XCTAssertThrowsError(try ScreenshotImageLoader.read(url))
        XCTAssertThrowsError(try ScreenReadingService.recognize(url: url))
        let access = ScreenshotFileAccess(begin: { folder in
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path); return folder
        }, end: { folder in try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path) })
        XCTAssertNoThrow(try ScreenshotImageLoader.read(url, access: access))
        XCTAssertNoThrow(try ScreenReadingService.recognize(url: url, access: access))
    }

    @MainActor
    func testFailedImageCopyPreservesClipboardAndNormalCopyWritesFullImage() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root)
        let board = NSPasteboard(name: .init("ScreenshotCopyTests." + UUID().uuidString)); defer { board.releaseGlobally() }
        board.clearContents(); board.setString("keep me", forType: .string)
        let count = board.changeCount
        let failed = await ScreenshotHistoryActionService.copyImage(path: root.appendingPathComponent("missing.png").path, pasteboard: board)
        XCTAssertFalse(failed); XCTAssertEqual(board.changeCount, count)
        XCTAssertEqual(board.string(forType: .string), "keep me")
        let copied = await ScreenshotHistoryActionService.copyImage(path: url.path, pasteboard: board)
        XCTAssertTrue(copied)
        let rep = try XCTUnwrap(board.data(forType: .tiff).flatMap(NSBitmapImageRep.init(data:)))
        XCTAssertEqual(rep.pixelsWide, 120); XCTAssertEqual(rep.pixelsHigh, 80)
    }

    @MainActor
    func testLateAndCancelledCopiesCannotReplaceNewClipboard() async throws {
        let board = NSPasteboard(name: .init("ScreenshotCopyTests." + UUID().uuidString)); defer { board.releaseGlobally() }
        for cancel in [false, true] {
            let gate = ImageGate(); let loaded = try image()
            board.clearContents(); board.setString("before", forType: .string)
            let task = Task { await ScreenshotHistoryActionService.copyImage(path: "/tmp/fixture.png", pasteboard: board,
                                                                             load: { _ in try await gate.wait() }) }
            try await Self.awaitReady { await gate.isWaiting }
            if cancel { task.cancel() }
            else { board.clearContents(); board.setString("new copy", forType: .string) }
            await gate.release(loaded)
            let success = await task.value
            XCTAssertFalse(success)
            XCTAssertEqual(board.string(forType: .string), cancel ? "before" : "new copy")
        }
    }

    @MainActor
    func testNewestImageRequestWinsEvenWhenOldReadReturnsFirst() async throws {
        let board = NSPasteboard(name: .init("ScreenshotCopyTests." + UUID().uuidString)); defer { board.releaseGlobally() }
        board.clearContents(); board.setString("before", forType: .string)
        let old = ImageGate(); let new = ImageGate(); let loaded = try image()
        let first = Task { await ScreenshotHistoryActionService.copyImage(path: "/tmp/old.png", pasteboard: board, load: { _ in try await old.wait() }) }
        try await Self.awaitReady { await old.isWaiting }
        let second = Task { await ScreenshotHistoryActionService.copyImage(path: "/tmp/new.png", pasteboard: board, load: { _ in try await new.wait() }) }
        try await Self.awaitReady { await new.isWaiting }
        await old.release(loaded); let oldSuccess = await first.value
        XCTAssertFalse(oldSuccess); XCTAssertEqual(board.string(forType: .string), "before")
        await new.release(loaded); let newSuccess = await second.value
        XCTAssertTrue(newSuccess); XCTAssertNotNil(board.data(forType: .tiff))
    }

    @MainActor
    func testSlowOrFailedTIFFEncodingDoesNotClearANewerClipboard() async throws {
        let board = NSPasteboard(name: .init("ScreenshotCopyTests." + UUID().uuidString)); defer { board.releaseGlobally() }
        let loaded = try image()
        for fail in [false, true] {
            let gate = DataGate()
            board.clearContents(); board.setString("original copy", forType: .string)
            let task = Task { await ScreenshotHistoryActionService.copyImage(path: "/tmp/image.png", pasteboard: board,
                load: { _ in loaded }, encode: { _ in try await gate.wait() }) }
            try await Self.awaitReady { await gate.isWaiting }
            if !fail { board.clearContents(); board.setString("newer copy", forType: .string) }
            await gate.release(failure: fail)
            let copied = await task.value
            XCTAssertFalse(copied)
            XCTAssertEqual(board.string(forType: .string), fail ? "original copy" : "newer copy")
        }
        let count = board.changeCount
        let empty = await ScreenshotHistoryActionService.copyImage(path: "/tmp/image.png", pasteboard: board,
                                                                   load: { _ in loaded }, encode: { _ in Data() })
        XCTAssertFalse(empty); XCTAssertEqual(board.changeCount, count)
    }

    @MainActor
    func testSlowRealAnnotationWorkerKeepsUIResponsiveAndCancelsBeforeCommit() async throws {
        let root = try directory(); defer { try? FileManager.default.removeItem(at: root) }
        let url = try source(in: root); let original = try Data(contentsOf: url)
        let started = expectation(description: "background writer"); let release = DispatchSemaphore(value: 0)
        let worker = ScreenshotAnnotationWorker { request in
            XCTAssertFalse(Thread.isMainThread)
            return try ScreenshotAnnotationService.perform(request, write: { data, target, overwrite in
                started.fulfill(); _ = release.wait(timeout: .now() + 3)
                try Task.checkCancellation()
                try ScreenshotAnnotationService.writeAtomically(data, to: target, overwrite: overwrite)
            })
        }
        let request = ScreenshotAnnotationService.Request(image: try image(), sourceURL: url, strokes: strokes, overwrite: true)
        let task = Task { try await worker.save(request) }
        await fulfillment(of: [started], timeout: 2)
        // This point is reached on the main actor while the worker is still waiting.
        XCTAssertEqual(try Data(contentsOf: url), original)
        task.cancel(); release.signal()
        do { _ = try await task.value; XCTFail("Cancelled preparation cannot write") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    @MainActor
    func testClosedSaveCannotApplyLateSuccessOrErrorOrStopReplacement() async throws {
        for oldFails in [false, true] {
            let gate = SaveGate(); let session = ScreenshotAnnotationSession(operation: { try await gate.wait($0) })
            let request = ScreenshotAnnotationService.Request(image: try image(), sourceURL: URL(fileURLWithPath: "/tmp/fixture.png"), strokes: strokes, overwrite: true)
            var oldCallbacks = 0; var replacementCallbacks = 0
            XCTAssertTrue(session.save(request, onSaved: { _ in oldCallbacks += 1 }, onError: { _ in oldCallbacks += 1 }))
            try await Self.awaitReady { await gate.count == 1 }
            XCTAssertFalse(session.save(request, onSaved: { _ in XCTFail("duplicate") }, onError: { _ in XCTFail("duplicate") }))
            session.cancel()
            XCTAssertTrue(session.save(request, onSaved: { _ in replacementCallbacks += 1 }, onError: { _ in XCTFail("replacement") }))
            try await Self.awaitReady { await gate.count == 2 }
            await gate.finish(index: 0, failure: oldFails)
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertTrue(session.isSaving); XCTAssertEqual(oldCallbacks, 0)
            await gate.finish(index: 1, failure: false)
            try await Self.awaitReady { await MainActor.run { !session.isSaving } }
            XCTAssertEqual(replacementCallbacks, 1); XCTAssertEqual(oldCallbacks, 0)
        }
    }

    @MainActor
    func testDrawingOrUndoDuringSaveKeepsEveryNewEditAndBaseImage() async throws {
        for undo in [false, true] {
            let loaded = try image(); let original = NSImage(cgImage: loaded.image, size: .zero)
            let editor = ScreenshotAnnotationEditor(image: original)
            editor.strokes = strokes
            let gate = SaveGate(); let session = ScreenshotAnnotationSession(operation: { try await gate.wait($0) })
            var refreshed = 0
            editor.save(using: session, sourceURL: URL(fileURLWithPath: "/tmp/fixture.png"), overwrite: true,
                        onOverwrite: { refreshed += 1 }, onError: { _ in XCTFail("save") })
            try await Self.awaitReady { await gate.count == 1 }
            if undo { editor.strokes.removeAll() }
            else { editor.strokes.append(.init(points: [.init(x: 0.4, y: 0.6)], color: .blue, widthFraction: 0.04)) }
            let expected = editor.strokes
            await gate.finish(index: 0, failure: false)
            try await Self.awaitReady { await MainActor.run { !session.isSaving } }
            XCTAssertTrue(editor.image === original); XCTAssertEqual(editor.strokes, expected)
            XCTAssertNil(editor.savedName); XCTAssertEqual(refreshed, 1)
        }
    }

    @MainActor
    func testUnchangedSaveCopyAndFailureKeepExistingEditorBehavior() async throws {
        for mode in 0..<3 {
            let original = NSImage(cgImage: try image().image, size: .zero)
            let editor = ScreenshotAnnotationEditor(image: original); editor.strokes = strokes
            let gate = SaveGate(); let session = ScreenshotAnnotationSession(operation: { try await gate.wait($0) })
            var errors = 0; var refreshed = 0
            editor.save(using: session, sourceURL: URL(fileURLWithPath: "/tmp/fixture.png"), overwrite: mode != 1,
                        onOverwrite: { refreshed += 1 }, onError: { _ in errors += 1 })
            try await Self.awaitReady { await gate.count == 1 }; await gate.finish(index: 0, failure: mode == 2)
            try await Self.awaitReady { await MainActor.run { !session.isSaving } }
            XCTAssertEqual(errors, mode == 2 ? 1 : 0); XCTAssertEqual(refreshed, mode == 0 ? 1 : 0)
            XCTAssertEqual(editor.strokes, mode == 0 ? [] : strokes)
            XCTAssertEqual(editor.image === original, mode != 0)
            XCTAssertEqual(editor.savedName, mode == 0 ? "Kaydedildi" : mode == 1 ? "fixture.png" : nil)
        }
    }

    private static func awaitReady(_ ready: @escaping @Sendable () async -> Bool) async throws {
        for _ in 0..<200 { if await ready() { return }; try await Task.sleep(for: .milliseconds(5)) }
        XCTFail("Worker did not reach expected state")
    }
}

private final class AccessProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var recorded: [String] = []
    private var requested: [URL] = []
    var isActive: Bool { lock.withLock { active } }
    var events: [String] { lock.withLock { recorded } }
    var folders: [URL] { lock.withLock { requested } }
    var access: ScreenshotFileAccess {
        ScreenshotFileAccess(begin: { [self] folder in
            lock.withLock { active = true; recorded.append("begin"); requested.append(folder) }; return folder
        }, end: { [self] _ in lock.withLock { active = false; recorded.append("end") } })
    }
}

private actor ImageGate {
    var isWaiting: Bool { continuation != nil }
    private var continuation: CheckedContinuation<LoadedScreenshotImage, Error>?
    func wait() async throws -> LoadedScreenshotImage { try await withCheckedThrowingContinuation { continuation = $0 } }
    func release(_ image: LoadedScreenshotImage) { continuation?.resume(returning: image); continuation = nil }
}

private actor DataGate {
    var isWaiting: Bool { continuation != nil }
    private var continuation: CheckedContinuation<Data, Error>?
    func wait() async throws -> Data { try await withCheckedThrowingContinuation { continuation = $0 } }
    func release(failure: Bool) {
        if failure { continuation?.resume(throwing: CocoaError(.fileWriteUnknown)) }
        else { continuation?.resume(returning: Data("delayed image data".utf8)) }
        continuation = nil
    }
}

private actor SaveGate {
    private var pending: [(ScreenshotAnnotationService.Request, CheckedContinuation<ScreenshotAnnotationService.Saved, Error>)] = []
    var count: Int { pending.count }
    func wait(_ request: ScreenshotAnnotationService.Request) async throws -> ScreenshotAnnotationService.Saved {
        try await withCheckedThrowingContinuation { pending.append((request, $0)) }
    }
    func finish(index: Int, failure: Bool) {
        let (request, continuation) = pending[index]
        if failure { continuation.resume(throwing: CocoaError(.fileWriteNoPermission)) }
        else { continuation.resume(returning: .init(url: request.sourceURL, image: request.image)) }
    }
}
