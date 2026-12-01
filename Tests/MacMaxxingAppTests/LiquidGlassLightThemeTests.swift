import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import SwiftUI
import XCTest

/// Madde 30: Liquid Glass açıkken isteğe bağlı açık panel teması. Ekran dışı render NSVisualEffectView camını
/// çizemez (siyah verir); bu yüzden açık cam, temsili açık bir zeminle (gri 0,86 + açık tint) taklit edilir.
@MainActor
final class LiquidGlassLightThemeTests: LocalizedTestCase {
    // MARK: Model ve ayar

    func testPanelThemeResolutionAndDefaults() {
        XCTAssertEqual(LiquidGlassAppearance.default.panelTheme, .dark)
        XCTAssertFalse(LiquidGlassPanelTheme.dark.isLight(systemIsDark: false))
        XCTAssertTrue(LiquidGlassPanelTheme.light.isLight(systemIsDark: true))
        XCTAssertTrue(LiquidGlassPanelTheme.system.isLight(systemIsDark: false))
        XCTAssertFalse(LiquidGlassPanelTheme.system.isLight(systemIsDark: true))

        let light = LiquidGlassAppearance(isEnabled: true, panelTheme: .light)
        XCTAssertTrue(light.lightPanelActive(reduceTransparency: false, lowPowerMode: false, systemIsDark: true))
        // Düz siyah yüzeyde (saydamlık azaltıldı / düşük güç) açık tema uygulanmaz.
        XCTAssertFalse(light.lightPanelActive(reduceTransparency: true, lowPowerMode: false, systemIsDark: false))
        XCTAssertFalse(light.lightPanelActive(reduceTransparency: false, lowPowerMode: true, systemIsDark: false))
        XCTAssertFalse(LiquidGlassAppearance(isEnabled: false, panelTheme: .light)
            .lightPanelActive(reduceTransparency: false, lowPowerMode: false, systemIsDark: false))
        XCTAssertEqual(light.withPanelTheme(.system).panelTheme, .system)
    }

    private func renderGlass(_ material: LiquidGlassMaterial, light: Bool, connector: CGFloat, backdrop: Color) throws -> NSBitmapImageRep {
        try renderTestBitmap(AnyView(
            ZStack(alignment: .top) {
                backdrop
                LiquidGlassPanelBackground(
                    material: material, shape: AnyShape(Rectangle()), opacity: 1, connectorHeight: connector,
                    panelHeight: 230, visibleHeight: 230, edge: .none
                )
            }
            .environment(\.widgetPanelIsLight, light)
        ), size: NSSize(width: 660, height: 230), scale: 1)
    }

    /// Dört ayar kombinasyonu gözle ayırt edilir olmalı. Testte arka plan bulanıklığı çizilmez;
    /// ölçülen, yalnızca camın üstündeki tondur.
    @MainActor
    func testEveryMaterialAndThemeCombinationLooksDifferent() throws {
        let backdrop = Color(white: 0.5)
        func level(_ material: LiquidGlassMaterial, _ light: Bool) throws -> CGFloat {
            let image = try renderGlass(material, light: light, connector: 0, backdrop: backdrop)
            writePreview(image, name: "cam-\(material.rawValue)-\(light ? "acik" : "koyu")")
            return try XCTUnwrap(image.colorAt(x: 330, y: 120)?.usingColorSpace(.sRGB)).redComponent
        }
        let deepDark = try level(.deep, false), clearDark = try level(.clear, false)
        let deepLight = try level(.deep, true), clearLight = try level(.clear, true)
        XCTAssertGreaterThan(clearDark - deepDark, 0.12, "Koyu: Derin ve Şeffaf ayrılmalı")
        XCTAssertGreaterThan(deepLight - clearLight, 0.12, "Açık: Derin ve Şeffaf ayrılmalı")
        XCTAssertGreaterThan(deepLight - deepDark, 0.4, "Derin: Açık ve Koyu ayrılmalı")
        XCTAssertGreaterThan(clearLight - clearDark, 0.12, "Şeffaf: Açık ve Koyu ayrılmalı")
    }

    /// Şeffaf Cam'ın kırılması sistemin `glassBackground` filtresine dayanır ve bu genel bir API değildir.
    /// Yeni bir macOS anahtarları değiştirirse panel sıradan buzlu cama döner; bu test onu haber verir.
    @MainActor
    func testGlassFilterStillExposesTheTunedInputs() async throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Sistem camı macOS 26 gerektirir") }
        _ = NSApplication.shared
        let rect = NSRect(x: 200, y: 200, width: 500, height: 180)
        let host = NSView(frame: rect)
        host.wantsLayer = true
        let glass = NSGlassEffectView(frame: NSRect(origin: .zero, size: rect.size))
        glass.style = .clear
        glass.cornerRadius = 30
        host.addSubview(glass)
        let window = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(300))

        let layers = LiquidGlassRefraction.glassLayers(in: try XCTUnwrap(host.layer))
        let layer = try XCTUnwrap(layers.first, "Cam katmanı bulunamadı")
        // The private glass filter was tuned on macOS 27; earlier systems expose other inputs and the app
        // then keeps the system's default glass (`supports` is false), which is the intended fallback.
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 {
            throw XCTSkip("Cam filtresi ayarı macOS 27 için yapıldı; bu sistemde varsayılan cam kullanılır.")
        }
        XCTAssertTrue(LiquidGlassRefraction.supports(layer), "Filtre girdileri değişmiş")
        LiquidGlassRefraction.apply(to: layer)
        let wanted = LiquidGlassRefraction.values(for: layer.bounds.size)
        for (key, value) in wanted {
            let current = layer.value(forKeyPath: "filters.\(LiquidGlassRefraction.filterName).\(key)") as? NSNumber
            XCTAssertEqual(try XCTUnwrap(current, key).doubleValue, value, accuracy: 0.01, key)
        }
    }

    /// Açılışta cam katmanı değişir; hareket sürerken her turda taranmazsa yeni katman varsayılan camla kalır.
    func testGlassScanRunsEveryTurnWhileActive() {
        var schedule = LiquidGlassScanSchedule()
        schedule.markActive(at: 100)
        for step in 0..<10 {
            XCTAssertTrue(schedule.shouldScan(at: 100 + Double(step) * 0.01), "Hareket sırasında tarama atlanmamalı")
        }
    }

    /// Sakinleşince katman ağacı her turda gezilmez.
    func testGlassScanThrottlesWhenIdle() {
        var schedule = LiquidGlassScanSchedule()
        schedule.markActive(at: 100)
        let idle = 100 + LiquidGlassScanSchedule.activeDuration + 1
        XCTAssertTrue(schedule.shouldScan(at: idle))
        XCTAssertFalse(schedule.shouldScan(at: idle + 0.1))
        XCTAssertTrue(schedule.shouldScan(at: idle + LiquidGlassScanSchedule.idleInterval))
    }

    /// Hareket sürerken değerler kayıt öncesi aşamada bir kez daha yazılır; sakinken bu aşama kullanılmaz.
    func testGlassScheduleIsActiveOnlyAfterAChange() {
        var schedule = LiquidGlassScanSchedule()
        XCTAssertFalse(schedule.isActive(at: 100))
        schedule.markActive(at: 100)
        XCTAssertTrue(schedule.isActive(at: 100 + LiquidGlassScanSchedule.activeDuration - 0.01))
        XCTAssertFalse(schedule.isActive(at: 100 + LiquidGlassScanSchedule.activeDuration))
    }

    /// Sekme geçişinde sistem camı filtreyi yerleşim aşamasında sıfırlar; kayıt öncesi aşama olmadan cam
    /// hareket bitene dek derin görünür. Bir macOS sürümü seçiciyi kaldırırsa burada görülür.
    func testCommitPhaseHookRunsAfterLayoutAndBeforeSend() async {
        XCTAssertTrue(LiquidGlassCommitPhase.isAvailable, "addCommitHandler:forPhase: bu macOS'ta yok; sekme geçişinde cam derin kalır")
        let ran = expectation(description: "kayıt öncesi aşama")
        // Kanca kaydı olan bir işlemde çalışır; boş bir süreçte bekleyen işlem olmayabilir, o yüzden açıkça açılır.
        CATransaction.begin()
        let layer = CALayer()
        layer.opacity = 0.5
        let scheduled = LiquidGlassCommitPhase.beforeCommit { ran.fulfill() }
        CATransaction.commit()
        XCTAssertTrue(scheduled)
        await fulfillment(of: [ran], timeout: 2)
        _ = layer
    }

    /// Şeffaf Cam'ın kurulduğu şekil açılış ilerlemesine bağlı olmamalı; yoksa filtre her karede yenilenir.
    func testRestingIslandShapeDoesNotDependOnOpeningProgress() {
        let rect = CGRect(x: 0, y: 0, width: 760, height: 320)
        func shape(_ progress: CGFloat) -> NotchMorphShape {
            NotchMorphShape(
                progress: progress,
                collapsedSize: CGSize(width: 180, height: 32),
                connectorMetrics: nil,
                expandedSize: CGSize(width: 680, height: 230),
                hangsFromEdge: true
            )
        }
        XCTAssertEqual(shape(1).morphRect(in: rect).height, 230)
        XCTAssertLessThan(shape(0.2).morphRect(in: rect).height, shape(1).morphRect(in: rect).height)
    }

    /// Bant yüzeyin kısa kenarının yarısını aşarsa görüntü dalgalanır.
    @MainActor
    func testRefractionBandFitsSmallSurfaces() throws {
        for size in [CGSize(width: 300, height: 44), CGSize(width: 860, height: 72), CGSize(width: 860, height: 200), CGSize(width: 1_300, height: 400)] {
            let values = LiquidGlassRefraction.values(for: size)
            let band = try XCTUnwrap(values["inputInnerRefractionHeight"])
            XCTAssertLessThan(band, min(size.width, size.height) / 2, "\(size)")
            XCTAssertLessThan(try XCTUnwrap(values["inputInnerRefractionAmount"]), 0, "\(size)")
        }
    }

    /// "Cam yoğunluğu" %0 iken Derin Cam'ın arkasına örtücü katman girer; Şeffaf Cam'ı örtmemeli.
    @MainActor
    func testGlassDensitySettingNeverCoversClearGlass() throws {
        func level(_ material: LiquidGlassMaterial, opacity: Double) throws -> CGFloat {
            let image = try renderTestBitmap(AnyView(
                ZStack {
                    Color(white: 0.5)
                    LiquidGlassPanelBackground(
                        material: material, shape: AnyShape(Rectangle()), opacity: opacity, connectorHeight: 0,
                        panelHeight: 230, visibleHeight: 230, edge: .none
                    )
                }
                .environment(\.widgetPanelIsLight, true)
            ), size: NSSize(width: 660, height: 230), scale: 1)
            return try XCTUnwrap(image.colorAt(x: 330, y: 120)?.usingColorSpace(.sRGB)).redComponent
        }
        XCTAssertEqual(try level(.clear, opacity: 0), try level(.clear, opacity: 1), accuracy: 0.01)
        XCTAssertGreaterThan(try level(.deep, opacity: 0) - level(.deep, opacity: 1), 0.03)
    }

    /// Siyah yalnızca menü çubuğunun arkasındadır; altında cam tek tondur, geçiş ya da şerit oluşmaz.
    @MainActor
    func testGlassStartsRightBelowTheMenuBarWithoutAStrip() throws {
        let connector: CGFloat = 36
        for material in LiquidGlassMaterial.allCases {
            for light in [false, true] {
                let image = try renderGlass(material, light: light, connector: connector, backdrop: .white)
                let top = try XCTUnwrap(image.colorAt(x: 330, y: 4)?.usingColorSpace(.sRGB))
                XCTAssertLessThan(top.redComponent, 0.02, "\(material): menü çubuğu arkası siyah")
                let below = try XCTUnwrap(image.colorAt(x: 330, y: Int(connector) + 2)?.usingColorSpace(.sRGB))
                let bottom = try XCTUnwrap(image.colorAt(x: 330, y: image.pixelsHigh - 4)?.usingColorSpace(.sRGB))
                XCTAssertEqual(below.redComponent, bottom.redComponent, accuracy: 0.01, "\(material): cam tek tonda başlamalı")
            }
        }
    }

    // MARK: Koyu piksel piksel aynı, açık okunur

    private func rgba(_ color: Color) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
        let c = NSColor(color).usingColorSpace(.sRGB) ?? .clear
        return (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
    }

    func testDarkInkIsExactlyWhiteAndLightInkIsReadable() {
        for alpha in [0.04, 0.12, 0.42, 0.6, 0.96] {
            let dark = rgba(WidgetInk.color(alpha, isLight: false))
            let reference = rgba(Color.white.opacity(alpha))
            XCTAssertEqual(dark.0, reference.0, accuracy: 0.0001)
            XCTAssertEqual(dark.3, reference.3, accuracy: 0.0001)
        }
        // Birincil metin (0,96) açık yüzeyde >= 4,5:1.
        for backdrop in [0.80, 0.86, 0.95] {
            XCTAssertGreaterThanOrEqual(
                Self.contrast(ink: WidgetInk.color(0.96, isLight: true), onGray: backdrop), 4.5, "birincil \(backdrop)")
            XCTAssertGreaterThanOrEqual(
                Self.contrast(ink: WidgetInk.color(0.60, isLight: true), onGray: backdrop), 3.0, "ikincil \(backdrop)")
        }
    }

    static func luminance(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGFloat {
        func lin(_ c: CGFloat) -> CGFloat { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    static func contrast(ink: Color, onGray gray: CGFloat) -> CGFloat {
        let c = NSColor(ink).usingColorSpace(.sRGB) ?? .black
        let a = c.alphaComponent
        let blended = (c.redComponent * a + gray * (1 - a), c.greenComponent * a + gray * (1 - a), c.blueComponent * a + gray * (1 - a))
        let l1 = luminance(gray, gray, gray)
        let l2 = luminance(blended.0, blended.1, blended.2)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    // MARK: Render yardımcıları

    private static let backdropGray: CGFloat = 0.88

    private func previewDirectory() -> URL? {
        ProcessInfo.processInfo.environment["MACMAXXING_LIGHT_PREVIEW_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    private func writePreview(_ bitmap: NSBitmapImageRep, name: String) {
        guard let directory = previewDirectory() else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? bitmap.representation(using: .png, properties: [:])?
            .write(to: directory.appendingPathComponent("\(name).png"))
    }

    /// En koyu opak pikselin zemine karşı kontrastı; bulunmazsa 0.
    private func darkestContrast(_ bitmap: NSBitmapImageRep, backdrop: CGFloat, rows: Range<Int>? = nil) -> CGFloat {
        let lb = Self.luminance(backdrop, backdrop, backdrop)
        var darkest: CGFloat = 1
        for y in (rows ?? 0..<bitmap.pixelsHigh) {
            for x in 0..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.97 else { continue }
                darkest = min(darkest, Self.luminance(c.redComponent, c.greenComponent, c.blueComponent))
            }
        }
        return (lb + 0.05) / (darkest + 0.05)
    }

    private var lightGlassSim: some View {
        ZStack {
            Color(white: Self.backdropGray)
            Color.white.opacity(0.34)
        }
    }

    // MARK: Ada sekmeleri

    private func playing(state: NowPlayingState = .playing) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: state, title: "Blinding Lights", artist: "The Weeknd", appName: "Music",
            albumTitle: "After Hours", artworkData: nil, elapsedTime: 84, duration: 200,
            queueItems: [
                NowPlayingQueueItem(id: "1", title: "Save Your Tears", artist: "The Weeknd", duration: 215),
                NowPlayingQueueItem(id: "2", title: "In Your Eyes", artist: "The Weeknd", duration: 237)
            ]
        )
    }

    private func calendarState() -> IslandCalendarState {
        let now = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()
        func event(_ title: String, _ hour: Int, _ hex: String) -> CalendarEvent {
            let start = Calendar.current.date(bySettingHour: hour, minute: 30, second: 0, of: now) ?? now
            return CalendarEvent(title: title, timeRange: "", startDate: start, endDate: start.addingTimeInterval(3600), calendarColorHex: hex)
        }
        let snapshot = CalendarSnapshot(status: .available, events: [], meetingEvents: [
            event("Tasarım gözden geçirme", 9, "FF9F0A"), event("Haftalık eşitleme", 11, "30D158")
        ])
        return IslandModel.calendarState(from: snapshot, now: now, calendar: .current)
    }

    func testIslandTabsRenderReadableInLightTheme() throws {
        let grid = CGSize(width: 1_090, height: 330)
        let shelf = [
            FileShelfItem(name: "Rapor.pdf", path: "/tmp/macmaxxing-light-missing/Rapor.pdf"),
            FileShelfItem(name: "apple.com", path: "https://apple.com", kind: .link),
            FileShelfItem(name: "Toplantı notu", path: "Toplantı notu", kind: .text)
        ]
        let cases: [(String, IslandTab, NowPlayingSnapshot?, [FileShelfItem])] = [
            ("ana", .home, playing(), []), ("ana-bos", .home, nil, []),
            ("medya", .media, playing(), []), ("raf", .shelf, nil, shelf), ("raf-bos", .shelf, nil, [])
        ]
        for (name, tab, media, items) in cases {
            let model = IslandModel(dataSource: IslandDataSource(
                readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
                sendCommand: { _, _ in }, seek: { _, _ in }
            ))
            model.setLyricsForPreview(.idle, enabled: false)
            model.ingestMedia(media, at: Date())
            model.setCalendarState(calendarState())
            model.setShelfItems(items)
            model.selectedTab = tab
            let body = model.bodySize(gridSize: grid)
            let size = NSSize(width: body.width, height: body.height)
            let content = IslandLayoutView(model: model, gridSize: grid, connectorHeight: 0) { Color.clear }
            func render(light: Bool) throws -> NSBitmapImageRep {
                try renderTestBitmap(AnyView(
                    ZStack(alignment: .top) {
                        light ? AnyView(lightGlassSim) : AnyView(Color.black)
                        content
                    }
                    .environment(\.widgetPanelIsLight, light)
                    .environment(\.colorScheme, light ? .light : .dark)
                ), size: size, scale: 2)
            }
            let light = try render(light: true)
            writePreview(light, name: "ada-\(name)-acik")
            // En koyu piksel (metin) zeminle >= 4,5:1.
            let rows = 0..<light.pixelsHigh
            XCTAssertGreaterThanOrEqual(darkestContrast(light, backdrop: Self.backdropGray, rows: rows), 4.5, "\(name): birincil metin kontrastı")
            // Koyu görünüm: içerikte hâlâ açık (beyaz) metin var, koyu mürekkep yok.
            let dark = try render(light: false)
            writePreview(dark, name: "ada-\(name)-koyu")
            var bright = 0
            for y in stride(from: rows.lowerBound, to: dark.pixelsHigh, by: 2) {
                for x in stride(from: 0, to: dark.pixelsWide, by: 2) {
                    if let c = dark.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.9,
                       Self.luminance(c.redComponent, c.greenComponent, c.blueComponent) > 0.6 { bright += 1 }
                }
            }
            XCTAssertGreaterThan(bright, 20, "\(name): koyu görünümde açık metin çizilmeli")
        }
    }

    // MARK: Paketler (ComponentKit)

    func testRepresentativePackagesRenderReadableInLightTheme() throws {
        for id in ["system-health", "media", "current-power", "weather", "file-shelf", "internet-health"] {
            let fullID = "app.macmaxxing.\(id)"
            let envelope = try PackageTestSupport.envelope(fullID)
            let states = try PackageTestSupport.states(fullID)
            for size in [AppWidgetSize.twoByThree, .twoByFour] {
                for stateName in ["full", "longText"] {
                    let model = PackageTestSupport.model(envelope, state: states[stateName] ?? .object([:]))
                    let frame = PackageTestSupport.frameSize(for: size)
                    let image = try renderTestBitmap(AnyView(
                        ZStack {
                            Color(white: Self.backdropGray)
                            PackageWidgetTile(model: model, size: size, surface: .card, onAction: { _, _ in }, onOpenDetails: {})
                                .padding(6)
                        }
                        .environment(\.colorScheme, .light)
                        .environment(\.widgetPanelIsLight, true)
                        .environment(\.widgetCardSurfaceStyle, .glass)
                    ), size: NSSize(width: frame.width + 12, height: frame.height + 12))
                    writePreview(image, name: "\(id)-\(size.rawValue)-\(stateName)-acik")
                    // Kart yüzeyi ~0,94 açıklıkta; en koyu piksel (birincil metin) ile >= 4,5:1.
                    XCTAssertGreaterThanOrEqual(
                        darkestContrast(image, backdrop: 0.94), 4.5, "\(id) \(size.rawValue) \(stateName): kontrast")
                }
            }
        }
    }
}
