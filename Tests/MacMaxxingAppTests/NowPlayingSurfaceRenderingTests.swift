import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Yüzen/kilit ekranı cam oynatıcısı: her boyut × (çalıyor, duraklatıldı, kapaksız, uzun başlık,
/// boş) durumunda gerçek pencere boyutunda çizilir; şekil pencereyle birebir kalır, içerik çizilir.
@MainActor
final class NowPlayingSurfaceRenderingTests: LocalizedTestCase {
    private struct Scenario {
        let name: String
        let snapshot: NowPlayingSnapshot?
    }

    private func artwork() -> Data {
        let image = NSImage(size: NSSize(width: 120, height: 120), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemIndigo])?.draw(in: rect, angle: 40)
            return true
        }
        return NSBitmapImageRep(data: image.tiffRepresentation ?? Data())?
            .representation(using: .png, properties: [:]) ?? Data()
    }

    private func queue() -> [NowPlayingQueueItem] {
        (1...6).map { NowPlayingQueueItem(id: "\($0)", title: "Sıradaki parça numarası \($0) ve çok uzun bir ad", artist: "Sanatçı \($0)", duration: 180 + Double($0)) }
    }

    private func scenarios() -> [Scenario] {
        let long = String(repeating: "Çok uzun bir parça başlığı ", count: 8)
        return [
            Scenario(name: "calisiyor", snapshot: NowPlayingSnapshot(
                state: .playing, title: "Blinding Lights", artist: "The Weeknd", appName: "Music",
                artworkData: artwork(), elapsedTime: 84, duration: 200, queueItems: queue(), isFavorite: false)),
            Scenario(name: "duraklatildi", snapshot: NowPlayingSnapshot(
                state: .paused, title: "Blinding Lights", artist: "The Weeknd", appName: "Spotify",
                artworkData: artwork(), elapsedTime: 84, duration: 200, queueItems: queue(), isFavorite: true)),
            Scenario(name: "kapaksiz", snapshot: NowPlayingSnapshot(
                state: .playing, title: "Kapaksız parça", artist: nil, appName: "Safari",
                elapsedTime: 5, duration: nil)),
            Scenario(name: "uzun-baslik", snapshot: NowPlayingSnapshot(
                state: .playing, title: long, artist: long, appName: "Podcasts",
                albumTitle: long, artworkData: artwork(), elapsedTime: 30, duration: 40, queueItems: queue())),
            Scenario(name: "bos", snapshot: nil)
        ]
    }

    private func visiblePixels(_ bitmap: NSBitmapImageRep, in rect: CGRect? = nil) -> Int {
        var count = 0
        let x0 = Int(rect?.minX ?? 0), x1 = Int(rect?.maxX ?? CGFloat(bitmap.pixelsWide))
        let y0 = Int(rect?.minY ?? 0), y1 = Int(rect?.maxY ?? CGFloat(bitmap.pixelsHigh))
        for y in stride(from: max(y0, 0), to: min(y1, bitmap.pixelsHigh), by: 2) {
            for x in stride(from: max(x0, 0), to: min(x1, bitmap.pixelsWide), by: 2)
            where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 { count += 1 }
        }
        return count
    }

    func testEverySizeAndStateRendersAtRealSizeInsideItsShape() throws {
        for size in FloatingPlayerSize.allCases {
            for scenario in scenarios() {
                let label = "\(size.rawValue)/\(scenario.name)"
                let model = NowPlayingSurfaceModel(size: size, snapshot: scenario.snapshot)
                let bitmap = try renderTestBitmap(
                    AnyView(NowPlayingGlassPlayerView(model: model, size: size, onSelectSize: { _ in })),
                    size: NSSize(width: size.contentSize.width, height: size.contentSize.height),
                    appearance: NSAppearance(named: .darkAqua),
                    settleSeconds: 0.05
                )
                XCTAssertEqual(bitmap.pixelsWide, Int(size.contentSize.width * 2), label)
                XCTAssertEqual(bitmap.pixelsHigh, Int(size.contentSize.height * 2), label)
                // Dört köşe şeffaf: yuvarlatılmış şekil dışına hiçbir şey taşmaz.
                for (x, y) in [(1, 1), (bitmap.pixelsWide - 2, 1), (1, bitmap.pixelsHigh - 2), (bitmap.pixelsWide - 2, bitmap.pixelsHigh - 2)] {
                    let alpha = try XCTUnwrap(bitmap.colorAt(x: x, y: y)).alphaComponent
                    XCTAssertEqual(alpha, 0, accuracy: 0.01, "\(label) köşe (\(x),\(y)) taşıyor")
                }
                // Yüzey çizilir ve ortada içerik vardır (boş durumda da düğmeler çizilir).
                XCTAssertGreaterThan(visiblePixels(bitmap), bitmap.pixelsWide * bitmap.pixelsHigh / 8, "\(label) boş")
            }
        }
    }

    func testStateChangeRerendersWithoutChangingSize() throws {
        let model = NowPlayingSurfaceModel(size: .player, snapshot: nil)
        let size = FloatingPlayerSize.player.contentSize
        let host = NSHostingView(rootView: NowPlayingGlassPlayerView(model: model, size: .player))
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let before = host.fittingSize
        model.update(scenarios()[0].snapshot)
        host.layoutSubtreeIfNeeded()
        model.update(scenarios()[3].snapshot)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(host.fittingSize.width, before.width, accuracy: 0.5, "uzun başlık pencereyi genişletmez")
        XCTAssertEqual(host.fittingSize.height, before.height, accuracy: 0.5)
        XCTAssertEqual(before.width, size.width, accuracy: 0.5)
        XCTAssertEqual(before.height, size.height, accuracy: 0.5)
    }

    func testLockScreenRootRendersPlayerPlusTwoChipRowsAtItsComputedSize() throws {
        let kinds: [LockScreenWidgetKind] = [.awake, .focus, .battery, .weather, .nextEvent, .timer]
        let snapshot = LockScreenWidgetSnapshot(
            awake: .init(isActive: true, endsAt: nil),
            focus: FocusStatus(isActive: true, name: "Çalışma"),
            battery: .init(percent: 64, isCharging: true, isConnected: true),
            weather: .init(temperature: 21, symbol: "sun.max", condition: "Açık"),
            nextEvent: .init(title: "Uzun bir toplantı başlığı " + String(repeating: "x", count: 60), start: Date(timeIntervalSince1970: 1_800_000_000), isAllDay: false),
            timer: .init(phase: .focus, isRunning: true, endsAt: Date(timeIntervalSince1970: 1_800_000_900), progress: 0.4),
            isOnline: true, bluetooth: nil
        )
        let chips = LockScreenWidgetLayout.chips(for: snapshot, enabled: kinds)
        XCTAssertEqual(chips.count, 6)
        for showsPlayer in [true, false] {
            let widgets = LockScreenWidgetModel()
            widgets.update(chips: chips, showsPlayer: showsPlayer)
            let size = LockScreenPlayerRootView.contentSize(showsPlayer: showsPlayer, chipCount: chips.count)
            let bitmap = try renderTestBitmap(
                AnyView(LockScreenPlayerRootView(
                    model: NowPlayingSurfaceModel(size: .player, snapshot: scenarios()[3].snapshot),
                    widgets: widgets, actions: NowPlayingSurfaceActions(), isInteractive: false
                )),
                size: NSSize(width: size.width, height: size.height),
                appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.05
            )
            XCTAssertEqual(bitmap.pixelsHigh, Int(size.height * 2))
            let rows = LockScreenWidgetLayout.rowCount(forChipCount: chips.count)
            XCTAssertEqual(rows, 2)
            // Son çip satırı panelin alt kenarına kadar çizilir ve taşmaz.
            let lastRow = CGRect(x: 0, y: CGFloat(bitmap.pixelsHigh) - LockScreenWidgetRow.rowHeight * 2, width: CGFloat(bitmap.pixelsWide), height: LockScreenWidgetRow.rowHeight * 2)
            XCTAssertGreaterThan(visiblePixels(bitmap, in: lastRow), 300, "showsPlayer=\(showsPlayer): son satır çizilmeli")
        }
    }

    func testPlayerContentSizeAddsGapsOnlyBetweenVisibleParts() {
        let player = LockScreenPlayerController.size.contentSize
        XCTAssertEqual(LockScreenPlayerRootView.contentSize(showsPlayer: true, chipCount: 0), player)
        XCTAssertEqual(LockScreenPlayerRootView.contentSize(showsPlayer: false, chipCount: 0).height, 0)
        let one = LockScreenPlayerRootView.contentSize(showsPlayer: true, chipCount: 2)
        XCTAssertEqual(one.height, player.height + LockScreenPlayerRootView.gap + LockScreenWidgetRow.rowHeight)
        let two = LockScreenPlayerRootView.contentSize(showsPlayer: true, chipCount: 5)
        XCTAssertEqual(two.height, one.height + LockScreenWidgetRow.gap + LockScreenWidgetRow.rowHeight)
        XCTAssertEqual(two.width, player.width)
    }
}
