import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class VideoDownloadServiceTests: LocalizedTestCase {
    func testVideoDownloaderURLParserAcceptsOnlyWebLinks() {
        XCTAssertEqual(
            VideoDownloaderURLParser.parse("  https://example.com/watch?v=123\n")?.absoluteString,
            "https://example.com/watch?v=123"
        )
        XCTAssertEqual(
            VideoDownloaderURLParser.parse("http://example.com/video")?.absoluteString,
            "http://example.com/video"
        )
        XCTAssertNil(VideoDownloaderURLParser.parse("file:///tmp/video.mp4"))
        XCTAssertNil(VideoDownloaderURLParser.parse("example.com/video"))
        XCTAssertNil(VideoDownloaderURLParser.parse("https://"))
    }

    func testRemovesOnlyStaleOwnWorkspaces() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mm-ws-" + UUID().uuidString, isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let stale = root.appendingPathComponent(".MacMaxxing-download-old", isDirectory: true)
        let fresh = root.appendingPathComponent(".MacMaxxing-download-fresh", isDirectory: true)
        let kept = root.appendingPathComponent(".MacMaxxing-download-kept", isDirectory: true)
        let other = root.appendingPathComponent("Unrelated", isDirectory: true)
        for url in [stale, fresh, kept, other] { try manager.createDirectory(at: url, withIntermediateDirectories: true) }
        let old = Date().addingTimeInterval(-7200)
        for url in [stale, kept, other] { try manager.setAttributes([.modificationDate: old], ofItemAtPath: url.path) }

        VideoDownloadService.removeStaleWorkspaces(in: root, keeping: kept)

        XCTAssertFalse(manager.fileExists(atPath: stale.path))
        XCTAssertTrue(manager.fileExists(atPath: fresh.path))
        XCTAssertTrue(manager.fileExists(atPath: kept.path))
        XCTAssertTrue(manager.fileExists(atPath: other.path))
    }

    func testParsesProgressOutput() throws {
        let update = try XCTUnwrap(
            VideoDownloadService.parseProgressLine("download: 42.5%|Örnek Video")
        )
        XCTAssertEqual(update.progress, 0.425, accuracy: 0.0001)
        XCTAssertEqual(update.title, "Örnek Video")
        XCTAssertNil(VideoDownloadService.parseProgressLine("[download] bekleniyor"))
        for value in ["nan", "inf", "-inf", "1e400", "N/A"] {
            XCTAssertNil(VideoDownloadService.parseProgressLine("download:\(value)%|Invalid"))
        }
    }

    func testArgumentsUseCompatibleFormatAndRequestedHeight() {
        var preferences = LegacyTestDefaults.videoDownloader
        preferences.integerOptions[VideoDownloaderWidgetPreferences.maximumHeightKey] = 720
        let arguments = VideoDownloadService.arguments(
            for: URL(string: "https://example.com/watch/123")!,
            preferences: preferences,
            downloadsDirectory: URL(fileURLWithPath: "/tmp/Downloads"),
            ffmpegExecutable: URL(fileURLWithPath: "/tmp/Tools/ffmpeg")
        )

        XCTAssertTrue(arguments.contains(
            "bestvideo[vcodec^=avc1][height<=720]+bestaudio[acodec^=mp4a]/best[ext=mp4][height<=720]/bestvideo[height<=720]+bestaudio/best[height<=720]/best"
        ))
        XCTAssertEqual(arguments.suffix(2), ["--", "https://example.com/watch/123"])
        XCTAssertTrue(arguments.contains("--no-playlist"))
        XCTAssertFalse(arguments.contains("--no-part"))
        XCTAssertTrue(arguments.contains("--progress"))
        XCTAssertTrue(arguments.contains("--merge-output-format"))
        XCTAssertTrue(arguments.contains("--ffmpeg-location"))
        XCTAssertTrue(arguments.contains("/tmp/Tools/ffmpeg"))
        XCTAssertTrue(arguments.contains("after_move:destination:%(filepath)s"))
    }

    func testFriendlyErrorsExplainCommonUnsupportedCases() {
        XCTAssertTrue(VideoDownloadService.friendlyError(from: "ERROR: This video is DRM protected").contains("DRM"))
        XCTAssertTrue(VideoDownloadService.friendlyError(from: "ERROR: Unsupported URL").contains("desteklenmiyor"))
        XCTAssertTrue(
            VideoDownloadService.friendlyError(from: "ERROR: Requested format is not available")
                .contains("kalite")
        )
    }

    func testOriginalVideoArgumentsMergeSeparateVideoAndAudioStreams() {
        var preferences = LegacyTestDefaults.videoDownloader
        preferences.textOptions[VideoDownloaderWidgetPreferences.formatKey] = VideoDownloaderFormat.original.rawValue
        let arguments = VideoDownloadService.arguments(
            for: URL(string: "https://example.com/video")!,
            preferences: preferences,
            downloadsDirectory: URL(fileURLWithPath: "/tmp/Downloads"),
            ffmpegExecutable: URL(fileURLWithPath: "/tmp/Tools/ffmpeg")
        )

        XCTAssertTrue(arguments.contains("bestvideo[height<=1080]+bestaudio/best[height<=1080]/best"))
        XCTAssertTrue(arguments.contains("--ffmpeg-location"))
        XCTAssertFalse(arguments.contains("--merge-output-format"))
    }

    func testMP3ArgumentsExtractOnlyAudioWithVerifiedConverterPath() {
        var preferences = LegacyTestDefaults.videoDownloader
        preferences.textOptions[VideoDownloaderWidgetPreferences.formatKey] = VideoDownloaderFormat.audioMP3.rawValue
        let arguments = VideoDownloadService.arguments(
            for: URL(string: "https://example.com/video")!,
            preferences: preferences,
            downloadsDirectory: URL(fileURLWithPath: "/tmp/Downloads"),
            ffmpegExecutable: URL(fileURLWithPath: "/tmp/Tools/ffmpeg")
        )

        XCTAssertTrue(arguments.contains("bestaudio/best"))
        XCTAssertTrue(arguments.contains("--extract-audio"))
        XCTAssertTrue(arguments.contains("mp3"))
        XCTAssertTrue(arguments.contains("/tmp/Tools/ffmpeg"))
    }

}
