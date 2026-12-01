import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

/// Özelleştirilebilir Ana sekme: 4 birim kuralları, kalıcılık ve gerçek ölçülerde taşmasız render.
final class IslandHomeLayoutTests: LocalizedTestCase {
    private let weather = WidgetPackageID(rawValue: "com.example.home-weather")
    private let focus = WidgetPackageID(rawValue: "com.example.home-focus")

    private func item(_ kind: IslandHomeKind, _ size: IslandHomeSize) -> IslandHomeItem {
        IslandHomeItem(kind: kind, size: size)
    }

    // MARK: Kurallar

    func testDefaultLayoutIsTodaysPlayerAndCalendar() {
        let layout = IslandHomeLayout.default
        XCTAssertEqual(layout.items.map(\.kind), [.player, .calendar])
        XCTAssertEqual(layout.usedUnits, IslandHomeLayout.totalUnits)
        XCTAssertTrue(layout.isDefault)
        XCTAssertFalse(layout.canAddItem)
        let frames = layout.frames(width: 620)
        XCTAssertEqual(frames[1].width, IslandLayoutMetrics.calendarWidth, "takvim bugünkü gibi 232 pt")
        XCTAssertEqual(frames[1].maxX, 620, accuracy: 0.01)
    }

    func testUnitRulesAndLimits() throws {
        var layout = IslandHomeLayout.default
        XCTAssertNil(layout.adding(.package(weather)), "satır dolu")
        layout = try XCTUnwrap(layout.resizing(.calendar, to: .small))
        XCTAssertEqual(layout.freeUnits, 1)
        layout = try XCTUnwrap(layout.adding(.package(weather)))
        XCTAssertEqual(layout.items.last?.size, .small)
        XCTAssertEqual(layout.freeUnits, 0)
        XCTAssertFalse(layout.canResize(.calendar, to: .wide), "yer yok")
        XCTAssertNil(layout.adding(.package(focus)))
        layout = try XCTUnwrap(layout.resizing(.player, to: .small))
        layout = try XCTUnwrap(layout.adding(.package(focus)))
        XCTAssertEqual(layout.items.count, 4)
        XCTAssertEqual(layout.usedUnits, 4)
        XCTAssertFalse(layout.canAddItem, "en çok 4 öğe")
        XCTAssertNil(layout.adding(.package(WidgetPackageID(rawValue: "x.y"))))
        // Aynı widget iki kez eklenmez, son öğe silinmez.
        XCTAssertNil(IslandHomeLayout(items: [item(.player, .small)]).removing(.player))
        XCTAssertNil(layout.removing(.package(WidgetPackageID(rawValue: "yok"))))
        // Taşan, yinelenen ya da boş listeler düzeltilir.
        let messy = IslandHomeLayout(items: [
            item(.player, .wide), item(.player, .small), item(.calendar, .wide),
            item(.package(weather), .wide), item(.package(focus), .small)
        ])
        XCTAssertEqual(messy.items.map(\.kind), [.player, .calendar])
        XCTAssertEqual(IslandHomeLayout(items: []), .default)
        // Sıralama.
        let moved = layout.moving(.package(focus), toIndex: 0)
        XCTAssertEqual(moved.items.first?.kind, .package(focus))
        XCTAssertEqual(moved.items.count, 4)
    }

    func testFramesStayInsideRowAndDoNotOverlap() {
        let layouts: [IslandHomeLayout] = [
            .default,
            IslandHomeLayout(items: [item(.player, .wide), item(.package(weather), .small), item(.package(focus), .small)]),
            IslandHomeLayout(items: [item(.calendar, .small), item(.package(weather), .wide), item(.player, .small)]),
            IslandHomeLayout(items: [item(.player, .small), item(.calendar, .small), item(.package(weather), .small), item(.package(focus), .small)]),
            IslandHomeLayout(items: [item(.package(weather), .wide)])
        ]
        for layout in layouts {
            for (name, frames) in [("normal", layout.frames(width: 620)), ("düzenleme", layout.editFrames(width: 620))] {
                XCTAssertEqual(frames.count, layout.items.count)
                var previousMax: CGFloat = -1
                for frame in frames {
                    XCTAssertGreaterThan(frame.width, 100, "\(name) karo çok dar")
                    XCTAssertGreaterThanOrEqual(frame.minX, previousMax, "\(name) üst üste biniyor")
                    previousMax = frame.maxX
                }
                XCTAssertLessThanOrEqual(previousMax, 620.01, name)
            }
            if let add = layout.addTileFrame(width: 620) {
                XCTAssertLessThanOrEqual(add.maxX, 620.01)
                XCTAssertGreaterThanOrEqual(add.minX, layout.editFrames(width: 620).last?.maxX ?? 0)
            }
        }
    }

    func testEveryLayoutFitsTheWindowHeight() {
        let grid = CGSize(width: 1_090, height: 330)
        let window = IslandLayoutMetrics.windowBodySize(gridSize: grid)
        let layouts: [IslandHomeLayout] = [
            .default,
            IslandHomeLayout(items: [item(.player, .wide), item(.package(weather), .small), item(.package(focus), .small)]),
            IslandHomeLayout(items: [item(.package(weather), .small), item(.package(focus), .small), item(.calendar, .wide)])
        ]
        for layout in layouts {
            for hint in [IslandContentHint.tallest, IslandContentHint(hasMedia: false, calendar: .month)] {
                var hint = hint
                hint.home = layout
                let body = IslandLayoutMetrics.bodySize(for: .home, gridSize: grid, content: hint)
                XCTAssertEqual(body.width, IslandLayoutMetrics.compactWidth)
                XCTAssertLessThanOrEqual(body.height, window.height)
            }
        }
        // Varsayılan düzen bugünkü yüksekliği korur.
        let playing = IslandContentHint(hasMedia: true, calendar: .list(rows: 3))
        XCTAssertEqual(IslandLayoutMetrics.bodySize(for: .home, gridSize: grid, content: playing).height, 170)
    }

    // MARK: Kalıcılık

    @MainActor
    func testPersistenceRoundTrip() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: UUID().uuidString))
        let store = SettingsStore(defaults: defaults)
        XCTAssertEqual(store.loadHomeLayout(), .default)

        let custom = IslandHomeLayout(items: [
            item(.package(weather), .small), item(.player, .wide), item(.calendar, .small)
        ])
        store.saveHomeLayout(custom)
        let reloaded = SettingsStore(defaults: defaults).loadHomeLayout()
        XCTAssertEqual(reloaded, custom)
        XCTAssertEqual(reloaded.items.map(\.size), [.small, .wide, .small])

        // Varsayılana dönmek kaydı siler.
        store.saveHomeLayout(.default)
        XCTAssertNil(defaults.data(forKey: "islandHomeLayout"))
        XCTAssertEqual(store.loadHomeLayout(), .default)

        // Bozuk veri varsayılana döner; bilinmeyen tek öğe diğerlerini düşürmez.
        defaults.set(Data("bozuk".utf8), forKey: "islandHomeLayout")
        XCTAssertEqual(store.loadHomeLayout(), .default)
        let partial = #"[{"kind":"gelecek-ogesi","size":"wide"},{"kind":"calendar","size":"wide"}]"#
        defaults.set(Data(partial.utf8), forKey: "islandHomeLayout")
        XCTAssertEqual(store.loadHomeLayout().items.map(\.kind), [.calendar])
    }

    @MainActor
    func testModelPersistsEditsAndNotifiesHost() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: UUID().uuidString))
        let store = SettingsStore(defaults: defaults)
        let model = IslandModel(homeStore: store)
        var notified = 0
        model.onHomeLayoutChanged = { notified += 1 }
        model.toggleHomeSize(.calendar)
        model.addHomeItem(.package(weather))
        XCTAssertEqual(notified, 2)
        XCTAssertEqual(store.loadHomeLayout(), model.homeLayout)
        XCTAssertEqual(IslandModel(homeStore: store).homeLayout, model.homeLayout)
        model.beginEditingHome()
        XCTAssertTrue(model.isEditingHome)
        model.setPanelVisible(true)
        model.setPanelVisible(false)
        XCTAssertFalse(model.isEditingHome, "panel kapanınca düzenleme biter")
    }

    // MARK: Render

    private func envelope(_ id: WidgetPackageID) -> InstalledPackageRecord {
        PackageWidgetTestFixture.record(PackageWidgetTestFixture.envelope(id: id))
    }

    @MainActor
    private func makeModel(_ layout: IslandHomeLayout, editing: Bool) -> IslandModel {
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.setLyricsForPreview(.idle, enabled: false)
        let now = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
        func event(_ title: String, _ hour: Int, _ hex: String) -> CalendarEvent {
            let start = Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: now) ?? now
            return CalendarEvent(title: title, timeRange: "", startDate: start, endDate: start.addingTimeInterval(3600), calendarColorHex: hex)
        }
        model.ingestMedia(NowPlayingSnapshot(
            state: .playing, title: "Blinding Lights", artist: "The Weeknd", appName: "Music",
            albumTitle: "After Hours", artworkData: nil, elapsedTime: 84, duration: 200, queueItems: []
        ), at: Date())
        model.setCalendarState(IslandModel.calendarState(from: CalendarSnapshot(status: .available, events: [], meetingEvents: [
            event("Tasarım gözden geçirme", 9, "FF9F0A"), event("Haftalık eşitleme toplantısı", 11, "30D158"),
            event("Ali ile birebir görüşme", 14, "0A84FF")
        ]), now: now))
        model.setHomeLayout(layout)
        model.selectedTab = .home
        model.setHomeEditingForPreview(editing)
        return model
    }

    private func writePreview(_ bitmap: NSBitmapImageRep, name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] else { return }
        let directory = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
    }

    private func alphaBounds(_ bitmap: NSBitmapImageRep, scale: CGFloat, threshold: CGFloat = 0.5) -> CGRect? {
        var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > threshold {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= 0 else { return nil }
        return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                      width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
    }

    @MainActor
    func testDefaultAndCustomLayoutsRenderWithoutOverflow() async throws {
        let host = PackageWidgetHost(
            registry: WidgetCapabilityRegistry(),
            permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
            storage: PackageWidgetStorage(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("IslandHome-\(UUID().uuidString)")),
            languages: { ["tr"] }
        )
        let home = DashboardPage(
            id: IslandHomeLayout.hostPageID, name: "Ana ekran",
            visibleWidgets: [.package(weather), .package(focus)], widgetSizes: [:], widgetPlacements: [:],
            canvasSize: AppSettings.defaultCanvasSize
        )
        host.sync(pages: [home], records: [envelope(weather), envelope(focus)], settings: [:])
        let weatherInstance = WidgetInstanceID(pageID: IslandHomeLayout.hostPageID, widget: .package(weather))
        let deadline = Date().addingTimeInterval(5)
        while host.tiles[weatherInstance]?.state["summary"] == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        defer { host.stopAll() }

        let scenarios: [(String, IslandHomeLayout, Bool)] = [
            ("varsayilan", .default, false),
            ("oynatici-hava-odak", IslandHomeLayout(items: [item(.player, .wide), item(.package(weather), .small), item(.package(focus), .small)]), false),
            ("takvim-hava-genis", IslandHomeLayout(items: [item(.calendar, .small), item(.package(weather), .wide), item(.player, .small)]), false),
            ("dortlu", IslandHomeLayout(items: [item(.player, .small), item(.calendar, .small), item(.package(weather), .small), item(.package(focus), .small)]), false),
            ("duzenleme-varsayilan", .default, true),
            ("duzenleme-uclu", IslandHomeLayout(items: [item(.player, .wide), item(.package(weather), .small)]), true)
        ]
        let grid = CGSize(width: 1_090, height: 330)
        let connector: CGFloat = 36
        for (name, layout, editing) in scenarios {
            let model = makeModel(layout, editing: editing)
            let body = model.bodySize(gridSize: grid)
            let size = NSSize(width: body.width, height: body.height + connector)
            let view = IslandLayoutView(model: model, gridSize: grid, connectorHeight: connector) { Color.clear }
                .environment(\.packageWidgetHost, host)
                .environment(\.colorScheme, .dark)
                .background(Color(white: 0.12))
            let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2)
            try writePreview(bitmap, name: "home-\(name)")

            // Zemin opak olduğundan dışarıdan sınır denetimi: yeniden, zeminsiz çizim.
            let bare = IslandLayoutView(model: model, gridSize: grid, connectorHeight: connector) { Color.clear }
                .environment(\.packageWidgetHost, host)
                .environment(\.colorScheme, .dark)
            let content = try renderTestBitmap(AnyView(bare), size: size, scale: 2)
            let bounds = try XCTUnwrap(alphaBounds(content, scale: 2), "\(name) boş")
            let pad = IslandLayoutMetrics.outerPadding
            XCTAssertGreaterThanOrEqual(bounds.minX, pad - 2, "\(name) soldan taşıyor")
            XCTAssertLessThanOrEqual(bounds.maxX, size.width - pad + 2, "\(name) sağdan taşıyor")
            XCTAssertLessThanOrEqual(bounds.maxY, size.height - pad + 2, "\(name) alttan taşıyor")
            if !editing {
                XCTAssertGreaterThanOrEqual(bounds.minY, connector + pad - 2, "\(name) üstten taşıyor")
            }
        }
    }


    // MARK: Widget seçici

    private func pickerChoices(_ count: Int) -> [IslandHomePicker.Choice] {
        let names = ["Hava Durumu", "Odak Zamanlayıcı", "GitHub Merkezi", "Güç Merkezi", "Ekran Görüntüsü Rafı", "Çok uzun bir widget adı burada kesilmeli"]
        return (0..<count).map {
            IslandHomePicker.Choice(kind: .package(WidgetPackageID(rawValue: "com.example.p\($0)")), title: names[$0 % names.count], symbol: "square.grid.2x2")
        }
    }

    /// Boş, az, tam ve taşan listeler koyu ve açık yüzeyde: seçim adımının gerçek ölçüsü.
    @MainActor
    func testPickerRendersEveryListLengthAtTheRealRowSize() throws {
        _ = NSApplication.shared
        let width = IslandLayoutMetrics.compactWidth - 2 * IslandLayoutMetrics.outerPadding
        let height = IslandHomeLayout.default.contentHeight(IslandContentHint(hasMedia: true, calendar: .list(rows: 3)))
        for count in [0, 3, 8, 14] {
            for light in [false, true] {
                let view = IslandHomePicker(choices: pickerChoices(count), width: width, height: height) { _ in }
                    .padding(IslandLayoutMetrics.outerPadding)
                    .background(light ? Color(white: 0.88) : Color.black)
                    .environment(\.widgetPanelIsLight, light)
                let size = NSSize(width: width + 40, height: height + 40)
                let image = try renderTestBitmap(AnyView(view), size: size)
                XCTAssertEqual(image.pixelsWide, Int(size.width * 2))
                if let output = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: output, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(image.representation(using: .png, properties: [:]))
                        .write(to: directory.appendingPathComponent("picker-\(count)-\(light ? "acik" : "koyu").png"))
                }
            }
        }
    }

    /// Seçici satırın yerini alır: düzenleme başlığı geri düğmesine dönüşür, arkada kart kalmaz.
    @MainActor
    func testPickerStepReplacesTheRowInsteadOfCoveringIt() throws {
        _ = NSApplication.shared
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        model.setHomeEditingForPreview(true)
        let size = NSSize(width: IslandLayoutMetrics.compactWidth, height: 240)
        func render(_ showsPicker: Bool) throws -> NSBitmapImageRep {
            try renderTestBitmap(AnyView(
                IslandHomeGridView(model: model, showsPicker: showsPicker)
                    .padding(IslandLayoutMetrics.outerPadding)
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .background(Color.black)
            ), size: size)
        }
        let picking = try render(true)
        if let output = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: output, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(picking.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("picker-adim.png"))
            try XCTUnwrap(try render(false).representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("picker-duzenleme.png"))
        }
        // Varsayılan düzenin kart çerçeveleri seçim adımında çizilmez: satırın ortası boş kalır.
        var lit = 0
        for y in stride(from: picking.pixelsHigh / 2, to: picking.pixelsHigh / 2 + 80, by: 2) {
            for x in stride(from: 80, to: picking.pixelsWide - 80, by: 4) {
                if let c = picking.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.3 { lit += 1 }
            }
        }
        XCTAssertLessThan(lit, 40, "Seçim adımında arkadaki kartlar görünmemeli")
    }

    // MARK: Boş medya

    // MARK: Düzenleme anlaşılırlığı

    /// Satır doluyken ekleme karosu yoktur: yönerge ne yapılacağını söylemeli.
    func testEditingHintExplainsAFullRow() {
        let full = IslandHomeLayout.default
        XCTAssertFalse(full.canAddItem)
        XCTAssertNil(full.addTileFrame(width: 620))
        XCTAssertEqual(IslandHomeGridView.editingHint(for: full), "Satır dolu. Eklemek için bir widget'ı küçült veya kaldır.")
        let open = IslandHomeLayout(items: [IslandHomeItem(kind: .player, size: .small), IslandHomeItem(kind: .calendar, size: .small)])
        XCTAssertTrue(open.canAddItem)
        XCTAssertEqual(IslandHomeGridView.editingHint(for: open), "Sürükleyerek sırala")
        XCTAssertEqual(IslandHomeGridView.freeSlotsLabel(open.freeUnits), "2 boş yer")
    }

    /// Dolu, boş yerli ve seçim adımı; koyu ve açık yüzeyde.
    @MainActor
    func testEditingModeRendersInBothThemes() throws {
        _ = NSApplication.shared
        let layouts: [(String, IslandHomeLayout)] = [
            ("dolu", .default),
            ("iki-bos", IslandHomeLayout(items: [IslandHomeItem(kind: .player, size: .small), IslandHomeItem(kind: .calendar, size: .small)])),
            ("uc-bos", IslandHomeLayout(items: [IslandHomeItem(kind: .player, size: .small)])),
        ]
        let size = NSSize(width: IslandLayoutMetrics.compactWidth, height: 200)
        for (name, layout) in layouts {
            for light in [false, true] {
                let model = IslandModel(dataSource: IslandDataSource(
                    readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
                    sendCommand: { _, _ in }, seek: { _, _ in }
                ))
                model.setHomeLayout(layout)
                model.setHomeEditingForPreview(true)
                let image = try renderTestBitmap(AnyView(
                    IslandHomeGridView(model: model)
                        .padding(IslandLayoutMetrics.outerPadding)
                        .frame(width: size.width, height: size.height, alignment: .topLeading)
                        .background(light ? Color(white: 0.9) : Color.black)
                        .environment(\.widgetPanelIsLight, light)
                ), size: size)
                XCTAssertEqual(image.pixelsWide, Int(size.width * 2))
                if let output = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: output, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(image.representation(using: .png, properties: [:]))
                        .write(to: directory.appendingPathComponent("duzenle-\(name)-\(light ? "acik" : "koyu").png"))
                }
            }
        }
    }

    // MARK: Paket karosu tarif seçimi

    /// Küçük ada karosu (146 pt kare) 1x1 yerine karoyu dolduran 2x2 tarifini %85 ölçekle alır;
    /// geniş karo 4x2'yi seçer. Paket yalnızca 1x1 sunuyorsa o kalır ve büyütülmez.
    func testPackageTilePrefersTheRecipeThatFillsTheTile() {
        let all = AppWidgetSize.allCases
        let side = IslandLayoutMetrics.homePackageHeight
        let unit = IslandHomeLayout.editUnitWidth(width: 620)
        XCTAssertEqual(unit, side, accuracy: 0.01, "düzenleme ızgarasının birimi karo yüksekliğine eşit (kare karo)")

        let small = IslandHomePackageTile.fit(allowed: all, width: unit, height: side)
        XCTAssertEqual(small.size, .twoByTwo)
        XCTAssertEqual(small.scale, 146 / 171, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(small.scale, IslandHomePackageTile.minimumScale)

        let wide = IslandHomePackageTile.fit(allowed: all, width: unit * 2 + IslandHomeLayout.gap, height: side)
        XCTAssertEqual(wide.size, .fourByTwo)
        XCTAssertGreaterThanOrEqual(wide.scale, IslandHomePackageTile.minimumScale)

        let only = IslandHomePackageTile.fit(allowed: [.oneByOne], width: unit, height: side)
        XCTAssertEqual(only.size, .oneByOne)
        XCTAssertEqual(only.scale, 1)

        let tall = IslandHomePackageTile.fit(allowed: [.oneByOne, .twoByFour, .fourByFour], width: unit, height: side)
        XCTAssertEqual(tall.size, .oneByOne, "yarıdan fazla küçülecek tarifler yerine okunur 1x1 kalır")
    }

    /// Ada ana ekranındaki paket karoları, ayarlardaki widget özelleştirmelerini (renk, opaklık) dashboard'daki
    /// kartlarla aynı şekilde okur; ortamdaki `dashboardWidgetPreferences` sözlüğü tek kaynaktır.
    @MainActor
    func testHomePackageTileHonoursWidgetAppearancePreferences() throws {
        let side = IslandLayoutMetrics.homePackageHeight
        let size = NSSize(width: side, height: side)
        func surfacePixel(_ preferences: WidgetPreferences) throws -> NSColor {
            let view = IslandHomePackageTile(packageID: weather, width: side, height: side)
                .environment(\.dashboardWidgetPreferences, [.package(weather): preferences])
                .environment(\.colorScheme, .dark)
            let image = try renderTestBitmap(AnyView(view), size: size, scale: 2)
            // Sol iç boşlukta, dikey ortada yalnızca kart yüzeyi çizilir.
            let color = image.colorAt(x: 6, y: Int(size.height))
            return try XCTUnwrap(color?.usingColorSpace(.deviceRGB))
        }

        var red = WidgetPreferences()
        red.textOptions[WidgetAppearancePreferences.surfaceColorKey] = "FF0000"
        let opaque = try surfacePixel(red)
        XCTAssertGreaterThan(opaque.redComponent, 0.8, "karo yüzeyi widget'ın kendi rengini kullanır")
        XCTAssertLessThan(opaque.greenComponent, 0.2)
        XCTAssertGreaterThan(opaque.alphaComponent, 0.9)

        var faded = red
        faded.integerOptions[WidgetAppearancePreferences.opacityPercentageKey] = 0
        XCTAssertLessThan(try surfacePixel(faded).alphaComponent, 0.1, "opaklık %0 yüzeyi gizler")
    }

    /// Ayarlardaki "Tüm widgetların opaklığı" bütün dashboard sayfalarındaki ve ada ana ekranındaki paket
    /// widgetlara yazar; yerleşik widgetlar ve yinelenen kayıtlar dışarıda kalır, sıra korunur.
    func testBulkAppearanceCoversEveryPageAndTheIslandHome() {
        let traffic = WidgetPackageID(rawValue: "com.example.app-traffic")
        let first = DashboardPage(
            id: UUID(), name: "1", visibleWidgets: [.package(weather), .package(focus)],
            widgetSizes: [:], widgetPlacements: [:], canvasSize: AppSettings.defaultCanvasSize
        )
        let second = DashboardPage(
            id: UUID(), name: "2", visibleWidgets: [.package(focus), .package(traffic)],
            widgetSizes: [:], widgetPlacements: [:], canvasSize: AppSettings.defaultCanvasSize
        )
        let home = IslandHomeLayout(items: [item(.player, .small), item(.package(traffic), .small), item(.package(weather), .wide)])
        XCTAssertEqual(
            SettingsPanelView.bulkAppearanceWidgets(pages: [first, second], islandHome: home),
            [.package(weather), .package(focus), .package(traffic)]
        )
        // Ada ana ekranı dashboard'da olmayan bir paket taşıyorsa o da kapsama girer.
        let onlyHome = IslandHomeLayout(items: [item(.player, .wide), item(.package(traffic), .small)])
        XCTAssertEqual(SettingsPanelView.bulkAppearanceWidgets(pages: [first], islandHome: onlyHome), [.package(weather), .package(focus), .package(traffic)])
        XCTAssertEqual(SettingsPanelView.bulkAppearanceWidgets(pages: [], islandHome: .default), [])
    }

    /// Çalan bir şey yokken çalışmayan oynatma denetimleri çizilmez; her karo genişliğinde başlık okunur.
    @MainActor
    func testIdlePlayerFitsEveryTileWidth() throws {
        _ = NSApplication.shared
        let model = IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
        for width: CGFloat in [620, 300, 200, 140] {
            let view = IslandHomeCompactPlayer(model: model).frame(width: width)
            let fitting = NSHostingView(rootView: view).fittingSize
            XCTAssertLessThanOrEqual(fitting.height, IslandLayoutMetrics.homeIdleArtwork, "\(width)")
            XCTAssertLessThanOrEqual(fitting.width, width, "\(width)")
        }
    }
}
