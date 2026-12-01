import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class VideoDownloadToolIntegrityTests: XCTestCase {
    private var root: URL!
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        root = fileManager.temporaryDirectory.appendingPathComponent("MacMaxxing-tools-" + UUID().uuidString, isDirectory: true)
        try VideoDownloadService.prepareToolsDirectory(root, fileManager: fileManager)
    }

    override func tearDown() {
        try? fileManager.removeItem(at: root)
    }

    private func makeTool(_ contents: String = "#!/bin/sh\nexit 0\n") throws -> URL {
        let tool = root.appendingPathComponent("yt-dlp_macos")
        try Data(contents.utf8).write(to: tool)
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        return tool
    }

    func testArgumentsIgnoreUserConfigAndKeepURLSeparator() {
        let url = URL(string: "https://example.com/video")!
        let arguments = VideoDownloadService.arguments(
            for: url,
            preferences: LegacyTestDefaults.videoDownloader,
            downloadsDirectory: URL(fileURLWithPath: "/tmp/Downloads")
        )
        XCTAssertTrue(arguments.contains("--ignore-config"))
        XCTAssertEqual(Array(arguments.suffix(2)), ["--", url.absoluteString])
    }

    func testToolsDirectoryIsCreatedAndTightenedTo0700() throws {
        try fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        try VideoDownloadService.prepareToolsDirectory(root, fileManager: fileManager)
        let mode = try fileManager.attributesOfItem(atPath: root.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o700)
    }

    func testRecordedToolWithMatchingManifestIsAccepted() throws {
        let tool = try makeTool()
        try VideoDownloadService.recordInstalledTool(at: tool, fileManager: fileManager)
        let manifest = VideoDownloadService.manifestURL(for: tool)
        let mode = try fileManager.attributesOfItem(atPath: manifest.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        XCTAssertTrue(VideoDownloadService.verifiedInstalledTool(at: tool, fileManager: fileManager))
    }

    func testTamperedToolIsRejectedAndDeleted() throws {
        let tool = try makeTool()
        try VideoDownloadService.recordInstalledTool(at: tool, fileManager: fileManager)
        try Data("#!/bin/sh\necho tampered\n".utf8).write(to: tool)
        XCTAssertFalse(VideoDownloadService.verifiedInstalledTool(at: tool, fileManager: fileManager))
        XCTAssertFalse(fileManager.fileExists(atPath: tool.path))
        XCTAssertFalse(fileManager.fileExists(atPath: VideoDownloadService.manifestURL(for: tool).path))
    }

    func testToolWithoutManifestIsRejectedAndDeleted() throws {
        let tool = try makeTool()
        XCTAssertFalse(VideoDownloadService.verifiedInstalledTool(at: tool, fileManager: fileManager))
        XCTAssertFalse(fileManager.fileExists(atPath: tool.path))
    }

    func testSymlinkedToolIsRejected() throws {
        let real = try makeTool()
        let link = root.appendingPathComponent("ffmpeg")
        try fileManager.createSymbolicLink(at: link, withDestinationURL: real)
        try Data("deadbeef".utf8).write(to: VideoDownloadService.manifestURL(for: link))
        XCTAssertFalse(VideoDownloadService.verifiedInstalledTool(at: link, fileManager: fileManager))
    }

    func testHelperResolutionNoLongerReferencesHomebrewPaths() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/MacMaxxingApp/VideoDownloadService.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertFalse(text.contains("/opt/homebrew"))
        XCTAssertFalse(text.contains("/usr/local/bin"))
    }

    func testSignerTableIsEmptyByDefaultAndUnlistedToolsPass() {
        XCTAssertTrue(VideoDownloadService.expectedSignerTeams.isEmpty)
        XCTAssertTrue(VideoDownloadService.verifyCodeSignature(of: URL(fileURLWithPath: "/nonexistent"), toolName: "ffmpeg"))
    }

    func testListedToolMustMatchTheExpectedTeam() {
        XCTAssertEqual(VideoDownloadService.signerRequirement(team: "ABCDE12345"),
                       "anchor apple generic and certificate leaf[subject.OU] = \"ABCDE12345\"")
        XCTAssertNil(VideoDownloadService.signerRequirement(team: "A\" or true"))
        // /bin/ls is Apple-signed (no Developer ID team), so a team requirement must reject it.
        XCTAssertFalse(VideoDownloadService.verifyCodeSignature(
            of: URL(fileURLWithPath: "/bin/ls"), toolName: "ffmpeg", teams: ["ffmpeg": "ABCDE12345"]))
        XCTAssertFalse(VideoDownloadService.verifyCodeSignature(
            of: URL(fileURLWithPath: "/nonexistent"), toolName: "ffmpeg", teams: ["ffmpeg": "ABCDE12345"]))
    }
}
