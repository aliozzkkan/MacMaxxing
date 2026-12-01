import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
private final class FakeDownloader: VideoDownloading {
    var status = VideoDownloadStatus(state: .idle)
    private(set) var starts: [(url: URL, format: VideoDownloaderFormat, height: Int)] = []
    private(set) var cancelCount = 0

    func start(url: URL, format: VideoDownloaderFormat, maximumHeight: Int) {
        starts.append((url, format, maximumHeight))
        status = VideoDownloadStatus(state: .preparing, progress: 0)
    }

    func cancelDownload() {
        cancelCount += 1
        status = VideoDownloadStatus(state: .idle)
    }

    func reveal() {}
}

private final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [JSONValue] = []
    var count: Int { lock.withLock { items.count } }
    func add(_ value: JSONValue) { lock.withLock { items.append(value) } }
}

@MainActor
final class VideoDownloadCapabilityTests: LocalizedTestCase {
    private static let packageID = WidgetPackageID(rawValue: "app.macmaxxing.video-downloader")
    private let capName = VideoDownloadCapability.name

    private func instance() -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(uuidString: "00000000-0000-0000-0000-0000000000D1")!, widget: .package(Self.packageID))
    }

    private func setUpRegistry(
        _ downloader: FakeDownloader,
        clipboard: URL? = nil
    ) async throws -> (WidgetCapabilityRegistry, WidgetInstanceID, VideoDownloadCapability) {
        let capability = VideoDownloadCapability(downloader: downloader, content: WidgetContentStore(), clipboard: { clipboard })
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let id = instance()
        let grant = WidgetPackageGrant(packageID: Self.packageID, version: "2.0.0", capabilities: [capName], networkHosts: [], grantedAt: Date())
        await registry.bind(id, declared: [WidgetCapabilityRequirement(name: capName, version: 1)], grant: grant)
        try await registry.acquire(capName, for: id)
        return (registry, id, capability)
    }

    func testStartRejectsNonHTTPURL() async throws {
        let downloader = FakeDownloader()
        let (registry, id, _) = try await setUpRegistry(downloader)
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "not a url", ""] {
            do {
                _ = try await registry.invoke(capName, method: "start", arguments: .object(["url": .string(bad)]), from: id, userInitiated: true)
                XCTFail("\(bad) must be rejected")
            } catch {
                XCTAssertEqual(error as? VideoDownloadCapability.CapabilityError, .invalidURL)
            }
        }
        XCTAssertTrue(downloader.starts.isEmpty)

        let status = try await registry.invoke(
            capName, method: "start",
            arguments: .object(["url": .string("https://example.com/v"), "format": .string("best"), "maxHeight": .number(720)]),
            from: id, userInitiated: true
        )
        XCTAssertEqual(status["state"], .string("preparing"))
        XCTAssertEqual(downloader.starts.first?.format, .original)
        XCTAssertEqual(downloader.starts.first?.height, 720)
    }

    func testStartFromTimerIsRejected() async throws {
        let downloader = FakeDownloader()
        let (registry, id, _) = try await setUpRegistry(downloader, clipboard: URL(string: "https://example.com/v"))
        for method in ["start", "startFromClipboard", "reveal", "cancel"] {
            do {
                _ = try await registry.invoke(capName, method: method, arguments: .object(["url": .string("https://example.com/v")]), from: id)
                XCTFail("\(method) must need a user action")
            } catch let error as WidgetCapabilityError {
                XCTAssertEqual(error, .requiresUserAction)
            }
        }
        XCTAssertTrue(downloader.starts.isEmpty)
        _ = try await registry.invoke(capName, method: "startFromClipboard", arguments: .object([:]), from: id, userInitiated: true)
        XCTAssertEqual(downloader.starts.count, 1)
    }

    func testProgressEventsAreCoalesced() async throws {
        let downloader = FakeDownloader()
        let (registry, _, capability) = try await setUpRegistry(downloader)
        let log = EventLog()
        registry.setEventHandler { _, _, event, payload in
            if event == "progress" { log.add(payload) }
        }
        downloader.status = VideoDownloadStatus(state: .downloading, progress: 0.5, title: "t")
        for _ in 0..<60 { capability.notifyChanged() }
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertGreaterThan(log.count, 0)
        XCTAssertLessThanOrEqual(log.count, 4, "60 reports collapse to a few deliveries")
    }

    func testDownloadContinuesWhileDashboardHidden() async throws {
        let downloader = FakeDownloader()
        let (registry, id, _) = try await setUpRegistry(downloader)
        _ = try await registry.invoke(capName, method: "start", arguments: .object(["url": .string("https://example.com/v")]), from: id, userInitiated: true)
        downloader.status = VideoDownloadStatus(state: .downloading, progress: 0.4)
        await registry.setActive(false)
        XCTAssertEqual(downloader.cancelCount, 0)
        let status = try await registry.invoke(capName, method: "status", arguments: .null, from: id)
        XCTAssertEqual(status["state"], .string("downloading"))
        XCTAssertEqual(status["progress"], .number(40))
    }

    func testFinishedStatusCarriesFileHandleNotPath() async throws {
        let downloader = FakeDownloader()
        let (registry, id, _) = try await setUpRegistry(downloader)
        downloader.status = VideoDownloadStatus(state: .finished, progress: 1, file: URL(fileURLWithPath: "/Users/x/Downloads/v.mp4"))
        let status = try await registry.invoke(capName, method: "status", arguments: .null, from: id)
        let handle = try XCTUnwrap(status["lastFile"]?.stringValue)
        XCTAssertTrue(handle.hasPrefix("h_"))
        XCTAssertFalse(String(describing: status).contains("/Users/x"))
    }

    func testVideoPreferencesMigrate() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "videoDownloader"))
        let preference = WidgetPreferences(
            maximumRows: 9,
            integerOptions: [VideoDownloaderWidgetPreferences.maximumHeightKey: 1440],
            textOptions: [VideoDownloaderWidgetPreferences.formatKey: VideoDownloaderFormat.audioMP3.rawValue]
        )
        let settings = entry.packageSettings(from: preference)
        XCTAssertEqual(settings["videoFormat"], .string("audioMP3"))
        XCTAssertEqual(settings["maximumVideoHeight"], .number(1440))
        XCTAssertEqual(settings["maximumRows"], .number(9))
    }
}
