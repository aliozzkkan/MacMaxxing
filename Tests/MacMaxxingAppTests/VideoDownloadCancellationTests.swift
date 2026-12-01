import AppKit
import Darwin
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class VideoDownloadCancellationTests: LocalizedTestCase {
    @MainActor
    private func fixture() throws -> (root: URL, service: VideoDownloadService) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("video-stop-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let engine = root.appendingPathComponent("fixture.py")
        try Self.engine.write(to: engine, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: engine.path)
        let service = VideoDownloadService(prepareEngine: { engine }, prepareFFmpeg: { URL(fileURLWithPath: "/usr/bin/true") }, downloadsDirectory: root)
        return (root, service)
    }

    @MainActor
    func testCancellationStopsIgnoringParentAndConverterBeforeCleaningAndKeepsUIResponsive() async throws {
        let (root, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let unrelated = root.appendingPathComponent("other-user-file.part")
        try Data("keep".utf8).write(to: unrelated)
        var preferences = LegacyTestDefaults.videoDownloader
        preferences.textOptions[VideoDownloaderWidgetPreferences.formatKey] = VideoDownloaderFormat.audioMP3.rawValue
        service.start(url: URL(string: "https://example.com/converter")!, preferences: preferences)
        try await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("converter.ready").path) }
        let parent = try pid(root, "converter.parent")
        let child = try pid(root, "converter.child")
        defer { _ = kill(parent, SIGKILL); _ = kill(child, SIGKILL) }
        let workspace = try String(contentsOf: root.appendingPathComponent("converter.workspace"), encoding: .utf8)
        service.cancel()
        XCTAssertNotEqual(service.phase, .idle, "Idle must mean the processes have exited")
        let responsive = expectation(description: "Main actor remains responsive while TERM is ignored")
        Task { @MainActor in responsive.fulfill() }
        await fulfillment(of: [responsive], timeout: 0.25)
        try await wait { service.phase == .idle }
        XCTAssertTrue(gone(parent))
        XCTAssertTrue(gone(child))
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace))
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace), "A stopped converter must not recreate its partial files")
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("keep".utf8))
    }

    @MainActor
    func testReplacementWaitsForOldGroupAndOldCompletionCannotResetNewProgress() async throws {
        let (root, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        service.start(url: URL(string: "https://example.com/first")!, preferences: LegacyTestDefaults.videoDownloader)
        try await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("first.ready").path) }
        let oldPID = try pid(root, "first.parent")
        defer { _ = kill(oldPID, SIGKILL) }
        service.start(url: URL(string: "https://example.com/second")!, preferences: LegacyTestDefaults.videoDownloader)
        XCTAssertEqual(service.phase, .preparing)
        try await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("second.ready").path) }
        XCTAssertTrue(gone(oldPID))
        try await wait { service.videoTitle == "second fixture" }
        XCTAssertEqual(service.phase, .downloading)
        XCTAssertEqual(service.progress, 0.5)
        let stopped = await service.cancelAndWait()
        XCTAssertTrue(stopped)
        XCTAssertTrue(gone(try pid(root, "second.parent")))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".MacMaxxing-download-") })
    }

    @MainActor
    func testSuccessfulDownloadConsumesFinalUnterminatedDestinationAndPreservesFinishedFile() async throws {
        let (root, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        service.start(url: URL(string: "https://example.com/completed")!, preferences: LegacyTestDefaults.videoDownloader)
        try await wait { service.phase == .completed }
        let destination = root.appendingPathComponent("finished.mp4")
        XCTAssertEqual(service.destinationPath, destination.path)
        XCTAssertEqual(service.progress, 1)
        service.cancel()
        XCTAssertEqual(service.phase, .idle)
        XCTAssertEqual(try Data(contentsOf: destination), Data("finished content".utf8))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).allSatisfy { !$0.hasPrefix(".MacMaxxing-download-") })
    }

    @MainActor
    func testParentExitStillStopsInheritedConverterAndFailureCleansOnlyWorkspace() async throws {
        let (root, service) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        service.start(url: URL(string: "https://example.com/parent-exit")!, preferences: LegacyTestDefaults.videoDownloader)
        try await wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("parent-exit.ready").path) }
        let child = try pid(root, "parent-exit.child")
        defer { _ = kill(child, SIGKILL) }
        try await wait { service.phase == .failed }
        XCTAssertTrue(gone(child))
        let workspace = try String(contentsOf: root.appendingPathComponent("parent-exit.workspace"), encoding: .utf8)
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace))
    }

    func testOutputReaderKeepsSplitUTF8AndFinalLineAndDropsOversizedUnterminatedNoise() throws {
        let pipe = Pipe()
        let reader = VideoDownloadOutputReader(handle: pipe.fileHandleForReading)
        let title = Data("download:50%|Görsel 😀".utf8)
        try pipe.fileHandleForWriting.write(contentsOf: title.prefix(title.count - 2))
        XCTAssertFalse(reader.drain())
        try pipe.fileHandleForWriting.write(contentsOf: title.suffix(2) + Data("\n".utf8))
        XCTAssertTrue(reader.drain())
        XCTAssertEqual(reader.takeLines(), ["download:50%|Görsel 😀"])
        for _ in 0..<20 {
            try pipe.fileHandleForWriting.write(contentsOf: Data(repeating: 65, count: 4_096))
            _ = reader.drain()
        }
        try pipe.fileHandleForWriting.write(contentsOf: Data("\ndestination:/fixture/finished.mp4".utf8))
        XCTAssertEqual(reader.finish(), ["destination:/fixture/finished.mp4"])
    }

    func testOutputReaderCoalescesNotificationsAndBoundsQueuedLines() throws {
        let pipe = Pipe()
        let reader = VideoDownloadOutputReader(handle: pipe.fileHandleForReading)
        try pipe.fileHandleForWriting.write(contentsOf: Data("first\n".utf8))
        XCTAssertTrue(reader.drain())
        for i in 0..<100 {
            try pipe.fileHandleForWriting.write(contentsOf: Data("line-\(i)\n".utf8))
            XCTAssertFalse(reader.drain(), "Only one notification may be queued until the UI consumes it")
        }
        let lines = reader.finish()
        XCTAssertEqual(lines.count, 64)
        XCTAssertEqual(lines.last, "line-99")
    }

    func testCleanupAccessFailureRetainsWorkspaceAndRetryDoesNotSignalExitedProcessAgain() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("video-cleanup-" + UUID().uuidString)
        let workspace = root.appendingPathComponent("owned-workspace")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try Data("partial".utf8).write(to: workspace.appendingPathComponent("video.part"))
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try process.run()
        let job = VideoDownloadJob(process: process, workspace: workspace)
        process.waitUntilExit()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
        XCTAssertFalse(job.stopAndClean(), "Inaccessible is not the same as an absent workspace")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        XCTAssertEqual(try Data(contentsOf: workspace.appendingPathComponent("video.part")), Data("partial".utf8))
        XCTAssertTrue(job.stopAndClean())
        XCTAssertFalse(FileManager.default.fileExists(atPath: workspace.path))
    }

    @MainActor
    func testWorkspaceCreationFailureShowsActualErrorAndDoesNotDeleteExistingFile() async throws {
        let (root, _) = try fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        let blocker = root.appendingPathComponent("existing-file")
        try Data("preserved".utf8).write(to: blocker)
        let service = VideoDownloadService(prepareEngine: { root.appendingPathComponent("fixture.py") },
            prepareFFmpeg: { URL(fileURLWithPath: "/usr/bin/true") }, downloadsDirectory: blocker)
        service.start(url: URL(string: "https://example.com/first")!, preferences: LegacyTestDefaults.videoDownloader)
        try await wait { service.phase == .failed }
        XCTAssertNotEqual(service.statusMessage, VideoDownloadService.ServiceError.engineInstallationFailed.errorDescription)
        XCTAssertEqual(try Data(contentsOf: blocker), Data("preserved".utf8))
        let cancelled = await service.cancelAndWait()
        XCTAssertTrue(cancelled)
    }

    @MainActor
    private func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "VideoFixtureTimeout", code: 1)
    }

    private func pid(_ root: URL, _ name: String) throws -> pid_t {
        try XCTUnwrap(Int32(String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)))
    }
    private func gone(_ pid: pid_t) -> Bool { kill(pid, 0) == -1 && errno == ESRCH }

    private static let engine = #"""
    #!/usr/bin/python3
    import os, sys, signal, time, subprocess
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    paths = [sys.argv[i+1] for i, arg in enumerate(sys.argv[:-1]) if arg == '--paths']
    home = next(p for p in paths if not p.startswith('temp:'))
    work = next(p[5:] for p in paths if p.startswith('temp:'))
    mode = sys.argv[-1].rsplit('/', 1)[-1]
    def marker(suffix, value):
        with open(os.path.join(home, mode + '.' + suffix), 'w') as f: f.write(str(value))
    marker('parent', os.getpid())
    marker('workspace', work)
    if mode in ['converter', 'parent-exit']:
        code = "import os,sys,time,signal; signal.signal(signal.SIGTERM, signal.SIG_IGN)\nwhile True:\n os.makedirs(sys.argv[1], exist_ok=True)\n open(os.path.join(sys.argv[1], 'audio.m4a.part'), 'w').write('partial')\n time.sleep(0.02)"
        child = subprocess.Popen([sys.executable, '-u', '-c', code, work])
        marker('child', child.pid)
        time.sleep(0.1)
    if mode == 'completed':
        target = os.path.join(home, 'finished.mp4')
        with open(target, 'w') as f: f.write('finished content')
        sys.stdout.write('destination:' + target)
        sys.stdout.flush()
        sys.exit(0)
    print('download:50%|' + mode + ' fixture', flush=True)
    marker('ready', 'yes')
    if mode == 'parent-exit': sys.exit(7)
    while True:
        os.makedirs(work, exist_ok=True)
        with open(os.path.join(work, 'video.f137.mp4.part'), 'w') as f: f.write('partial')
        time.sleep(0.02)
    """#
}
