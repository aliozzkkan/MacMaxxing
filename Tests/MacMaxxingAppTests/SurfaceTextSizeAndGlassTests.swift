import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Sabit pencereli yüzeylerde (yüzen oynatıcı, kilit ekranı, canlı etkinlik hapı) metin boyutu ve ekran başına cam.
@MainActor
final class SurfaceTextSizeAndGlassTests: LocalizedTestCase {
    func testTextScaleClampsForFixedSurfaces() {
        XCTAssertEqual(IslandTextSize.scale(forRawValue: "small"), 0.9)
        XCTAssertEqual(IslandTextSize.scale(forRawValue: nil), 1)
        XCTAssertEqual(IslandTextSize.scale(forRawValue: "large"), 1.14)
        XCTAssertEqual(IslandTextSize.scale(forRawValue: "large", maxScale: 1.05), 1.05)
        XCTAssertEqual(IslandTextSize.scale(forRawValue: "small", maxScale: 1.05), 0.9)
        XCTAssertEqual(IslandTextSize.scale(forRawValue: "bozuk"), 1)
    }

    func testDisplayGlassMaterialResolution() {
        XCTAssertEqual(NowPlayingGlassVariant.resolve(displayMaterial: nil), .standard)
        XCTAssertEqual(NowPlayingGlassVariant.resolve(displayMaterial: .deep), .standard)
        XCTAssertEqual(NowPlayingGlassVariant.resolve(displayMaterial: .clear), .clear)
        XCTAssertEqual(NowPlayingGlassVariant.resolve(displayMaterial: .solid), .solid)
        XCTAssertNil(NowPlayingGlassVariant.displayMaterial(on: nil))
    }

    func testDisplayMaterialReadsPerScreenPreference() throws {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let preferences = IslandScreenPreferences(defaults: defaults, notifies: false)
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let id = IslandScreenResolver.displayID(of: screen)
        XCTAssertNil(NowPlayingGlassVariant.displayMaterial(on: screen, preferences: preferences))
        preferences.setGlassMaterial(.solid, for: id)
        XCTAssertEqual(NowPlayingGlassVariant.displayMaterial(on: screen, preferences: preferences), .solid)
    }

    /// Her metin boyutunda içerik pencerenin içinde kalır: içeriğin ideal yüksekliği pencere yüksekliğini aşmaz.
    func testFloatingPlayerContentFitsAtEveryTextSize() throws {
        let long = String(repeating: "Çok uzun bir parça başlığı ", count: 8)
        let snapshot = NowPlayingSnapshot(
            state: .playing, title: long, artist: long, appName: "Music", albumTitle: long,
            artworkData: nil, elapsedTime: 30, duration: 40,
            queueItems: (1...6).map { NowPlayingQueueItem(id: "\($0)", title: "Sıradaki parça \($0)", artist: "Sanatçı", duration: 180) },
            isFavorite: false)
        for textSize in IslandTextSize.allCases {
            let scale = IslandTextSize.scale(forRawValue: textSize.rawValue, maxScale: NowPlayingSurfaceTextScale.maxScale)
            for size in FloatingPlayerSize.allCases {
                let model = NowPlayingSurfaceModel(size: size, snapshot: snapshot)
                model.setLyricsEnabled(false)
                let view = NowPlayingGlassPlayerView(model: model, size: size)
                func idealHeight(scale: CGFloat) -> CGFloat {
                    let probe = view.content
                        .environment(\.islandTextScale, scale)
                        .frame(width: size.contentSize.width)
                        .fixedSize(horizontal: false, vertical: true)
                    let host = NSHostingView(rootView: probe)
                    host.layoutSubtreeIfNeeded()
                    return host.fittingSize.height
                }
                let measured = idealHeight(scale: scale)
                if size == .wide {
                    // Geniş boyutta sıra/söz alanı esnektir; mutlak değer yerine Normal'e göre büyüme sınırlı olmalı
                    // (alt dolgu 12 pt bunu karşılar).
                    XCTAssertLessThanOrEqual(measured - idealHeight(scale: 1), 4, "\(size)/\(textSize): büyüme fazla")
                } else {
                    XCTAssertLessThanOrEqual(measured, size.contentSize.height + 0.5,
                                             "\(size)/\(textSize): içerik pencereye sığmıyor (\(measured))")
                }
                // Pencere çizilir ve köşeler şeffaf kalır.
                let bitmap = try renderTestBitmap(
                    AnyView(NowPlayingGlassPlayerView(model: model, size: size)
                        .islandThemed(maxScale: NowPlayingSurfaceTextScale.maxScale)),
                    size: size.contentSize, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.05)
                XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: 1, y: 1)).alphaComponent, 0, accuracy: 0.01)
            }
        }
    }
}
