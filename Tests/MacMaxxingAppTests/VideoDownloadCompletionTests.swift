import Darwin
import AppKit
import Foundation
import MacMaxxingCore
import SwiftUI
@testable import MacMaxxingApp
import XCTest

@MainActor
final class VideoDownloadCompletionTests: LocalizedTestCase {
    private func fixture() throws -> (URL, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("video-completion-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let engine = root.appendingPathComponent("fixture.py")
        try Self.engine.write(to: engine, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: engine.path)
        return (root, engine)
    }

    private func service(_ root: URL, _ engine: URL) -> VideoDownloadService {
        .init(prepareEngine: { engine }, prepareFFmpeg: { URL(fileURLWithPath: "/usr/bin/true") }, downloadsDirectory: root)
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<1_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw NSError(domain: "VideoCompletionFixtureTimeout", code: 1)
    }

    private func start(_ service: VideoDownloadService, _ mode: String, format: VideoDownloaderFormat = .compatibleMP4) {
        var preferences = LegacyTestDefaults.videoDownloader
        preferences.textOptions[VideoDownloaderWidgetPreferences.formatKey] = format.rawValue
        service.start(url: URL(string: "https://example.test/" + mode)!, preferences: preferences)
    }

    func testZeroExitWithoutAnyOutputIsFailure() async throws {
        let (root, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = service(root, URL(fileURLWithPath: "/usr/bin/true"))
        start(service, "none")
        try await wait { service.phase == .failed }
        XCTAssertNil(service.destinationPath)
        XCTAssertEqual(service.progress, 0)
        XCTAssertTrue(service.statusMessage.contains("son dosya doğrulanamadı"))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".MacMaxxing-download-") })
    }

    func testMissingEmptyDirectoryPartialAndTemporaryOutputsAreNotSuccess() async throws {
        for mode in ["missing", "empty", "directory", "partial", "temporary", "relative"] {
            let (root, engine) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let service = service(root, engine)
            start(service, mode)
            try await wait { service.phase == .failed || service.phase == .completed }
            XCTAssertEqual(service.phase, .failed, mode)
            XCTAssertNil(service.destinationPath, mode)
            XCTAssertEqual(service.progress, 0, mode)
            if mode == "empty" { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("output.mp4")).count, 0) }
            if mode == "partial" { XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("output.mp4.part")), Data("keep".utf8)) }
            XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: root.path).contains { $0.hasPrefix(".MacMaxxing-download-") })
        }
    }

    func testVerifiedFinalFilesCompleteForVideoOriginalAndMP3() async throws {
        for (mode, format) in [("video", VideoDownloaderFormat.compatibleMP4), ("original", .original), ("audio", .audioMP3)] {
            let (root, engine) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let service = service(root, engine)
            start(service, mode, format: format)
            try await wait { service.phase == .failed || service.phase == .completed }
            XCTAssertEqual(service.phase, .completed)
            XCTAssertEqual(service.progress, 1)
            let path = try XCTUnwrap(service.destinationPath)
            XCTAssertTrue(path.contains("Görsel 😀"))
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("finished content".utf8))
            service.cancel()
            XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), Data("finished content".utf8))
        }
    }

    func testPreliminaryDestinationIsNotFinalEvenWhenThatFileExists() async throws {
        let (root, engine) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = service(root, engine)
        start(service, "preliminary")
        try await wait { service.phase == .failed || service.phase == .completed }
        XCTAssertEqual(service.phase, .failed)
        XCTAssertNil(service.destinationPath)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("output.mp4")), Data("keep".utf8))
    }

    func testFileOutsideDownloadsAndSymlinkCannotBeClaimedAsSaved() throws {
        let (root, _) = try fixture()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("video-unrelated-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: outside) }
        try Data("unrelated".utf8).write(to: outside)
        let link = root.appendingPathComponent("linked.mp4")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        for path in [outside.path, link.path, root.path, "relative.mp4"] {
            XCTAssertThrowsError(try VideoDownloadService.validatedDestination(path: path, downloadsDirectory: root))
        }
        XCTAssertEqual(try Data(contentsOf: outside), Data("unrelated".utf8))
    }

    func testUnreadableFileCanBeVerifiedAfterAccessReturnsWithoutModifyingIt() throws {
        let (root, _) = try fixture()
        let file = root.appendingPathComponent("finished.mp4")
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path); try? FileManager.default.removeItem(at: root) }
        try Data("keep".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertThrowsError(try VideoDownloadService.validatedDestination(path: file.path, downloadsDirectory: root))
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(try VideoDownloadService.validatedDestination(path: file.path, downloadsDirectory: root), file)
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
    }

    func testPipeCannotBlockFinalFileValidation() throws {
        let (root, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let fifo = root.appendingPathComponent("output.mp4")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        XCTAssertThrowsError(try VideoDownloadService.validatedDestination(path: fifo.path, downloadsDirectory: root))
    }

    func testCancelledValidationCannotCompleteOrFailReplacement() async throws {
        for oldResultFails in [false, true] {
            let (root, engine) = try fixture()
            defer { try? FileManager.default.removeItem(at: root) }
            let gate = VideoValidationGate()
            let service = VideoDownloadService(prepareEngine: { engine }, prepareFFmpeg: { URL(fileURLWithPath: "/usr/bin/true") },
                downloadsDirectory: root, validateDownload: { path, folder in try await gate.validate(path, folder) })
            start(service, "video")
            try await waitAsync { await gate.count == 1 }
            XCTAssertNotEqual(service.phase, .completed)
            service.cancel()
            start(service, "audio", format: .audioMP3)
            try await waitAsync { await gate.count == 2 }
            await gate.finish(0, fail: oldResultFails)
            try await Task.sleep(for: .milliseconds(20))
            XCTAssertEqual(service.phase, .downloading)
            XCTAssertFalse(service.destinationPath?.hasSuffix(".mp4") ?? false)
            await gate.finish(1, fail: false)
            try await wait { service.phase == .completed }
            XCTAssertTrue(service.destinationPath?.hasSuffix(".mp3") ?? false)
        }
    }

    private func waitAsync(_ condition: () async -> Bool) async throws {
        for _ in 0..<1_000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw NSError(domain: "VideoValidationFixtureTimeout", code: 1)
    }

    private static let engine = #"""
    #!/usr/bin/python3
    import os, sys
    paths = [sys.argv[i+1] for i, a in enumerate(sys.argv[:-1]) if a == '--paths']
    home = next(p for p in paths if not p.startswith('temp:'))
    work = next(p[5:] for p in paths if p.startswith('temp:'))
    mode = sys.argv[-1].rsplit('/', 1)[-1]
    target = os.path.join(home, 'output.mp4')
    if mode in ['video', 'original', 'audio']:
        extension = {'video':'mp4', 'original':'webm', 'audio':'mp3'}[mode]
        target = os.path.join(home, 'Görsel 😀 [fixture].' + extension)
        with open(target, 'w') as f: f.write('finished content')
        print('[download] Destination:' + os.path.join(work, 'unfinished.part'), flush=True)
        print('download:100%|fixture', flush=True)
    elif mode == 'missing': pass
    elif mode == 'empty': open(target, 'w').close()
    elif mode == 'directory': os.mkdir(target)
    elif mode == 'temporary':
        target = os.path.join(work, 'output.mp4')
        with open(target, 'w') as f: f.write('keep')
    elif mode == 'partial':
        target += '.part'
        with open(target, 'w') as f: f.write('keep')
    elif mode == 'relative': target = 'relative.mp4'
    elif mode == 'preliminary':
        with open(target, 'w') as f: f.write('keep')
        print('[download] Destination:' + target, flush=True)
        sys.exit(0)
    sys.stdout.write('destination:' + target)
    sys.stdout.flush()
    """#
}

private actor VideoValidationGate {
    struct Request { let path: String?; let folder: URL; var continuation: CheckedContinuation<URL, Error>? }
    private var requests: [Request] = []
    var count: Int { requests.count }
    func validate(_ path: String?, _ folder: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { requests.append(.init(path: path, folder: folder, continuation: $0)) }
    }
    func finish(_ index: Int, fail: Bool) {
        let request = requests[index]
        requests[index].continuation = nil
        if fail { request.continuation?.resume(throwing: CocoaError(.fileReadNoPermission)) }
        else { request.continuation?.resume(with: Result { try VideoDownloadService.validatedDestination(path: request.path, downloadsDirectory: request.folder) }) }
    }
}
