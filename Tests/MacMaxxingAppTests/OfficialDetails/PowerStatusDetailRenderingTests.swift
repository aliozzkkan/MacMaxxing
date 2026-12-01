import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Renders the restored Power Center, App Power, System Controls, Device Batteries, Time Machine,
/// Local Servers and Internet Health details at the real `NotchPanelLayout.dashboardPopupHeight`
/// and the popup's 600 pt width, in filled, loading, unavailable and long-text states, inside the
/// chrome the old built-in detail popup drew. A failing fit or an edge-touching content pixel
/// means clipped or overflowing content.
@MainActor
final class PowerStatusDetailRenderingTests: LocalizedTestCase {
    static let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
    static let longText = String(repeating: " çok uzun ayrıntı metni", count: 8)

    private static let defaultEntry = OfficialDetailEntry(make: { _ in AnyView(EmptyView()) })
    private static let flushEntry = OfficialDetailEntry(contentInset: 0, make: { _ in AnyView(EmptyView()) })

    // MARK: Power Center

    private static func powerHistory() -> PowerHistory.NormalizedPoints {
        var history = PowerHistory(capacity: 24)
        for index in 0..<24 {
            history.add(PowerHistory.Sample(
                incomingWatts: 30 + Double(index % 5) * 4,
                systemLoadWatts: 12 + Double(index % 7) * 3,
                batteryWatts: 18 - Double(index % 6) * 2
            ))
        }
        return history.normalizedPoints()
    }

    private static func powerHero(suffix: String = "") -> PowerCenterDetailHero {
        PowerCenterDetailHero(
            primaryValue: "+12.4 W",
            inputValue: "~34.0 W",
            outputValue: "~21.6 W",
            batteryValue: "%78",
            batteryTimeRemainingValue: "1 sa 20 dk sonra dolu" + suffix,
            history: powerHistory(),
            insight: PowerInsight(
                title: "Şarj oluyor" + suffix,
                detail: "Adaptör Mac'i besliyor ve pili dolduruyor." + suffix,
                level: .good,
                trend: "Son ölçümlerde artıyor" + suffix
            )
        )
    }

    private static func powerLines(suffix: String = "") -> [PowerCenterProcessLine] {
        [
            PowerCenterProcessLine(title: "WindowServer" + suffix, value: "~5.0 W", detail: "%42.0 CPU"),
            PowerCenterProcessLine(title: "Xcode" + suffix, value: "~3.1 W", detail: "%27.5 CPU"),
            PowerCenterProcessLine(title: "Slack" + suffix, value: "~1.2 W", detail: "%9.0 CPU"),
            PowerCenterProcessLine(title: "Microsoft Edge" + suffix, value: "~0.8 W", detail: "%6.1 CPU"),
            PowerCenterProcessLine(title: "trustd" + suffix, value: "~0.2 W", detail: "%1.4 CPU")
        ]
    }

    func testPowerCenterDetailRendersEveryState() throws {
        let states: [(String, PowerCenterDetailHero, [PowerCenterProcessLine])] = [
            ("filled", Self.powerHero(), Self.powerLines()),
            ("loading", PowerCenterDetailHero(), []),
            ("unavailable", PowerCenterDetailHero(primaryValue: "--", inputValue: "Yok", outputValue: "Bilinmiyor", batteryValue: "Bilinmiyor"), []),
            ("long", Self.powerHero(suffix: Self.longText), Self.powerLines(suffix: Self.longText))
        ]
        for (name, hero, lines) in states {
            try assertRenders("power-\(name)", entry: Self.flushEntry,
                              content: IslandPowerDetailPopup(hero: hero, processes: lines, processCount: lines.count, onClose: {}))
        }
    }

    // MARK: App Power

    func testAppPowerDetailRendersEveryState() throws {
        let filled = AppPowerLiveDetail.content(for: Self.powerLines())
        let long = AppPowerLiveDetail.content(for: Self.powerLines(suffix: Self.longText))
        let states: [(String, StatusDetailContent)] = [
            ("filled", filled),
            ("loading", AppPowerLiveDetail.content(for: [])),
            ("unavailable", StatusDetailContent(primaryText: "Uygulama verisi yok", secondaryText: "Okunamadı", state: .unavailable)),
            ("long", long)
        ]
        for (name, content) in states {
            try assertRenders("apppower-\(name)", entry: Self.defaultEntry,
                              content: AppPowerDetailView(title: "Uygulama Gücü", content: content, onClose: {}))
        }
    }

    // MARK: System Controls

    func testSystemControlsDetailRendersEveryState() throws {
        let states: [(String, Int?, Bool, StatusDetailState, String)] = [
            ("filled", 62, false, .available, "Sistem Kontrolleri"),
            ("muted", 40, true, .available, "Sistem Kontrolleri"),
            ("loading", nil, false, .unavailable, "Sistem Kontrolleri"),
            ("long", 100, true, .available, "Sistem Kontrolleri" + Self.longText)
        ]
        for (name, volume, muted, state, title) in states {
            try assertRenders("controls-\(name)", entry: Self.defaultEntry, content: SystemControlsDetailView(
                title: title, volume: volume, isMuted: muted, state: state,
                onMute: {}, onVolumeDown: {}, onVolumeUp: {}, onDisplaySleep: {}, onClose: {}
            ))
        }
    }

    // MARK: Device Batteries

    private static func battery(_ name: String, _ percent: Int) -> OfficialWidgetRow {
        OfficialWidgetRow(title: name, value: "%\(percent)", remainingPercent: percent)
    }

    func testDeviceBatteriesDetailRendersEveryState() throws {
        let filled = StatusDetailContent(
            primaryText: "4 bağlı cihaz", secondaryText: "En düşük %12",
            rows: [Self.battery("AirPods Pro", 72), Self.battery("Magic Mouse", 12), Self.battery("Magic Keyboard", 45), Self.battery("MX Master", 88)]
        )
        let manyLong = StatusDetailContent(
            primaryText: "8 bağlı cihaz",
            rows: (0..<8).map { Self.battery("Çok uzun bir Bluetooth cihaz adı \($0)" + Self.longText, 5 + $0 * 12) }
        )
        let states: [(String, StatusDetailContent)] = [
            ("filled", filled),
            ("empty", StatusDetailContent(primaryText: "Cihaz yok", state: .empty)),
            ("unavailable", DeviceBatteriesLiveDetail.unreadable),
            ("long", manyLong)
        ]
        for (name, content) in states {
            try assertRenders("batteries-\(name)", entry: Self.defaultEntry,
                              content: DeviceBatteriesDetailView(title: "Cihaz Pilleri", content: content, onClose: {}))
        }
    }

    // MARK: Time Machine

    func testTimeMachineDetailRendersEveryState() throws {
        let now = Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        func path(hoursAgo: Double, suffix: String = "") -> String {
            "/Volumes/Yedek" + suffix + "/Backups.backupdb/Mac/" + formatter.string(from: now.addingTimeInterval(-hoursAgo * 3_600))
        }
        func content(_ primary: String, status: String, path: String?) -> StatusDetailContent {
            StatusDetailContent(primaryText: primary, secondaryText: "Son başarılı yedekleme",
                                rows: [OfficialWidgetRow(title: "Durum", value: status, detail: path)])
        }
        let states: [(String, StatusDetailContent)] = [
            ("filled", content("3 sa önce", status: "Hazır", path: path(hoursAgo: 3))),
            ("running", content("Yedekleniyor", status: "Devam ediyor", path: path(hoursAgo: 30))),
            ("old", content("9 gün önce", status: "Hazır", path: path(hoursAgo: 216))),
            ("none", content("Yedekleme bulunamadı", status: "Hazır", path: nil)),
            ("unavailable", StatusDetailContent.unavailable(primary: "Yedekleme bulunamadı", secondary: "Veri kaynağı kurulduğunda son yedekleme zamanı burada görünür.")),
            ("long", content("3 sa önce", status: "Hazır", path: path(hoursAgo: 3, suffix: Self.longText.replacingOccurrences(of: " ", with: "-"))))
        ]
        for (name, state) in states {
            try assertRenders("timemachine-\(name)", entry: Self.defaultEntry,
                              content: TimeMachineDetailView(title: "Time Machine", content: state, now: now, onClose: {}))
        }
    }

    // MARK: Local Servers

    private static func server(_ command: String, port: Int, address: String = "127.0.0.1", suffix: String = "") -> OfficialWidgetRow {
        let metadata = LocalServerMetadata(
            pid: 1_000 + port, address: address, port: port,
            commandLine: "/usr/local/bin/\(command) --serve" + suffix,
            executablePath: "/usr/local/bin/\(command)",
            workingDirectory: "/Users/ali/Projects/\(command)" + suffix,
            purpose: "Geliştirme sunucusu" + suffix, protocolHint: "HTTP"
        )
        return OfficialWidgetRow(id: "\(metadata.pid)-\(port)", title: command + suffix, value: ":\(port)", localServer: metadata)
    }

    func testLocalServersDetailRendersEveryState() throws {
        let filled = [
            Self.server("node", port: 3000), Self.server("postgres", port: 5432), Self.server("redis-server", port: 6379, address: "*"),
            Self.server("python3", port: 8000), Self.server("ollama", port: 11434), Self.server("rapportd", port: 49152)
        ]
        let long = (0..<6).map { Self.server("sunucu\($0)", port: 3000 + $0, suffix: Self.longText) }
        let states: [(String, [OfficialWidgetRow])] = [("filled", filled), ("empty", []), ("long", long)]
        for (name, rows) in states {
            try assertRenders("servers-\(name)", entry: Self.defaultEntry,
                              content: LocalServersDetailView(rows: rows, onClose: {}, onReveal: { _ in }, onStop: { _ in }))
        }
    }

    // MARK: Internet Health

    func testInternetHealthDetailRendersEveryState() throws {
        let speed = [
            OfficialWidgetRow(id: "ping", title: "Ping", value: "18.4 ms"),
            OfficialWidgetRow(id: "packet-loss", title: "Paket kaybı", value: "0%"),
            OfficialWidgetRow(id: "download-speed", title: "İndirme", value: "412 Mbps", detail: "fast.com"),
            OfficialWidgetRow(id: "last-speed-test", title: "Son hız testi", value: "5 dk önce", detail: "Yaklaşık 82.0 MB indirildi")
        ]
        let filled = StatusDetailContent(primaryText: "412 Mbps", secondaryText: "Bağlantı iyi", rows: speed)
        let longRows = speed.map { OfficialWidgetRow(id: $0.id, title: $0.title + Self.longText, value: $0.value, detail: ($0.detail ?? "") + Self.longText) }
        let states: [(String, StatusDetailContent, Bool, Double?)] = [
            ("filled", filled, false, nil),
            ("testing", StatusDetailContent(primaryText: "Hız ölçülüyor…", secondaryText: "Fast.com testi devam ediyor", rows: Array(speed.prefix(2))), true, 187.3),
            ("connecting", StatusDetailContent(primaryText: "Hız ölçülüyor…", secondaryText: "Fast.com testi devam ediyor"), true, nil),
            ("offline", .unavailable(primary: "İnternet yok", secondary: "Test adresine ulaşılamadı"), false, nil),
            ("long", StatusDetailContent(primaryText: "412 Mbps", secondaryText: "Bağlantı iyi" + Self.longText, rows: longRows), false, nil)
        ]
        for (name, content, testing, mbps) in states {
            try assertRenders("internet-\(name)", entry: Self.defaultEntry, content: InternetHealthDetailView(
                title: "İnternet Sağlığı", content: content, isTesting: testing, currentDownloadMbps: mbps,
                onClose: {}, onStartSpeedTest: {}
            ))
        }
    }

    // MARK: Dragging

    func testPowerStatusDetailsAreDraggableFromTheirBackground() {
        let ping = OfficialWidgetRow(id: "ping", title: "Ping", value: "18.4 ms")
        let status = StatusDetailContent(primaryText: "412 Mbps", secondaryText: "Bağlantı iyi", rows: [ping])
        let cases: [(String, OfficialDetailEntry, AnyView)] = [
            ("power", Self.flushEntry, AnyView(IslandPowerDetailPopup(hero: Self.powerHero(), processes: Self.powerLines(), processCount: 5, onClose: {}))),
            ("apppower", Self.defaultEntry, AnyView(AppPowerDetailView(title: "Uygulama Gücü", content: AppPowerLiveDetail.content(for: Self.powerLines()), onClose: {}))),
            ("controls", Self.defaultEntry, AnyView(SystemControlsDetailView(title: "Sistem Kontrolleri", volume: 50, isMuted: false, onMute: {}, onVolumeDown: {}, onVolumeUp: {}, onDisplaySleep: {}, onClose: {}))),
            ("batteries", Self.defaultEntry, AnyView(DeviceBatteriesDetailView(title: "Cihaz Pilleri", content: StatusDetailContent(primaryText: "1", rows: [Self.battery("AirPods", 50)]), onClose: {}))),
            ("timemachine", Self.defaultEntry, AnyView(TimeMachineDetailView(title: "Time Machine", content: status, now: Date(), onClose: {}))),
            ("servers", Self.defaultEntry, AnyView(LocalServersDetailView(rows: [Self.server("node", port: 3000)], onClose: {}))),
            ("internet", Self.defaultEntry, AnyView(InternetHealthDetailView(title: "İnternet Sağlığı", content: status, onClose: {}, onStartSpeedTest: {})))
        ]
        for (name, entry, content) in cases {
            assertDraggableBackground(AnyView(OfficialDetailSurface(entry: entry, content: content)), name: name)
        }
    }

    private func assertDraggableBackground(_ content: AnyView, name: String, file: StaticString = #filePath, line: UInt = #line) {
        let size = Self.size
        let hosting = AppWindowHostingView(rootView: AnyView(
            content.frame(width: size.width, height: size.height).background(AppWindowDragArea())
        ))
        let window = NSPanel(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()

        // Title row gap, left and right padding, bottom padding.
        for point in [NSPoint(x: 330, y: 40), NSPoint(x: 6, y: 210), NSPoint(x: 594, y: 210), NSPoint(x: 300, y: 414)] {
            let hit = hosting.hitTest(point)
            XCTAssertNotNil(hit, "\(name) \(point)", file: file, line: line)
            XCTAssertTrue(hit?.mouseDownCanMoveWindow ?? false, "\(name): \(String(describing: hit)) at \(point) blocks window dragging", file: file, line: line)
        }
    }

    // MARK: Rendering

    private func assertRenders<Content: View>(_ name: String, entry: OfficialDetailEntry, content: Content, file: StaticString = #filePath, line: UInt = #line) throws {
        let surface = OfficialDetailSurface(entry: entry, content: AnyView(content))
        let framed = surface.frame(width: Self.size.width, height: Self.size.height)

        let image = try renderTestBitmap(AnyView(framed), size: Self.size)
        XCTAssertEqual(image.pixelsWide, 1_200, file: file, line: line)
        XCTAssertEqual(image.pixelsHigh, Int(Self.size.height * 2), file: file, line: line)
        XCTAssertGreaterThan(Self.visiblePixelCount(in: image), 1_000, name, file: file, line: line)
        XCTAssertEqual(Self.brightPixelsInEdgeBand(image, points: 6), 0, "\(name) draws content against the popup edge", file: file, line: line)

        if let path = ProcessInfo.processInfo.environment["MACMAXXING_OFFICIAL_DETAIL_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
        }
    }

    private static func visiblePixelCount(in image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                count += 1
            }
        }
        return count
    }

    /// Bright opaque pixels (text, icons, bars) within `points` of the edge, outside the 28 pt corners
    /// and the 2 pt border stroke.
    private static func brightPixelsInEdgeBand(_ image: NSBitmapImageRep, points: CGFloat) -> Int {
        let scale = CGFloat(image.pixelsWide) / size.width
        let band = Int((points * scale).rounded())
        let border = Int((2 * scale).rounded(.up))
        let corner = Int((28 * scale).rounded())
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                let inBand = x < band || y < band || x >= image.pixelsWide - band || y >= image.pixelsHigh - band
                let onBorder = x < border || y < border || x >= image.pixelsWide - border || y >= image.pixelsHigh - border
                let inCorner = (x < corner || x >= image.pixelsWide - corner) && (y < corner || y >= image.pixelsHigh - corner)
                guard inBand, !onBorder, !inCorner, let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.alphaComponent > 0.5, max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36 { count += 1 }
            }
        }
        return count
    }
}
