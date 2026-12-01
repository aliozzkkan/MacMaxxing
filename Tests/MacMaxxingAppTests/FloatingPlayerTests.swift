import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class FloatingPlayerTests: LocalizedTestCase {
    private func defaults() throws -> UserDefaults {
        let name = "MacMaxxingAppTests.FloatingPlayer.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func artworkData() -> Data {
        let image = NSImage(size: NSSize(width: 240, height: 240), flipped: false) { rect in
            NSGradient(colors: [
                NSColor(red: 0.95, green: 0.30, blue: 0.42, alpha: 1),
                NSColor(red: 0.30, green: 0.18, blue: 0.62, alpha: 1)
            ])?.draw(in: rect, angle: 55)
            return true
        }
        return NSBitmapImageRep(data: image.tiffRepresentation ?? Data())?
            .representation(using: .png, properties: [:]) ?? Data()
    }

    private func snapshot(queue: Bool = true) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: .playing,
            title: "Blinding Lights",
            artist: "The Weeknd",
            appName: "Music",
            artworkData: artworkData(),
            elapsedTime: 84,
            duration: 200,
            queueItems: queue ? [
                NowPlayingQueueItem(id: "1", title: "Save Your Tears", artist: "The Weeknd", duration: 215),
                NowPlayingQueueItem(id: "2", title: "In Your Eyes", artist: "The Weeknd", duration: 237),
                NowPlayingQueueItem(id: "3", title: "Take My Breath", artist: "The Weeknd", duration: 339)
            ] : []
        )
    }

    // MARK: Boyut ve kalıcılık

    func testSizeCyclesThroughAllThreeSizesAndGrows() {
        XCTAssertEqual(FloatingPlayerSize.mini.next, .player)
        XCTAssertEqual(FloatingPlayerSize.player.next, .wide)
        XCTAssertEqual(FloatingPlayerSize.wide.next, .mini)
        let areas = FloatingPlayerSize.allCases.map { $0.contentSize.width * $0.contentSize.height }
        XCTAssertEqual(areas, areas.sorted())
        XCTAssertTrue(FloatingPlayerSize.wide.showsQueue)
        XCTAssertFalse(FloatingPlayerSize.player.showsQueue)
        XCTAssertFalse(FloatingPlayerSize.mini.showsTrackText)
    }

    func testSizeAndOriginRoundTripAndDefaults() throws {
        let store = FloatingPlayerStateStore(defaults: try defaults())
        XCTAssertEqual(store.size, .player)
        XCTAssertNil(store.origin)
        store.size = .wide
        store.origin = CGPoint(x: 120.5, y: 300)
        let reloaded = FloatingPlayerStateStore(defaults: store.defaults)
        XCTAssertEqual(reloaded.size, .wide)
        XCTAssertEqual(reloaded.origin, CGPoint(x: 120.5, y: 300))
        store.defaults.set("bozuk", forKey: FloatingPlayerStateStore.sizeKey)
        XCTAssertEqual(FloatingPlayerStateStore(defaults: store.defaults).size, .player)
    }

    func testPlacementRestoresClampsAndFallsBack() {
        let screen = CGRect(x: 0, y: 0, width: 1_000, height: 700)
        let size = FloatingPlayerSize.player.contentSize
        let restored = FloatingPlayerPlacement.frame(size: size, savedOrigin: CGPoint(x: 100, y: 200), visibleFrames: [screen])
        XCTAssertEqual(restored.origin, CGPoint(x: 100, y: 200))
        let pulledBack = FloatingPlayerPlacement.frame(size: size, savedOrigin: CGPoint(x: 900, y: 650), visibleFrames: [screen])
        XCTAssertTrue(screen.contains(pulledBack))
        let offscreen = FloatingPlayerPlacement.frame(size: size, savedOrigin: CGPoint(x: 9_000, y: 9_000), visibleFrames: [screen])
        XCTAssertEqual(offscreen.maxX, screen.maxX - FloatingPlayerPlacement.screenMargin)
        XCTAssertEqual(offscreen.minY, screen.minY + FloatingPlayerPlacement.screenMargin)
    }

    func testResizeKeepsTopLeftAnchored() {
        let screen = CGRect(x: 0, y: 0, width: 1_000, height: 700)
        let current = CGRect(x: 100, y: 400, width: 320, height: 152)
        let wide = FloatingPlayerPlacement.resized(from: current, to: FloatingPlayerSize.wide.contentSize, visibleFrames: [screen])
        XCTAssertEqual(wide.minX, 100)
        XCTAssertEqual(wide.maxY, current.maxY)
    }

    func testHiddenWhenNothingHasPlayed() {
        XCTAssertFalse(NowPlayingSurfaceVisibility.hasTrack(nil))
        XCTAssertFalse(NowPlayingSurfaceVisibility.hasTrack(NowPlayingSnapshot(state: .unavailable, title: nil, artist: nil, appName: nil)))
        XCTAssertFalse(NowPlayingSurfaceVisibility.hasTrack(NowPlayingSnapshot(state: .playing, title: "  ", artist: nil, appName: nil)))
        XCTAssertTrue(NowPlayingSurfaceVisibility.hasTrack(snapshot()))
        XCTAssertTrue(NowPlayingSurfaceVisibility.hasTrack(NowPlayingSnapshot(state: .paused, title: "x", artist: nil, appName: nil)))
    }

    func testPreferencesDefaultOffAndUpdating() {
        XCTAssertFalse(NotchExtrasPreferences.default.floatingPlayerEnabled)
        XCTAssertFalse(NotchExtrasPreferences.default.lockScreenPlayerEnabled)
        let updated = NotchExtrasPreferences.default.updating(floatingPlayerEnabled: true)
        XCTAssertTrue(updated.floatingPlayerEnabled)
        XCTAssertFalse(updated.lockScreenPlayerEnabled)
        XCTAssertEqual(updated.updating(floatingPlayerEnabled: false), .default)
    }

    // MARK: Render

    @MainActor
    func testEachSizeRendersAtRealSizeWithoutClipping() throws {
        let directory = ProcessInfo.processInfo.environment["MACMAXXING_PLAYER_PREVIEW_DIR"]
        for size in FloatingPlayerSize.allCases {
            let model = NowPlayingSurfaceModel(size: size, snapshot: snapshot())
            let bitmap = try renderTestBitmap(
                AnyView(NowPlayingGlassPlayerView(model: model, size: size, onSelectSize: { _ in })),
                size: NSSize(width: size.contentSize.width, height: size.contentSize.height),
                appearance: NSAppearance(named: .darkAqua),
                settleSeconds: 0.3
            )
            XCTAssertEqual(bitmap.pixelsWide, Int(size.contentSize.width * 2))
            XCTAssertEqual(bitmap.pixelsHigh, Int(size.contentSize.height * 2))
            // Köşe şeffaf, merkez dolu: şekil pencereyle birebir.
            let corner = try XCTUnwrap(bitmap.colorAt(x: 1, y: 1))
            XCTAssertEqual(corner.alphaComponent, 0, accuracy: 0.01, "\(size)")
            if let directory, let png = bitmap.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
                try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("floating-\(size.rawValue).png"))
            }
        }
    }
}
