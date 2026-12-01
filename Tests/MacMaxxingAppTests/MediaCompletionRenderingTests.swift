import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// M1 görünümleri gerçek ölçülerinde: Medya sekmesi sıra listesi, uygulama sesleri sayfası,
/// lyrics açık geniş yüzen oynatıcı ve kilit ekranı satırı.
final class MediaCompletionRenderingTests: LocalizedTestCase {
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

    private func queue(_ count: Int) -> [NowPlayingQueueItem] {
        // Split into typed steps: older Swift compilers time out type-checking the one-expression form.
        (1...count).map { (index: Int) -> NowPlayingQueueItem in
            let id: String = String(1000 + index)
            let title: String = index == 3 ? "Çok uzun bir parça adı taşmamalı ve tek satırda kesilmeli" : "Parça \(index)"
            let seconds: Int = 170 + index * 7
            return NowPlayingQueueItem(id: id, title: title, artist: "Sanatçı \(index)", duration: TimeInterval(seconds))
        }
    }

    private func playing(queueCount: Int = 12, favorite: Bool? = true) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: .playing, title: "Blinding Lights", artist: "The Weeknd", appName: "Music",
            albumTitle: "After Hours", artworkData: artworkData(), elapsedTime: 84, duration: 200,
            queueItems: queueCount > 0 ? queue(queueCount) : [], isFavorite: favorite
        )
    }

    @MainActor
    private func makeModel(media: NowPlayingSnapshot?, page: IslandMediaPage, mixer: ApplicationAudioMixer? = nil) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { .init(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.mixerPollingHook = { _ in }
        if let mixer { model.mixer = mixer }
        model.setLyricsForPreview(.idle, enabled: false)
        model.ingestMedia(media, at: Date())
        model.selectedTab = .media
        model.setMediaPage(page)
        return model
    }

    private func alphaBounds(_ bitmap: NSBitmapImageRep, scale: CGFloat, threshold: CGFloat = 0.5) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > threshold {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(
            x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
            width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale
        )
    }

    private func save(_ bitmap: NSBitmapImageRep, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_PREVIEW_DIR"],
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try png.write(to: URL(fileURLWithPath: directory).appendingPathComponent("\(name).png"))
    }

    @MainActor
    private func assertInsideIsland(model: IslandModel, name: String) throws {
        let connector: CGFloat = 36
        let grid = CGSize(width: 1_090, height: 330)
        let body = model.bodySize(gridSize: grid)
        let size = NSSize(width: body.width, height: body.height + connector)
        let view = IslandLayoutView(model: model, gridSize: grid, connectorHeight: connector) { Color.clear }
        let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
        try save(bitmap, name: name)
        if ProcessInfo.processInfo.environment["MACMAXXING_MEDIA_PREVIEW_DIR"] != nil {
            // Önizleme: ada koyu zeminde okunur.
            let dark = try renderTestBitmap(
                AnyView(ZStack { Color(white: 0.09); view }), size: size, scale: 2
            )
            try save(dark, name: "koyu-\(name)")
        }
        let bounds = try XCTUnwrap(alphaBounds(bitmap, scale: 2), "\(name) boş")
        let pad = IslandLayoutMetrics.outerPadding
        XCTAssertGreaterThanOrEqual(bounds.minX, pad - 2, "\(name) soldan taşıyor")
        XCTAssertLessThanOrEqual(bounds.maxX, size.width - pad + 2, "\(name) sağdan taşıyor")
        XCTAssertGreaterThanOrEqual(bounds.minY, connector + pad - 2, "\(name) üstten taşıyor")
        XCTAssertLessThanOrEqual(bounds.maxY, size.height - pad + 2, "\(name) alttan taşıyor")
        XCTAssertGreaterThanOrEqual(bounds.height, (body.height - 2 * pad) * 0.55, "\(name) içerik çok küçük")
    }

    // MARK: Ada

    @MainActor
    func testMediaTabWithTwelveItemQueueStaysInsideTheIsland() throws {
        try assertInsideIsland(model: makeModel(media: playing(), page: .player), name: "medya-sira-12")
        try assertInsideIsland(model: makeModel(media: playing(queueCount: 3, favorite: false), page: .player), name: "medya-sira-3")
        try assertInsideIsland(model: makeModel(media: playing(queueCount: 0, favorite: nil), page: .player), name: "medya-sirasiz")
        try assertInsideIsland(model: makeModel(media: nil, page: .player), name: "medya-bos")
    }

    @MainActor
    func testMixerPageRendersEmptyAndPopulatedWithoutOverflow() throws {
        let empty = ApplicationAudioMixer()
        empty.setAppsForPreview([])
        try assertInsideIsland(model: makeModel(media: playing(), page: .mixer, mixer: empty), name: "sesler-bos")

        let populated = ApplicationAudioMixer()
        populated.setAppsForPreview([
            MixerApplication(id: "com.apple.Music", name: "Müzik", processes: [], volume: 0.6, output: ""),
            MixerApplication(id: "com.apple.Safari", name: "Safari", processes: [], volume: 1, output: ""),
            MixerApplication(id: "com.example.uzun", name: "Çok uzun adlı bir uygulama", processes: [], volume: 0, output: ""),
            MixerApplication(id: "com.apple.QuickTimePlayerX", name: "QuickTime Player", processes: [], volume: 0.3, output: "")
        ])
        try assertInsideIsland(model: makeModel(media: playing(), page: .mixer, mixer: populated), name: "sesler-dolu")
        try assertInsideIsland(model: makeModel(media: nil, page: .mixer, mixer: populated), name: "sesler-dolu-medyasiz")

        let failing = ApplicationAudioMixer()
        failing.setAppsForPreview([], message: "Ses işlemi tamamlanamadı. Sistem ses kaydı iznini ve çıkış cihazını kontrol edin. (-1)")
        try assertInsideIsland(model: makeModel(media: playing(), page: .mixer, mixer: failing), name: "sesler-hata")
    }

    // MARK: Yüzen oynatıcı

    @MainActor
    func testWideFloatingPlayerShowsLyricsAndKeepsContentInsideTheCard() async throws {
        let lyrics = LyricsParser.parseSynced(
            (1...8).map { String(format: "[00:%02d.00]Bu oldukça uzun bir söz satırı numara %d ve ikinci satıra taşabilir", $0 * 6, $0) }
                .joined(separator: "\n")
        )
        let loader = LyricsLoader(cache: LyricsCache(), fetch: { _ in .synced(lyrics) })
        let size = FloatingPlayerSize.wide
        let model = NowPlayingSurfaceModel(size: size, snapshot: playing(), lyrics: loader)
        model.setLyricsEnabled(true)
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(loader.state, .content(.synced(lyrics)))

        let bitmap = try renderTestBitmap(
            AnyView(NowPlayingGlassPlayerView(model: model, size: size, onSelectSize: { _ in })),
            size: NSSize(width: size.contentSize.width, height: size.contentSize.height),
            appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.3
        )
        try save(bitmap, name: "yuzen-genis-sozler")
        let corner = try XCTUnwrap(bitmap.colorAt(x: 1, y: 1))
        XCTAssertEqual(corner.alphaComponent, 0, accuracy: 0.01)
        assertNoBrightContentInPadding(bitmap, size: size.contentSize, name: "genis-sozler")

        // Sıra görünümü (sözler kapalı) ve kalp düğmesi (Apple Music) da taşmaz.
        model.setLyricsEnabled(false)
        let queueBitmap = try renderTestBitmap(
            AnyView(NowPlayingGlassPlayerView(model: model, size: size, onSelectSize: { _ in })),
            size: NSSize(width: size.contentSize.width, height: size.contentSize.height),
            appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.3
        )
        try save(queueBitmap, name: "yuzen-genis-sira")
        assertNoBrightContentInPadding(queueBitmap, size: size.contentSize, name: "genis-sira")

        // Oynatıcı boyutu: kalp görünür, taşma yok.
        let player = FloatingPlayerSize.player
        let playerModel = NowPlayingSurfaceModel(size: player, snapshot: playing())
        let playerBitmap = try renderTestBitmap(
            AnyView(NowPlayingGlassPlayerView(model: playerModel, size: player, onSelectSize: { _ in })),
            size: NSSize(width: player.contentSize.width, height: player.contentSize.height),
            appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.3
        )
        try save(playerBitmap, name: "yuzen-oynatici-kalp")
        assertNoBrightContentInPadding(playerBitmap, size: player.contentSize, name: "oynatici")
    }

    func testFavoriteButtonVisibilityRules() {
        let music = NowPlayingSnapshot(state: .playing, title: "A", artist: "B", appName: "Music", isFavorite: false)
        XCTAssertTrue(NowPlayingGlassPlayerView.showsFavorite(snapshot: music, isInteractive: true))
        XCTAssertFalse(NowPlayingGlassPlayerView.showsFavorite(snapshot: music, isInteractive: false))
        let spotify = NowPlayingSnapshot(state: .playing, title: "A", artist: "B", appName: "Spotify", isFavorite: false)
        XCTAssertFalse(NowPlayingGlassPlayerView.showsFavorite(snapshot: spotify, isInteractive: true))
        let unsupported = NowPlayingSnapshot(state: .playing, title: "A", artist: "B", appName: "Music")
        XCTAssertFalse(NowPlayingGlassPlayerView.showsFavorite(snapshot: unsupported, isInteractive: true))
    }

    /// Kartın en alt 6 pt'sinde ve iki yan kenarındaki 6 pt'de parlak (yazı rengi) piksel olmamalı:
    /// içerik kartın iç boşluğunu aşıp kırpılmıyor.
    private func assertNoBrightContentInPadding(_ bitmap: NSBitmapImageRep, size: CGSize, name: String) {
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let band = Int(6 * scale)
        let corner = Int(30 * scale)
        func isBright(_ x: Int, _ y: Int) -> Bool {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
            return color.alphaComponent > 0.9 && color.brightnessComponent > 0.8 && color.saturationComponent < 0.25
        }
        var bottom = 0, left = 0, right = 0
        for x in corner..<(bitmap.pixelsWide - corner) {
            for y in (bitmap.pixelsHigh - band)..<bitmap.pixelsHigh where isBright(x, y) { bottom += 1 }
        }
        for y in corner..<(bitmap.pixelsHigh - corner) {
            for x in 0..<band where isBright(x, y) { left += 1 }
            for x in (bitmap.pixelsWide - band)..<bitmap.pixelsWide where isBright(x, y) { right += 1 }
        }
        XCTAssertEqual(bottom, 0, "\(name) alta taşıyor")
        XCTAssertEqual(left, 0, "\(name) sola taşıyor")
        XCTAssertEqual(right, 0, "\(name) sağa taşıyor")
    }

    // MARK: Kilit ekranı

    @MainActor
    func testLockScreenRowRendersWithAndWithoutFocus() throws {
        let player = FloatingPlayerSize.player.contentSize
        let cases: [(String, LockScreenWidgetSnapshot)] = [
            ("sadece-uyanik", LockScreenWidgetSnapshot(awake: .init(isActive: false, endsAt: nil))),
            ("uyanik-ve-odak", LockScreenWidgetSnapshot(
                awake: .init(isActive: true, endsAt: Date().addingTimeInterval(5_400)),
                focus: FocusStatus(isActive: true, name: "Çok uzun bir odak modu adı")
            )),
            ("suresiz-odak-kapali", LockScreenWidgetSnapshot(
                awake: .init(isActive: true, endsAt: nil), focus: FocusStatus(isActive: false)
            ))
        ]
        for (name, snapshot) in cases {
            let chips = LockScreenWidgetLayout.chips(for: snapshot, enabled: [.nowPlaying, .focus, .awake])
            let widgets = LockScreenWidgetModel()
            widgets.update(chips: chips, showsPlayer: true)
            let size = LockScreenPlayerRootView.contentSize(showsPlayer: true, chipCount: chips.count)
            XCTAssertEqual(size.height, player.height + LockScreenPlayerRootView.gap + LockScreenWidgetRow.rowHeight, name)
            let model = NowPlayingSurfaceModel(size: .player, snapshot: playing(queueCount: 0))
            let bitmap = try renderTestBitmap(
                AnyView(LockScreenPlayerRootView(model: model, widgets: widgets, actions: NowPlayingSurfaceActions(), isInteractive: true)),
                size: NSSize(width: size.width, height: size.height),
                appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.3
            )
            try save(bitmap, name: "kilit-\(name)")
            XCTAssertEqual(bitmap.pixelsHigh, Int(size.height * 2), name)
            // Satırın bulunduğu bant ile oynatıcı arasında şeffaf boşluk kalır.
            let gapY = Int((player.height + LockScreenPlayerRootView.gap / 2) * 2)
            let gap = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: gapY))
            XCTAssertEqual(gap.alphaComponent, 0, accuracy: 0.05, "\(name) boşluk")
            // Düşük güç kipi ya da çevrimdışı cam şeffaf kalabilir; satır bandında bir şey çizildiğini doğrula.
            var drawn = 0
            for y in Int((size.height - LockScreenWidgetRow.rowHeight) * 2)..<bitmap.pixelsHigh {
                for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.1 { drawn += 1 }
            }
            XCTAssertGreaterThan(drawn, 500, "\(name) satır")
        }
    }
}
