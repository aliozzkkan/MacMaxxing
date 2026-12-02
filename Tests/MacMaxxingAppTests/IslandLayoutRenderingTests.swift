import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Ada düzeni: sekme boyutları, gerçek ölçülerde taşmasız render ve ayar akışı.
final class IslandLayoutRenderingTests: LocalizedTestCase {
    // MARK: Örnek veri

    private func artworkData() -> Data {
        let image = NSImage(size: NSSize(width: 240, height: 240), flipped: false) { rect in
            NSGradient(colors: [
                NSColor(red: 0.95, green: 0.30, blue: 0.42, alpha: 1),
                NSColor(red: 0.30, green: 0.18, blue: 0.62, alpha: 1)
            ])?.draw(in: rect, angle: 55)
            NSColor.white.withAlphaComponent(0.25).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 70, dy: 70)).fill()
            return true
        }
        let rep = NSBitmapImageRep(data: image.tiffRepresentation ?? Data())
        return rep?.representation(using: .png, properties: [:]) ?? Data()
    }

    private func playing(state: NowPlayingState = .playing, queue: Bool = true) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: state,
            title: "Blinding Lights",
            artist: "The Weeknd",
            appName: "Music",
            albumTitle: "After Hours",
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

    private func calendarSnapshot(_ now: Date) -> CalendarSnapshot {
        func event(_ title: String, _ startHour: Int, _ hex: String) -> CalendarEvent {
            let start = Calendar.current.date(bySettingHour: startHour, minute: 30, second: 0, of: now) ?? now
            return CalendarEvent(
                title: title, timeRange: "", startDate: start,
                endDate: start.addingTimeInterval(3600), calendarColorHex: hex
            )
        }
        return CalendarSnapshot(status: .available, events: [], meetingEvents: [
            event("Tasarım gözden geçirme", 9, "FF9F0A"),
            event("Haftalık eşitleme toplantısı", 11, "30D158"),
            event("Ali ile birebir görüşme", 14, "0A84FF")
        ])
    }

    private func shelfItems() throws -> [FileShelfItem] {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("island-shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        var items: [FileShelfItem] = []
        for name in ["Rapor.pdf", "Ekran Resmi 12.png", "kutu.zip", "Notlar.txt", "çok-uzun-bir-dosya-adı-örneği.mov"] {
            let url = directory.appendingPathComponent(name)
            if name.hasSuffix(".png"), let png = NSBitmapImageRep(data: artworkData())?.representation(using: .png, properties: [:]) {
                try png.write(to: url)
            } else {
                try Data("x".utf8).write(to: url)
            }
            items.append(FileShelfItem(name: name, path: url.path))
        }
        items.append(FileShelfItem(name: "apple.com", path: "https://apple.com", kind: .link))
        items.append(FileShelfItem(name: "Toplantı notu", path: "Toplantı notu", kind: .text))
        return items
    }

    @MainActor
    private func makeModel(
        media: NowPlayingSnapshot?, calendar: IslandCalendarState, shelf: [FileShelfItem] = [], tab: IslandTab
    ) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.setLyricsForPreview(.idle, enabled: false)
        model.ingestMedia(media, at: Date())
        model.setCalendarState(calendar)
        model.setShelfItems(shelf)
        model.selectedTab = tab
        return model
    }

    @MainActor
    private func calendarState(_ now: Date) -> IslandCalendarState {
        IslandModel.calendarState(from: calendarSnapshot(now), now: now.addingTimeInterval(-86_400 * 0), calendar: .current)
    }

    private var noonToday: Date {
        Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
    }

    // MARK: Boyut eşlemesi

    func testTabTargetSizesFitTheirContent() {
        let grid = CGSize(width: 1_090, height: 330)
        let playingWithEvents = IslandContentHint(hasMedia: true, calendar: .list(rows: 3), shelfCount: 0)
        let idle = IslandContentHint(hasMedia: false, calendar: .quiet, shelfCount: 0)

        let home = IslandLayoutMetrics.bodySize(for: .home, gridSize: grid, content: playingWithEvents)
        XCTAssertEqual(home.width, IslandLayoutMetrics.compactWidth)
        // Gövde (çentik bölgesi hariç) 150–190 pt: sekme çubuğu artık adanın dışında.
        XCTAssertTrue((150...190).contains(home.height), "Ana yüksekliği \(home.height)")
        // Boş Ana belirgin biçimde daha alçak.
        let idleHome = IslandLayoutMetrics.bodySize(for: .home, gridSize: grid, content: idle)
        XCTAssertLessThan(idleHome.height, home.height - 20)
        let playingNoEvents = IslandLayoutMetrics.bodySize(
            for: .home, gridSize: grid, content: IslandContentHint(hasMedia: true, calendar: .quiet)
        )
        XCTAssertLessThan(playingNoEvents.height, home.height)

        // Raf satır sayısına göre.
        let shelfEmpty = IslandLayoutMetrics.bodySize(for: .shelf, gridSize: grid, content: IslandContentHint(shelfCount: 0))
        let shelfOne = IslandLayoutMetrics.bodySize(for: .shelf, gridSize: grid, content: IslandContentHint(shelfCount: 3))
        let shelfTwo = IslandLayoutMetrics.bodySize(for: .shelf, gridSize: grid, content: IslandContentHint(shelfCount: 8))
        let shelfMany = IslandLayoutMetrics.bodySize(for: .shelf, gridSize: grid, content: IslandContentHint(shelfCount: 40))
        XCTAssertLessThan(shelfOne.height, shelfTwo.height)
        XCTAssertLessThan(shelfEmpty.height, shelfTwo.height)
        XCTAssertEqual(shelfMany.height, shelfTwo.height, "iki satırdan sonrası kayar")
        XCTAssertEqual(shelfOne.width, IslandLayoutMetrics.compactWidth)

        let widgets = IslandLayoutMetrics.bodySize(for: .widgets, gridSize: grid)
        XCTAssertEqual(widgets, grid, "Widgetlar sekmesi sekme çubuğu şeridi eklemez")

        // Pencere: en büyük gövde + çentik + alttaki çubuk + şeffaf paylar.
        let body = IslandLayoutMetrics.windowBodySize(gridSize: grid)
        XCTAssertEqual(body, widgets)
        let window = IslandLayoutMetrics.windowSize(gridSize: grid, connectorHeight: 36)
        XCTAssertEqual(window.width, grid.width + 2 * IslandLayoutMetrics.sideMargin)
        XCTAssertEqual(
            window.height,
            36 + grid.height + IslandLayoutMetrics.tabBarReserve + IslandLayoutMetrics.bottomMargin
        )

        // Küçük tuvalde pencere adadan küçülmez.
        let tiny = CGSize(width: 400, height: 120)
        let tinyBody = IslandLayoutMetrics.windowBodySize(gridSize: tiny)
        XCTAssertEqual(tinyBody.width, IslandLayoutMetrics.compactWidth)
        for tab in IslandTab.allCases {
            let size = IslandLayoutMetrics.bodySize(for: tab, gridSize: tiny, content: .tallest)
            XCTAssertLessThanOrEqual(size.width, tinyBody.width)
            XCTAssertLessThanOrEqual(size.height, tinyBody.height)
        }
    }

    func testMorphShapeHonoursExpandedSizeAndAnimatesIt() {
        let rect = CGRect(x: 0, y: 0, width: 1_090, height: 330)
        let shape = NotchMorphShape(
            progress: 1, collapsedSize: CGSize(width: 190, height: 32), connectorMetrics: nil,
            expandedSize: CGSize(width: 660, height: 226)
        )
        let bounds = shape.path(in: rect).boundingRect
        XCTAssertEqual(bounds.width, 660, accuracy: 0.5)
        XCTAssertEqual(bounds.height, 226, accuracy: 0.5)
        XCTAssertEqual(bounds.midX, rect.midX, accuracy: 0.5)
        XCTAssertEqual(bounds.minY, 0, accuracy: 0.5)

        var animated = shape
        animated.animatableData = AnimatablePair(1, AnimatablePair(900, 300))
        XCTAssertEqual(animated.path(in: rect).boundingRect.width, 900, accuracy: 0.5)
        // Yay aşımı pencereyi aşmaz.
        animated.animatableData = AnimatablePair(1, AnimatablePair(5_000, 5_000))
        XCTAssertLessThanOrEqual(animated.path(in: rect).boundingRect.width, rect.width + 0.01)
    }

    // MARK: Ada biçimi

    private func islandShape(progress: CGFloat, expanded: CGSize, hasEdge: Bool = true) -> NotchMorphShape {
        NotchMorphShape(
            progress: progress, collapsedSize: CGSize(width: 190, height: 34), connectorMetrics: nil,
            expandedSize: expanded, hangsFromEdge: true, hasScreenEdge: hasEdge
        )
    }

    func testIslandShapeGrowsFromNotchAndKeepsFlatTop() {
        let rect = CGRect(x: 0, y: 0, width: 700, height: 300)
        let target = CGSize(width: 660, height: 210)
        let flare = IslandShapeMetrics.flareRadius

        let collapsed = islandShape(progress: 0, expanded: target).path(in: rect).boundingRect
        XCTAssertEqual(collapsed.width, 190, accuracy: 0.5, "çentik genişliği")
        XCTAssertEqual(collapsed.height, 34, accuracy: 0.5, "çentik yüksekliği")
        XCTAssertEqual(collapsed.minY, 0, accuracy: 0.01, "üst kenar ekrana yapışık")

        let expanded = islandShape(progress: 1, expanded: target).path(in: rect).boundingRect
        XCTAssertEqual(expanded.width, target.width + 2 * flare, accuracy: 0.5)
        XCTAssertEqual(expanded.height, target.height, accuracy: 0.5)
        XCTAssertEqual(expanded.midX, rect.midX, accuracy: 0.5)
        XCTAssertEqual(expanded.minY, 0, accuracy: 0.01)

        var animated = islandShape(progress: 1, expanded: target)
        animated.animatableData = AnimatablePair(1, AnimatablePair(500, 180))
        let resized = animated.path(in: rect).boundingRect
        XCTAssertEqual(resized.width, 500 + 2 * flare, accuracy: 0.5)
        XCTAssertEqual(resized.height, 180, accuracy: 0.5)
    }

    @MainActor
    func testIslandShapeTopEdgeIsStraightWithSmallInverseFillets() throws {
        let size = CGSize(width: 700, height: 260)
        let target = CGSize(width: 660, height: 210)
        let shape = islandShape(progress: 1, expanded: target)
        let bitmap = try renderTestBitmap(
            AnyView(shape.fill(Color.black).frame(width: size.width, height: size.height)), size: NSSize(width: size.width, height: size.height), scale: 2
        )
        let flare = IslandShapeMetrics.flareRadius
        let left = (size.width - (target.width + 2 * flare)) / 2
        func opaque(_ x: CGFloat, _ y: CGFloat) -> Bool {
            (bitmap.colorAt(x: Int(x * 2), y: Int(y * 2))?.alphaComponent ?? 0) > 0.5
        }
        // İlk piksel satırı: üst kenar tüm genişlikte (uçlar hariç 2 pt) dolu ve düz.
        for x in stride(from: left + flare, through: left + target.width + flare, by: 7) {
            XCTAssertTrue(opaque(x, 0.5), "üst kenar x=\(x) boş")
        }
        // Kenarın hemen üstünde (satır 0'ın dışında) hiçbir şey yok; yani şekil ekran tepesinde başlar.
        XCTAssertFalse(opaque(left - 4, 0.5))
        // Ters yay: dış uçta (satır 12) boşluk, yayın bittiği gövde kenarında (x = left + flare) dolu.
        XCTAssertFalse(opaque(left + 0.5, flare + 1), "yayın altında dış uç boş olmalı")
        XCTAssertTrue(opaque(left + flare + 1, 1), "yay gövde kenarına bağlanmalı")
        XCTAssertTrue(opaque(left + flare * 0.5, 0.5), "ilk satır yay başlangıcına kadar dolu")
        // Yay bittikten sonra gövde kenarı dik: sol kenar x = left + flare.
        for y in stride(from: flare + 4, through: target.height - 40, by: 12) {
            XCTAssertTrue(opaque(left + flare + 1, y), "gövde sol kenarı y=\(y)")
            XCTAssertFalse(opaque(left + flare - 2, y), "gövde dışı y=\(y)")
        }
        // Alt köşeler yuvarlak: en alt satırın dış ucu boş.
        XCTAssertFalse(opaque(left + flare + 1, target.height - 1.5))
        XCTAssertTrue(opaque(size.width / 2, target.height - 1.5))
    }

    func testIslandOvershootStaysInsideTransparentWindowMargin() {
        let grid = CGSize(width: 1_090, height: 330)
        let connector: CGFloat = 36
        let window = IslandLayoutMetrics.windowSize(gridSize: grid, connectorHeight: connector)
        let rect = CGRect(origin: .zero, size: window)
        for tab in IslandTab.allCases {
            let body = IslandLayoutMetrics.bodySize(for: tab, gridSize: grid, content: .tallest)
            let target = CGSize(width: body.width, height: body.height + connector)
            let settled = islandShape(progress: 1, expanded: target).path(in: rect).boundingRect
            for progress in [CGFloat(1.04), 1.1, 1.3, 2] {
                let bounds = islandShape(progress: progress, expanded: target).path(in: rect).boundingRect
                XCTAssertGreaterThanOrEqual(bounds.minX, -0.01, "\(tab) soldan taşıyor")
                XCTAssertLessThanOrEqual(bounds.maxX, rect.maxX + 0.01, "\(tab) sağdan taşıyor")
                XCTAssertLessThanOrEqual(bounds.maxY, rect.maxY + 0.01, "\(tab) alttan taşıyor")
                XCTAssertEqual(bounds.minY, 0, accuracy: 0.01)
                XCTAssertEqual(bounds.midX, rect.midX, accuracy: 0.5, "ada merkezden kaymamalı")
                XCTAssertGreaterThanOrEqual(bounds.height, settled.height - 0.01)
            }
            // Gerçek bir taşma görünür olmalı (pencere payı kullanılıyor).
            let overshoot = islandShape(progress: 1.06, expanded: target).path(in: rect).boundingRect
            XCTAssertGreaterThan(overshoot.height, settled.height + 1, "\(tab) yay aşımı görünmüyor")
        }
        // Pencere adayı: tab bar şeridi + alt pay pencerede yer alır.
        let widgets = IslandLayoutMetrics.bodySize(for: .widgets, gridSize: grid)
        XCTAssertGreaterThanOrEqual(
            window.height,
            connector + widgets.height + IslandLayoutMetrics.tabBarReserve + IslandLayoutMetrics.bottomMargin - 0.01
        )
    }

    @MainActor
    func testFloatingIslandOnScreenWithoutNotchRoundsTopCorners() throws {
        let shape = islandShape(progress: 1, expanded: CGSize(width: 400, height: 150), hasEdge: false)
        XCTAssertEqual(shape.flareRadius(), 0)
        let bitmap = try renderTestBitmap(
            AnyView(shape.fill(Color.black).frame(width: 440, height: 170)), size: NSSize(width: 440, height: 170), scale: 2
        )
        let corner = bitmap.colorAt(x: Int(20 * 2 + 2), y: 2)?.alphaComponent ?? 1
        XCTAssertLessThan(corner, 0.5, "çentiksiz ekranda üst köşe yuvarlak")
    }

    @MainActor
    func testCalendarStateBuildsTodayRowsAndPermissionStates() {
        let now = noonToday
        let state = IslandModel.calendarState(from: calendarSnapshot(now), now: now)
        XCTAssertEqual(state.entries.count, 3)
        XCTAssertEqual(state.entries.first?.colorHex, "FF9F0A")
        XCTAssertFalse(state.entries[0].timeText.isEmpty)
        XCTAssertEqual(
            IslandModel.calendarState(from: CalendarSnapshot(status: .needsPermission, events: []), now: now).status,
            .needsPermission
        )
        XCTAssertTrue(IslandModel.calendarState(from: CalendarSnapshot(status: .available, events: []), now: now).entries.isEmpty)
    }

    @MainActor
    func testPollingRunsOnlyWhilePanelIsVisible() {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .available, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        XCTAssertFalse(model.isPolling)
        model.setPanelVisible(true)
        XCTAssertTrue(model.isPolling)
        model.setPanelVisible(false)
        XCTAssertFalse(model.isPolling)
    }

    // MARK: Render: taşma ve boşluk

    private struct Scenario {
        let name: String
        let tab: IslandTab
        let media: NowPlayingSnapshot?
        let calendar: IslandCalendarState
        let shelf: [FileShelfItem]
        var lyrics: LyricsState?
        var modes: SystemMediaControlService.PlaybackModes?
    }

    private func placeholderLyrics() -> [LyricLine] {
        LyricsParser.parseSynced((1...8).map { String(format: "[00:%02d.00]Satır %d", $0 * 12, $0) }.joined(separator: "\n"))
    }

    @MainActor
    private func scenarios() throws -> [Scenario] {
        let now = noonToday
        let items = try shelfItems()
        let ready = calendarState(now)
        let noAccess = IslandCalendarState(status: .needsPermission, entries: [])
        return [
            Scenario(name: "ana-calisiyor", tab: .home, media: playing(), calendar: ready, shelf: []),
            Scenario(name: "ana-duraklatildi-izinsiz", tab: .home, media: playing(state: .paused), calendar: noAccess, shelf: []),
            Scenario(name: "ana-bos", tab: .home, media: nil, calendar: IslandCalendarState(status: .available, entries: []), shelf: []),
            Scenario(name: "ana-calisiyor-etkinliksiz", tab: .home, media: playing(), calendar: IslandCalendarState(status: .available, entries: []), shelf: []),
            Scenario(name: "medya-sirali", tab: .media, media: playing(), calendar: ready, shelf: []),
            Scenario(name: "medya-siradasiz", tab: .media, media: playing(queue: false), calendar: ready, shelf: []),
            Scenario(name: "medya-sozler-acik", tab: .media, media: playing(), calendar: ready, shelf: [],
                     lyrics: .content(.synced(placeholderLyrics())), modes: .init(shuffle: true, repeat: false)),
            Scenario(name: "medya-sozler-yok", tab: .media, media: playing(), calendar: ready, shelf: [],
                     lyrics: .content(.notFound), modes: .init(shuffle: false, repeat: true)),
            Scenario(name: "medya-sozler-kapali", tab: .media, media: playing(), calendar: ready, shelf: [],
                     modes: .init(shuffle: false, repeat: false)),
            Scenario(name: "medya-bos", tab: .media, media: nil, calendar: ready, shelf: []),
            Scenario(name: "raf-dolu", tab: .shelf, media: nil, calendar: ready, shelf: items),
            Scenario(name: "raf-tek-satir", tab: .shelf, media: nil, calendar: ready, shelf: Array(items.prefix(3))),
            Scenario(name: "raf-bos", tab: .shelf, media: nil, calendar: ready, shelf: [])
        ]
    }

    private func alphaBounds(
        _ bitmap: NSBitmapImageRep, scale: CGFloat, rows: Range<Int>? = nil, threshold: CGFloat = 0.12
    ) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        let range = rows.map { max($0.lowerBound, 0)..<min($0.upperBound, bitmap.pixelsHigh) } ?? 0..<bitmap.pixelsHigh
        for y in range {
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

    @MainActor
    func testEveryTabRendersInsideItsIslandWithoutOverflow() throws {
        try assertEveryTabFits(label: "normal")
    }

    /// Kompakt / Normal / Geniş yoğunluk ve uç şekil değerleri gerçek ada ölçülerinde taşma üretmez.
    @MainActor
    func testEveryTabRendersWithoutOverflowForEveryDensityAndShape() throws {
        addTeardownBlock { IslandCustomizationRuntime.install(.default) }
        var seen: [IslandDensity: CGFloat] = [:]
        for density in IslandDensity.allCases {
            for (corner, flare) in [(1.0, 11.0), (1.5, 20.0), (0.5, 0.0)] {
                var customization = IslandCustomization.default
                customization.density = density
                customization.cornerScale = corner
                customization.flareRadius = flare
                IslandCustomizationRuntime.install(customization)
                try assertEveryTabFits(label: "\(density.rawValue)/\(corner)/\(flare)")
            }
            seen[density] = IslandLayoutMetrics.outerPadding
        }
        XCTAssertLessThan(try XCTUnwrap(seen[.compact]), try XCTUnwrap(seen[.normal]))
        XCTAssertLessThan(try XCTUnwrap(seen[.normal]), try XCTUnwrap(seen[.wide]))
    }

    @MainActor
    private func assertEveryTabFits(label: String) throws {
        let connector: CGFloat = 36
        let grid = CGSize(width: 1_090, height: 330)
        for scenario in try scenarios() {
            let model = makeModel(media: scenario.media, calendar: scenario.calendar, shelf: scenario.shelf, tab: scenario.tab)
            model.setPlaybackModesForPreview(scenario.modes)
            if let lyrics = scenario.lyrics { model.setLyricsForPreview(lyrics) }
            let body = model.bodySize(gridSize: grid)
            let size = NSSize(width: body.width, height: body.height + connector)
            let view = IslandLayoutView(model: model, gridSize: grid, connectorHeight: connector) { Color.clear }
            let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
            // Yüksek eşik: kapak gölgesi ve ambiyans ışığı (düşük alfa) dış boşluğa taşabilir.
            let bounds = try XCTUnwrap(alphaBounds(bitmap, scale: 2, threshold: 0.5), "\(label)/\(scenario.name) boş")
            let pad = IslandLayoutMetrics.outerPadding
            // Kapak ışığı (sabit 20 pt taşma payı) Geniş yoğunlukta da en çok Normal'deki kenar boşluğuna kadar uzanabilir.
            let edge = min(pad, 20)
            XCTAssertGreaterThanOrEqual(bounds.minX, edge - 2, "\(label)/\(scenario.name) soldan taşıyor")
            XCTAssertLessThanOrEqual(bounds.maxX, size.width - edge + 2, "\(label)/\(scenario.name) sağdan taşıyor")
            XCTAssertGreaterThanOrEqual(bounds.minY, connector + edge - 2, "\(label)/\(scenario.name) üstten taşıyor")
            XCTAssertLessThanOrEqual(bounds.maxY, size.height - edge + 2, "\(label)/\(scenario.name) alttan taşıyor")
            // Büyük ölü alan yok: içerik, kullanılabilir yüksekliğin en az %55'ini kaplar.
            XCTAssertGreaterThanOrEqual(
                bounds.height, (body.height - 2 * pad) * 0.55, "\(label)/\(scenario.name) içerik çok küçük kaldı"
            )
        }
    }

    /// Artırılmış kontrast, saydamlığı azalt ve metin boyutu varyantları da taşmadan çizilir.
    @MainActor
    func testIslandTabsRenderInsideIslandUnderAccessibilityVariants() throws {
        struct Variant {
            let name: String
            let contrast: ColorSchemeContrast
            let reduceTransparency: Bool
            let textScale: CGFloat
        }
        let variants = [
            Variant(name: "kontrast-artirilmis", contrast: .increased, reduceTransparency: false, textScale: 1),
            Variant(name: "saydamlik-azaltilmis", contrast: .standard, reduceTransparency: true, textScale: 1),
            Variant(name: "kucuk-metin", contrast: .standard, reduceTransparency: false, textScale: IslandTextSize.small.scale),
            Variant(name: "buyuk-metin-kontrast", contrast: .increased, reduceTransparency: true, textScale: IslandTextSize.large.scale)
        ]
        let connector: CGFloat = 36
        let grid = CGSize(width: 1_090, height: 330)
        let wanted: Set<String> = ["ana-calisiyor", "medya-sirali", "medya-sozler-yok", "raf-dolu", "raf-bos"]
        for scenario in try scenarios() where wanted.contains(scenario.name) {
            for variant in variants {
                let model = makeModel(media: scenario.media, calendar: scenario.calendar, shelf: scenario.shelf, tab: scenario.tab)
                model.setPlaybackModesForPreview(scenario.modes)
                if let lyrics = scenario.lyrics { model.setLyricsForPreview(lyrics) }
                let body = model.bodySize(gridSize: grid)
                let size = NSSize(width: body.width, height: body.height + connector)
                let view = IslandLayoutView(model: model, gridSize: grid, connectorHeight: connector) { Color.clear }
                    .environment(\.widgetContrastOverride, variant.contrast)
                    .environment(\.glassReduceTransparencyOverride, variant.reduceTransparency)
                    .environment(\.islandTextScale, variant.textScale)
                let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
                let label = "\(scenario.name)/\(variant.name)"
                let bounds = try XCTUnwrap(alphaBounds(bitmap, scale: 2, threshold: 0.5), "\(label) boş")
                let pad = IslandLayoutMetrics.outerPadding
                XCTAssertGreaterThanOrEqual(bounds.minX, pad - 2, "\(label) soldan taşıyor")
                XCTAssertLessThanOrEqual(bounds.maxX, size.width - pad + 2, "\(label) sağdan taşıyor")
                XCTAssertGreaterThanOrEqual(bounds.minY, connector + pad - 2, "\(label) üstten taşıyor")
                XCTAssertLessThanOrEqual(bounds.maxY, size.height - pad + 2, "\(label) alttan taşıyor")
            }
        }
    }

    @MainActor
    func testIdleHomeIsShorterThanPlayingHome() throws {
        let now = noonToday
        let playingModel = makeModel(media: playing(), calendar: calendarState(now), tab: .home)
        let idleModel = makeModel(
            media: nil, calendar: IslandCalendarState(status: .available, entries: []), tab: .home
        )
        let grid = CGSize(width: 1_090, height: 330)
        let playingHeight = playingModel.bodySize(gridSize: grid).height
        let idleHeight = idleModel.bodySize(gridSize: grid).height
        XCTAssertLessThan(idleHeight, playingHeight - 20)
        XCTAssertTrue((150...190).contains(playingHeight), "Ana (çalıyor) \(playingHeight)")
    }

    func testScrubberValueMappingClampsAndScalesToDuration() {
        XCTAssertEqual(IslandProgressBar.fraction(forX: 50, width: 200), 0.25, accuracy: 0.0001)
        XCTAssertEqual(IslandProgressBar.fraction(forX: -30, width: 200), 0)
        XCTAssertEqual(IslandProgressBar.fraction(forX: 500, width: 200), 1)
        XCTAssertEqual(IslandProgressBar.fraction(forX: 10, width: 0), 0)
        XCTAssertEqual(IslandProgressBar.seconds(fraction: 0.5, duration: 240), 120, accuracy: 0.0001)
        XCTAssertEqual(IslandProgressBar.seconds(fraction: 1.4, duration: 240), 240)
        XCTAssertEqual(IslandProgressBar.seconds(fraction: 0.5, duration: 0), 0)
    }

    // MARK: Gerçek panel ve önizleme PNG'leri

    private func settings(island: Bool) -> AppSettings {
        AppSettings.sanitized(
            refreshIntervalSeconds: AppSettings.default.refreshIntervalSeconds,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardAppearance: DashboardAppearance(
                backgroundColor: DashboardAppearance.default.backgroundColor,
                widgetColor: DashboardAppearance.default.widgetColor,
                buttonColor: DashboardAppearance.default.buttonColor,
                borderColor: DashboardAppearance.default.borderColor,
                liquidGlass: LiquidGlassAppearance(isEnabled: true, material: .deep, usesIslandLayout: island)
            )
        )
    }

    @MainActor
    private func renderPanel(_ settings: AppSettings, solid: Bool) throws -> NSBitmapImageRep {
        let grid = IslandLayoutMetrics.gridSize(settings: settings)
        let body = IslandLayoutMetrics.windowBodySize(gridSize: grid)
        let metrics = NotchPanelLayout.dashboardNotchConnectorMetrics(forPanelWidth: Double(body.width))
        let view = MacMaxxingNotchPanelView(
            settings: settings,
            onRefresh: {}, onSettings: {}, onClose: {}, onQuit: {},
            onFilesDropped: { _ in }, onHoverChanged: { _ in },
            onWidgetVisibilityChanged: { _, _ in }, onWidgetSizeChanged: { _, _ in },
            onWidgetPlacementChanged: { _, _ in }, onOpenWidgetLibrary: { _ in },
            onSettingsSave: { _ in },
            dashboardPanelWidth: body.width,
            usesNotchConnector: true,
            reveal: NotchRevealModel()
        )
        let size: NSSize
        if settings.dashboardAppearance.liquidGlass.islandLayoutActive {
            let window = IslandLayoutMetrics.windowSize(gridSize: grid, connectorHeight: CGFloat(metrics.height))
            size = NSSize(width: window.width, height: window.height)
        } else {
            size = NSSize(width: body.width, height: body.height + CGFloat(metrics.height))
        }
        return try renderTestBitmap(AnyView(view), size: size, scale: 2)
    }

    private func writePreview(_ bitmap: NSBitmapImageRep, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Duvar kâğıdı benzeri zemin üstüne yerleştir.
        let size = bitmap.size
        let canvas = NSImage(size: NSSize(width: size.width + 40, height: size.height + 20))
        canvas.lockFocus()
        NSGradient(colors: [NSColor(red: 0.45, green: 0.58, blue: 0.78, alpha: 1), NSColor(red: 0.72, green: 0.42, blue: 0.62, alpha: 1)])?
            .draw(in: NSRect(origin: .zero, size: canvas.size), angle: 35)
        let overlay = NSImage(size: size)
        overlay.addRepresentation(bitmap)
        overlay.draw(
            in: NSRect(x: 20, y: 0, width: size.width, height: size.height),
            from: .zero, operation: .sourceOver, fraction: 1
        )
        canvas.unlockFocus()
        guard let tiff = canvas.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
        else { return }
        try png.write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
    }

    @MainActor
    func testFullPanelRendersEachTabAndClassicStaysUntouched() throws {
        let shared = IslandModel.shared
        let previousTab = shared.selectedTab
        defer { shared.selectedTab = previousTab }

        let islandSettings = settings(island: true)
        let grid = IslandLayoutMetrics.gridSize(settings: islandSettings)
        let connector = CGFloat(NotchPanelLayout.dashboardNotchConnectorMetrics(
            forPanelWidth: Double(IslandLayoutMetrics.windowBodySize(gridSize: grid).width)
        ).height)
        for scenario in try scenarios() {
            shared.resetMedia()
            shared.setLyricsForPreview(.idle, enabled: false)
            shared.ingestMedia(scenario.media, at: Date())
            shared.setPlaybackModesForPreview(scenario.modes)
            if let lyrics = scenario.lyrics { shared.setLyricsForPreview(lyrics) }
            shared.setCalendarState(scenario.calendar)
            shared.setShelfItems(scenario.shelf)
            shared.selectedTab = scenario.tab
            let bitmap = try renderPanel(islandSettings, solid: true)
            XCTAssertGreaterThan(bitmap.pixelsWide, 0)
            let body = shared.bodySize(gridSize: grid)
            let islandHeight = body.height + connector
            let flare = IslandShapeMetrics.flareRadius
            // Şekil yalnızca ada boyutunda çizilir; pencere payları şeffaf kalır.
            let islandRows = try XCTUnwrap(alphaBounds(bitmap, scale: 2, rows: 0..<Int(islandHeight - 1) * 2), scenario.name)
            XCTAssertEqual(islandRows.width, body.width + 2 * flare, accuracy: 3, scenario.name)
            XCTAssertEqual(islandRows.minY, 0, accuracy: 0.6, "\(scenario.name): üst kenar ekran tepesinde")
            // Sekme çubuğu adanın dışında: ada ile çubuk arasındaki boşluk satırları (gölge hariç) boş.
            let gapStart = Int((islandHeight + 1.5) * 2)
            let gapEnd = Int((islandHeight + IslandLayoutMetrics.tabBarGap - 1) * 2)
            XCTAssertNil(alphaBounds(bitmap, scale: 2, rows: gapStart..<gapEnd, threshold: 0.6), "\(scenario.name): boşluk dolu")
            let barRows = Int((islandHeight + IslandLayoutMetrics.tabBarGap + 2) * 2)..<Int((islandHeight + IslandLayoutMetrics.tabBarReserve - 2) * 2)
            let bar = try XCTUnwrap(alphaBounds(bitmap, scale: 2, rows: barRows, threshold: 0.6), "\(scenario.name): sekme çubuğu yok")
            XCTAssertEqual(bar.width, IslandTabBar.size.width, accuracy: 4, scenario.name)
            XCTAssertEqual(bar.midX, CGFloat(bitmap.pixelsWide) / 4, accuracy: 1.5, "\(scenario.name): çubuk ortada değil")
            // Pencerenin en altı (alt pay) şeffaf.
            XCTAssertNil(alphaBounds(bitmap, scale: 2, rows: (bitmap.pixelsHigh - 6)..<bitmap.pixelsHigh, threshold: 0.2), scenario.name)
            // Sol/sağ şeffaf pay.
            let all = try XCTUnwrap(alphaBounds(bitmap, scale: 2, threshold: 0.2))
            XCTAssertGreaterThanOrEqual(all.minX, 0)
            try writePreview(bitmap, name: "panel-\(scenario.name)")
        }

        shared.setLyricsForPreview(.idle, enabled: false)
        shared.setPlaybackModesForPreview(nil)
        shared.selectedTab = .widgets
        let widgets = try renderPanel(islandSettings, solid: true)
        let widgetBounds = try XCTUnwrap(alphaBounds(widgets, scale: 2, rows: 0..<Int(connector + grid.height - 1) * 2))
        XCTAssertGreaterThan(widgetBounds.width, grid.width - 4)
        try writePreview(widgets, name: "panel-widgetlar")

        // Cam açıkken de boş olmamalı.
        shared.selectedTab = .home
        shared.ingestMedia(playing(), at: Date())
        let glass = try renderPanel(islandSettings, solid: false)
        XCTAssertNotNil(alphaBounds(glass, scale: 2))
        try writePreview(glass, name: "panel-ana-cam")

        // Ada düzeni kapalıyken ızgara tam boyutta.
        let classic = try renderPanel(settings(island: false), solid: true)
        let classicBounds = try XCTUnwrap(alphaBounds(classic, scale: 2))
        XCTAssertGreaterThan(classicBounds.width, grid.width - 4)
    }
}
