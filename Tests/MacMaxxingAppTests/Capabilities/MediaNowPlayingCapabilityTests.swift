import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// Hands out readings in order and records the transport calls.
@MainActor
private final class FakeMediaService: MediaNowPlayingServing {
    var reading: NowPlayingSnapshot?
    private(set) var readCount = 0
    private(set) var calls: [String] = []

    func read() async -> NowPlayingSnapshot? { readCount += 1; return reading }
    func togglePlayPause() { calls.append("toggle") }
    func next() { calls.append("next") }
    func previous() { calls.append("previous") }
    func skip(seconds: Double) { calls.append("skip \(seconds)") }
    func seek(to position: Double) { calls.append("seek \(position)") }
    func open(_ url: URL) { calls.append("open \(url.absoluteString)") }
}

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { current } }
    func advance(_ seconds: TimeInterval) { lock.withLock { current = current.addingTimeInterval(seconds) } }
}

@MainActor
final class MediaNowPlayingCapabilityTests: XCTestCase {
    private let packageID = WidgetPackageID(rawValue: "app.macmaxxing.media")

    private func track(
        _ title: String, state: NowPlayingState = .playing, elapsed: Double = 30, duration: Double = 200, artwork: Data? = nil
    ) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: state, title: title, artist: "Sanatçı", appName: "Müzik", albumTitle: "Albüm", artworkData: artwork,
            elapsedTime: elapsed, duration: duration, sourceURL: URL(string: "https://example.com/watch"),
            queueItems: [NowPlayingQueueItem(id: "q1", title: "Sıradaki", artist: "Sanatçı")]
        )
    }

    private func tiff(_ color: NSColor) throws -> Data {
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
        return try XCTUnwrap(image.tiffRepresentation)
    }

    private func makeCapability(
        _ service: FakeMediaService, clock: TestClock = TestClock(), interval: Duration = .milliseconds(10)
    ) -> (MediaNowPlayingCapability, WidgetContentStore) {
        let content = WidgetContentStore()
        let capability = MediaNowPlayingCapability(service: service, content: content, pollInterval: interval, clock: { clock.now })
        return (capability, content)
    }

    private func bind(_ registry: WidgetCapabilityRegistry) async throws -> WidgetInstanceID {
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let name = MediaNowPlayingCapability.name
        await registry.bind(
            instance,
            declared: [WidgetCapabilityRequirement(name: name, version: 1)],
            grant: WidgetPackageGrant(packageID: packageID, version: "2.0.0", capabilities: [name], networkHosts: [], grantedAt: Date())
        )
        try await registry.acquire(name, for: instance)
        return instance
    }

    func testRemovingMediaWidgetKeepsPersistentPlayerFed() async throws {
        let service = FakeMediaService()
        service.reading = track("Şarkı")
        let (capability, _) = makeCapability(service)
        var fed = 0
        capability.onReading = { _ in fed += 1 }
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let name = MediaNowPlayingCapability.name
        let instance = try await bind(registry)
        try await registry.acquire(name, forHostFeature: FamilyTwoCapabilities.persistentPlayerFeature)

        await registry.unbind(instance)  // the last Media widget was removed
        let before = fed
        try await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertTrue(capability.isPolling, "the persistent player still needs readings")
        XCTAssertGreaterThan(fed, before, "the host keeps receiving readings")
        await registry.release(name, forHostFeature: FamilyTwoCapabilities.persistentPlayerFeature)
        XCTAssertFalse(capability.isPolling)
    }

    func testSnapshotCarriesRateAndTimestampForHostProgress() async throws {
        let service = FakeMediaService()
        let clock = TestClock()
        let (capability, _) = makeCapability(service, clock: clock)

        capability.ingest(track("Şarkı", state: .playing, elapsed: 42, duration: 180))
        let playing = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(playing["state"], .string("playing"))
        XCTAssertEqual(playing["rate"], .number(1))
        XCTAssertEqual(playing["elapsed"], .number(42))
        XCTAssertEqual(playing["duration"], .number(180))
        XCTAssertEqual(playing["at"], .number(clock.now.timeIntervalSince1970))
        XCTAssertEqual(playing["title"], .string("Şarkı"))
        XCTAssertEqual(playing["album"], .string("Albüm"))
        XCTAssertEqual(playing["sourceURL"], .string("https://example.com/watch"))
        XCTAssertEqual(playing["queue"], .array([.object(["title": .string("Sıradaki"), "artist": .string("Sanatçı")])]))

        clock.advance(10)
        capability.ingest(track("Şarkı", state: .paused, elapsed: 52, duration: 180))
        let paused = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(paused["state"], .string("paused"))
        XCTAssertEqual(paused["rate"], .number(0))
        XCTAssertEqual(paused["at"], .number(clock.now.timeIntervalSince1970))

        capability.ingest(nil)
        let idle = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(idle["state"], .string("idle"))
    }

    func testArtworkIsHandleAndRevokedOnTrackChange() async throws {
        let service = FakeMediaService()
        let (capability, content) = makeCapability(service)

        capability.ingest(track("Bir", artwork: try tiff(.red)))
        let first = try await capability.invoke(method: "snapshot", arguments: .null)
        let firstHandle = try XCTUnwrap(first["artwork"]?.stringValue)
        XCTAssertTrue(firstHandle.hasPrefix("h_"), "artwork is a handle, never bytes")
        XCTAssertNotNil(content.image(for: firstHandle))
        let again = try await capability.invoke(method: "snapshot", arguments: .null)
        XCTAssertEqual(again["artwork"]?.stringValue, firstHandle, "one handle per track")

        capability.ingest(track("İki", artwork: try tiff(.blue)))
        let second = try await capability.invoke(method: "snapshot", arguments: .null)
        let secondHandle = try XCTUnwrap(second["artwork"]?.stringValue)
        XCTAssertNotEqual(secondHandle, firstHandle)
        XCTAssertNil(content.image(for: firstHandle), "the old artwork was revoked")
        XCTAssertNotNil(content.image(for: secondHandle))
    }

    func testTransportFromTimerIsRejected() async throws {
        let service = FakeMediaService()
        let (capability, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let instance = try await bind(registry)
        let name = MediaNowPlayingCapability.name

        for (method, arguments) in [
            ("playPause", JSONValue.null), ("next", .null), ("previous", .null),
            ("skip", .object(["seconds": .number(15)])), ("seek", .object(["position": .number(10)])), ("openSource", .null)
        ] {
            let gated = await registry.requiresUserAction(name, method: method)
            XCTAssertTrue(gated, method)
            do {
                _ = try await registry.invoke(name, method: method, arguments: arguments, from: instance)
                XCTFail("\(method) must not run from a timer")
            } catch {
                XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction, method)
            }
        }
        XCTAssertTrue(service.calls.isEmpty)

        capability.ingest(track("Şarkı"))
        _ = try await registry.invoke(name, method: "playPause", arguments: .null, from: instance, userInitiated: true)
        _ = try await registry.invoke(name, method: "skip", arguments: .object(["seconds": .number(-15)]), from: instance, userInitiated: true)
        _ = try await registry.invoke(name, method: "seek", arguments: .object(["position": .number(90)]), from: instance, userInitiated: true)
        _ = try await registry.invoke(name, method: "openSource", arguments: .null, from: instance, userInitiated: true)
        XCTAssertEqual(service.calls, ["toggle", "skip -15.0", "seek 90.0", "open https://example.com/watch"])
    }

    func testSkipAndSeekValidateTheirArguments() async throws {
        let (capability, _) = makeCapability(FakeMediaService())
        for (method, arguments) in [
            ("skip", JSONValue.object(["seconds": .number(30)])), ("skip", .object([:])),
            ("seek", .object(["position": .number(-1)])), ("seek", .object(["position": .string("1")]))
        ] {
            do {
                _ = try await capability.invoke(method: method, arguments: arguments)
                XCTFail("\(method) \(arguments) must be rejected")
            } catch {
                XCTAssertTrue(error is MediaNowPlayingCapabilityError)
            }
        }
    }

    func testChangedEventFiresOnTrackAndStateButNotOnProgress() async throws {
        let service = FakeMediaService()
        let clock = TestClock()
        let (capability, _) = makeCapability(service, clock: clock)
        let sink = RecordingSink()
        capability.attach(events: sink)

        capability.ingest(track("Bir", elapsed: 10))
        let afterFirst = sink.count
        XCTAssertGreaterThan(afterFirst, 0)

        clock.advance(5)
        capability.ingest(track("Bir", elapsed: 15))  // as expected for a playing track
        XCTAssertEqual(sink.count, afterFirst, "progress alone is not an event")

        clock.advance(1)
        capability.ingest(track("Bir", elapsed: 120))  // a seek
        XCTAssertEqual(sink.count, afterFirst + 1)

        capability.ingest(track("İki", elapsed: 0))
        XCTAssertEqual(sink.count, afterFirst + 2)
        capability.ingest(track("İki", state: .paused, elapsed: 1))
        XCTAssertEqual(sink.count, afterFirst + 3)
    }

    func testMediaTileAtEightByFourMigratesAtEightByFour() throws {
        let builtIn = DashboardWidgetID.legacy("nowPlaying")
        let package = DashboardWidgetID.package(packageID)
        let pageID = UUID()
        let canvas = WidgetCanvasSize(columns: 16, rows: 4)
        let placement = AppWidgetPlacement(column: 4, row: 0)
        let page = DashboardPage(
            id: pageID, name: "Ana Sayfa", nameKind: .home,
            visibleWidgets: [builtIn], widgetSizes: [builtIn: .eightByFour], widgetPlacements: [builtIn: placement],
            canvasSize: canvas
        )
        let settings = AppSettings(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: page.visibleWidgets, widgetSizes: page.widgetSizes, widgetPlacements: page.widgetPlacements,
            canvasSize: canvas, dashboardPages: [page], activeDashboardPageID: pageID
        )
        let entries = PackageMigrationTable.entries.filter { $0.legacyRawValue == "nowPlaying" }

        let migrated = settings.migratingBuiltIns(entries, log: { _ in })

        let migratedPage = try XCTUnwrap(migrated.dashboardPages.first)
        XCTAssertEqual(migratedPage.visibleWidgets, [package])
        XCTAssertEqual(migratedPage.widgetSizes[package], .eightByFour)
        XCTAssertEqual(migratedPage.widgetPlacements[package], placement)
        // What the app does next: sanitize with the installed package's presentation.
        let presentation = try PackageTestSupport.envelope("app.macmaxxing.media").manifest.presentation
        XCTAssertEqual(Set(presentation.allowedSizes), Set(WidgetCatalog.allWidgetSizes + [.eightByFour]), "8x4 included")
        let sanitized = AppSettings.sanitized(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: migrated.visibleWidgets, widgetSizes: migrated.widgetSizes,
            widgetPlacements: migrated.widgetPlacements, canvasSize: canvas,
            dashboardPages: migrated.dashboardPages, activeDashboardPageID: pageID,
            packages: [packageID: presentation]
        )
        XCTAssertEqual(sanitized.widgetSizes[package], .eightByFour)
        XCTAssertEqual(sanitized.widgetPlacements[package], placement)
    }
}

/// Counts capability events.
private final class RecordingSink: WidgetCapabilityEventSink, @unchecked Sendable {
    private let lock = NSLock()
    private var events = 0
    var count: Int { lock.withLock { events } }
    func emit(_ capability: String, event: String, payload: JSONValue) {
        lock.withLock { events += 1 }
    }
}
