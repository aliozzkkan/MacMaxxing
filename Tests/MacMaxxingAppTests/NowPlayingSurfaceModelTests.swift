import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Durum geçişleri ve saf mantık: görünürlük kuralı, çalma konumu, iyimser beğeni, kapak çözümü,
/// boyut/konum kalıcılığı ve pencere yerleşimi uç durumları.
@MainActor
final class NowPlayingSurfaceModelTests: LocalizedTestCase {
    private func snap(
        _ state: NowPlayingState = .playing,
        title: String? = "Parça",
        elapsed: TimeInterval? = 10,
        duration: TimeInterval? = 100,
        favorite: Bool? = nil,
        artwork: Data? = nil
    ) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: state, title: title, artist: "Sanatçı", appName: "Music", artworkData: artwork,
            elapsedTime: elapsed, duration: duration, isFavorite: favorite
        )
    }

    private func png(_ color: NSColor) -> Data {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        }
        return NSBitmapImageRep(data: image.tiffRepresentation ?? Data())?
            .representation(using: .png, properties: [:]) ?? Data()
    }

    // MARK: Görünürlük

    func testVisibilityNeedsATitledTrackThatIsNotUnavailable() {
        XCTAssertFalse(NowPlayingSurfaceVisibility.hasTrack(nil))
        XCTAssertFalse(NowPlayingSurfaceVisibility.hasTrack(snap(.unavailable)))
        XCTAssertFalse(NowPlayingSurfaceVisibility.hasTrack(snap(.playing, title: nil)))
        XCTAssertFalse(NowPlayingSurfaceVisibility.hasTrack(snap(.paused, title: "  \n ")))
        XCTAssertTrue(NowPlayingSurfaceVisibility.hasTrack(snap(.playing)))
        XCTAssertTrue(NowPlayingSurfaceVisibility.hasTrack(snap(.paused)))
        XCTAssertTrue(NowPlayingSurfaceVisibility.hasTrack(snap(.unknown)))
    }

    // MARK: Boyutlar

    func testSizeMetadataIsConsistent() {
        XCTAssertEqual(FloatingPlayerSize.allCases, [.mini, .player, .wide])
        XCTAssertFalse(FloatingPlayerSize.mini.showsTrackText)
        XCTAssertTrue(FloatingPlayerSize.player.showsTrackText)
        XCTAssertFalse(FloatingPlayerSize.player.showsQueue)
        XCTAssertTrue(FloatingPlayerSize.wide.showsQueue)
        let areas = FloatingPlayerSize.allCases.map { $0.contentSize.width * $0.contentSize.height }
        XCTAssertEqual(areas, areas.sorted(), "boyutlar küçükten büyüğe sıralı")
        XCTAssertEqual(Set(FloatingPlayerSize.allCases.map(\.title)).count, 3)
        for size in FloatingPlayerSize.allCases {
            XCTAssertEqual(size.next.next.next, size)
        }
    }

    // MARK: Çalma konumu

    func testElapsedAdvancesOnlyWhilePlayingAndClampsToDuration() {
        let playing = NowPlayingSurfaceModel(snapshot: snap(.playing, elapsed: 10, duration: 100))
        let base = playing.snapshotReceivedAt
        XCTAssertEqual(try XCTUnwrap(playing.elapsed(at: base.addingTimeInterval(5))), 15, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(playing.elapsed(at: base.addingTimeInterval(500))), 100, accuracy: 0.001, "süreyi aşmaz")
        XCTAssertEqual(try XCTUnwrap(playing.elapsed(at: base.addingTimeInterval(-30))), 10, accuracy: 0.001, "geriye gitmez")

        let paused = NowPlayingSurfaceModel(snapshot: snap(.paused, elapsed: 42))
        XCTAssertEqual(try XCTUnwrap(paused.elapsed(at: paused.snapshotReceivedAt.addingTimeInterval(60))), 42, accuracy: 0.001)

        XCTAssertNil(NowPlayingSurfaceModel(snapshot: snap(.playing, elapsed: nil)).elapsed(at: Date()))
        XCTAssertNil(NowPlayingSurfaceModel(snapshot: nil).elapsed(at: Date()))

        let noDuration = NowPlayingSurfaceModel(snapshot: snap(.playing, elapsed: 5, duration: nil))
        XCTAssertEqual(try XCTUnwrap(noDuration.elapsed(at: noDuration.snapshotReceivedAt.addingTimeInterval(10))), 15, accuracy: 0.001)
        let zeroDuration = NowPlayingSurfaceModel(snapshot: snap(.playing, elapsed: 5, duration: 0))
        XCTAssertEqual(try XCTUnwrap(zeroDuration.elapsed(at: zeroDuration.snapshotReceivedAt.addingTimeInterval(10))), 15, accuracy: 0.001, "süre 0 ise kırpılmaz")
    }

    // MARK: Güncelleme

    func testUpdateWithIdenticalSnapshotKeepsReceiveTimeAndArtwork() throws {
        let data = png(.red)
        let first = snap(artwork: data)
        let model = NowPlayingSurfaceModel(snapshot: first)
        let received = model.snapshotReceivedAt
        let artwork = try XCTUnwrap(model.artwork)
        model.update(first)
        XCTAssertEqual(model.snapshotReceivedAt, received)
        XCTAssertTrue(model.artwork === artwork, "aynı veri yeniden çözülmez")
    }

    func testArtworkFollowsDataAndClearsWhenSnapshotLosesIt() throws {
        let model = NowPlayingSurfaceModel(snapshot: snap(artwork: png(.red)))
        let red = try XCTUnwrap(model.artwork)
        model.update(snap(artwork: png(.blue)))
        XCTAssertFalse(model.artwork === red)
        model.update(snap(artwork: nil))
        XCTAssertNil(model.artwork)
        model.update(snap(artwork: Data([1, 2, 3])))
        XCTAssertNil(model.artwork, "bozuk kapak verisi nil kalır, çökmez")
        model.update(nil)
        XCTAssertNil(model.snapshot)
        XCTAssertNil(model.artwork)
    }

    func testOptimisticFavoriteToggleFlipsOnlyKnownFavorites() {
        let model = NowPlayingSurfaceModel(snapshot: snap(favorite: false))
        model.applyOptimisticFavoriteToggle()
        XCTAssertEqual(model.snapshot?.isFavorite, true)
        XCTAssertEqual(model.snapshot?.title, "Parça", "diğer alanlar korunur")
        model.applyOptimisticFavoriteToggle()
        XCTAssertEqual(model.snapshot?.isFavorite, false)

        let unsupported = NowPlayingSurfaceModel(snapshot: snap(favorite: nil))
        unsupported.applyOptimisticFavoriteToggle()
        XCTAssertNil(unsupported.snapshot?.isFavorite)

        let empty = NowPlayingSurfaceModel(snapshot: nil)
        empty.applyOptimisticFavoriteToggle()
        XCTAssertNil(empty.snapshot)
    }

    // MARK: Kalıcılık

    func testStateStoreFallsBackOnCorruptValuesAndClearsOrigin() throws {
        let name = "MacMaxxingAppTests.NowPlayingModel.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: name))
        let store = FloatingPlayerStateStore(defaults: defaults)
        XCTAssertEqual(store.size, .player)
        XCTAssertNil(store.origin)

        defaults.set("devasa", forKey: FloatingPlayerStateStore.sizeKey)
        XCTAssertEqual(store.size, .player, "bilinmeyen boyut varsayılana döner")

        defaults.set(10.0, forKey: FloatingPlayerStateStore.originXKey)
        XCTAssertNil(store.origin, "yalnızca x kayıtlıysa konum yok")
        defaults.set(Double.nan, forKey: FloatingPlayerStateStore.originYKey)
        XCTAssertNil(store.origin, "sonlu olmayan değer yok sayılır")

        store.origin = CGPoint(x: 12, y: 34)
        XCTAssertEqual(store.origin, CGPoint(x: 12, y: 34))
        store.origin = CGPoint(x: Double.infinity, y: 1)
        XCTAssertNil(store.origin, "geçersiz atama kaydı siler")
        XCTAssertNil(defaults.object(forKey: FloatingPlayerStateStore.originXKey))
        store.origin = CGPoint(x: 5, y: 6)
        store.origin = nil
        XCTAssertNil(store.origin)
    }

    // MARK: Yerleşim

    func testPlacementEdgeCases() {
        let size = FloatingPlayerSize.player.contentSize
        let main = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let side = CGRect(x: 1440, y: 0, width: 1920, height: 1080)

        // Hiç ekran yoksa kayıtlı konum aynen kullanılır.
        XCTAssertEqual(
            FloatingPlayerPlacement.frame(size: size, savedOrigin: CGPoint(x: 7, y: 9), visibleFrames: []).origin,
            CGPoint(x: 7, y: 9)
        )
        XCTAssertEqual(FloatingPlayerPlacement.frame(size: size, savedOrigin: nil, visibleFrames: []).origin, .zero)

        // Hiçbir ekranla kesişmeyen kayıtlı konum ana ekranın sağ altına döner.
        let lost = FloatingPlayerPlacement.frame(size: size, savedOrigin: CGPoint(x: 9_000, y: 9_000), visibleFrames: [main])
        XCTAssertEqual(lost.origin.x, main.maxX - size.width - FloatingPlayerPlacement.screenMargin)
        XCTAssertEqual(lost.origin.y, main.minY + FloatingPlayerPlacement.screenMargin)

        // İkinci ekrandaki konum o ekranda kalır.
        let second = FloatingPlayerPlacement.frame(size: size, savedOrigin: CGPoint(x: 1_500, y: 100), visibleFrames: [main, side])
        XCTAssertTrue(side.contains(second))

        // Ekranlar arasına taşan pencere kesiştiği ilk ekrana çekilir.
        let straddling = FloatingPlayerPlacement.frame(size: size, savedOrigin: CGPoint(x: 1_300, y: 100), visibleFrames: [main, side])
        XCTAssertTrue(main.contains(straddling))

        // Ekrandan büyük pencere sol-alta yaslanır, çökmez.
        let tiny = CGRect(x: 0, y: 0, width: 100, height: 50)
        let oversize = FloatingPlayerPlacement.clamp(CGRect(x: 40, y: 40, width: 380, height: 268), into: tiny)
        XCTAssertEqual(oversize.origin, .zero)
    }

    func testResizeFromEveryPresetKeepsTopLeftAndStaysOnScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        var frame = CGRect(origin: CGPoint(x: 100, y: 500), size: FloatingPlayerSize.mini.contentSize)
        var size = FloatingPlayerSize.mini
        for _ in 0..<6 {
            let top = frame.maxY, left = frame.minX
            size = size.next
            frame = FloatingPlayerPlacement.resized(from: frame, to: size.contentSize, visibleFrames: [screen])
            XCTAssertEqual(frame.size, size.contentSize)
            XCTAssertTrue(screen.contains(frame))
            if frame.minY > screen.minY { XCTAssertEqual(frame.maxY, top, "sol-üst sabit") }
            XCTAssertEqual(frame.minX, left)
        }
        // Ekranın en altında büyüyen pencere ekrandan taşmaz.
        let bottom = CGRect(origin: CGPoint(x: 100, y: 0), size: FloatingPlayerSize.mini.contentSize)
        let grown = FloatingPlayerPlacement.resized(from: bottom, to: FloatingPlayerSize.wide.contentSize, visibleFrames: [screen])
        XCTAssertGreaterThanOrEqual(grown.minY, screen.minY)
    }
}
