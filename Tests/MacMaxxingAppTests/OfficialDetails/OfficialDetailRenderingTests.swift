import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Renders every restored native official detail at the real `NotchPanelLayout.dashboardPopupHeight`
/// and the popup's width (the detail panel is fixed at 600 pt wide, its narrowest supported width),
/// in filled, loading, unavailable and long-text states, inside the same chrome the old built-in
/// detail popup drew. A failing fit or an edge-touching content pixel means clipped or overflowing content.
@MainActor
final class OfficialDetailRenderingTests: LocalizedTestCase {
    static let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))

    // MARK: System Health

    private static func healthRows(cpu: Int? = 38, memory: Int? = 67, thermal: String = "Normal", suffix: String = "") -> [OfficialWidgetRow] {
        [
            OfficialWidgetRow(id: "cpu", title: "CPU" + suffix, value: cpu.map { "%\($0)" } ?? "--", detail: "Load Avg: 1.84, 2.01, 1.92" + suffix, utilizationPercent: cpu),
            OfficialWidgetRow(id: "memory", title: "Bellek" + suffix, value: memory.map { "%\($0)" } ?? "--", detail: "17G used (2G wired), 7G unused." + suffix, utilizationPercent: memory),
            OfficialWidgetRow(id: "gpu", title: "GPU" + suffix, value: "%18", detail: "Apple grafik birimi" + suffix, utilizationPercent: 18),
            OfficialWidgetRow(id: "disk", title: "Disk" + suffix, value: "%72", detail: "142 GB boş" + suffix, utilizationPercent: 72),
            OfficialWidgetRow(id: "network", title: "Ağ" + suffix, value: "↓ 8,4 MB/sn", detail: "↑ 1,2 MB/sn" + suffix),
            OfficialWidgetRow(id: "thermal", title: "Termal durum" + suffix, value: thermal, detail: "Sistem rahat çalışıyor" + suffix),
            OfficialWidgetRow(id: "uptime", title: "Çalışma süresi" + suffix, value: "3 gün 7 sa", detail: "Son yeniden başlatmadan beri" + suffix)
        ]
    }

    func testSystemHealthDetailRendersEveryState() throws {
        let longText = String(repeating: " çok uzun ölçüm ayrıntısı", count: 6)
        let states: [(String, [OfficialWidgetRow])] = [
            ("filled", Self.healthRows()),
            ("loading", []),
            ("unavailable", Self.healthRows(cpu: nil, memory: nil).map {
                OfficialWidgetRow(id: $0.id, title: $0.title, value: "--", detail: nil)
            }),
            ("critical", Self.healthRows(cpu: 96, memory: 98, thermal: "Kritik")),
            ("long", Self.healthRows(cpu: 91, memory: 97, thermal: "Kritik", suffix: longText))
        ]
        for (name, rows) in states {
            try assertRenders("health-\(name)", entry: OfficialDetailEntry(make: { _ in AnyView(EmptyView()) }),
                              content: SystemHealthDetailView(rows: rows, onClose: {}))
        }
    }

    // MARK: Keep Awake

    func testAwakeDetailRendersEveryState() throws {
        var longOptions = AwakeOptions()
        longOptions.lowBatteryThreshold = 50
        let timed = AwakeSessionStatus(isActive: true, mode: "timed", remainingSeconds: 23 * 3_600 + 59 * 60 + 59, endsAt: Date().addingTimeInterval(86_399))
        let states: [(String, AwakeSessionStatus, AwakeOptions)] = [
            ("inactive", .inactive, AwakeOptions()),
            ("timed", timed, AwakeOptions()),
            ("indefinite", AwakeSessionStatus(isActive: true, mode: "indefinite", remainingSeconds: nil, endsAt: nil), AwakeOptions()),
            ("automatic", AwakeSessionStatus(isActive: true, mode: "automatic", remainingSeconds: nil, endsAt: nil), longOptions)
        ]
        let entry = OfficialDetailEntry(contentInset: 0, make: { _ in AnyView(EmptyView()) })
        for (name, status, options) in states {
            try assertRenders("awake-\(name)", entry: entry, content: AwakeControlDetailView(
                status: status, options: options, onClose: {}, onActivate: { _, _ in }, onDeactivate: {}, onConfigure: { _ in }
            ))
        }
    }

    func testAwakeRemainingClockFormatsLikeTheOldDetail() {
        XCTAssertEqual(AwakeControlDetailView.remainingClock(0), "00:01")
        XCTAssertEqual(AwakeControlDetailView.remainingClock(754), "12:34")
        XCTAssertEqual(AwakeControlDetailView.remainingClock(3_725), "1:02:05")
    }

    // MARK: Now Playing

    func testNowPlayingDetailRendersEveryState() throws {
        let long = String(repeating: "Çok uzun parça adı ", count: 8)
        let states: [(String, NowPlayingSnapshot?)] = [
            ("playing", NowPlayingSnapshot(state: .playing, title: "Parça", artist: "Sanatçı", appName: "Müzik", albumTitle: "Albüm", elapsedTime: 83, duration: 241, sourceURL: URL(string: "https://example.com/watch"))),
            ("paused-no-duration", NowPlayingSnapshot(state: .paused, title: "Parça", artist: nil, appName: nil)),
            ("loading", nil),
            ("unavailable", NowPlayingSnapshot(state: .unavailable, title: nil, artist: nil, appName: nil)),
            ("long", NowPlayingSnapshot(state: .playing, title: long, artist: long, appName: long, albumTitle: long, elapsedTime: 4_000, duration: 36_000, sourceURL: URL(string: "https://example.com/\(long.count)")))
        ]
        for (name, snapshot) in states {
            try assertRenders("media-\(name)", entry: OfficialDetailEntry(accent: .pink, make: { _ in AnyView(EmptyView()) }),
                              content: NowPlayingDetailView(snapshot: snapshot, actions: WidgetDetailMediaActions(), onClose: {}))
        }
    }

    // MARK: Glass

    func testDetailsRenderInGlassDarkAndLightWithContrast() throws {
        let timed = AwakeSessionStatus(isActive: true, mode: "timed", remainingSeconds: 3_600, endsAt: Date().addingTimeInterval(3_600))
        let long = String(repeating: "Çok uzun parça adı ", count: 8)
        let media = NowPlayingSnapshot(state: .playing, title: long, artist: long, appName: "Müzik", albumTitle: "Albüm", elapsedTime: 83, duration: 241, sourceURL: nil)
        let cases: [(String, AnyView)] = [
            ("health-filled", AnyView(SystemHealthDetailView(rows: Self.healthRows(), onClose: {}))),
            ("health-loading", AnyView(SystemHealthDetailView(rows: [], onClose: {}))),
            ("health-long", AnyView(SystemHealthDetailView(rows: Self.healthRows(suffix: String(repeating: " çok uzun", count: 8)), onClose: {}))),
            ("awake-timed", AnyView(AwakeControlDetailView(status: timed, options: AwakeOptions(), onClose: {}, onActivate: { _, _ in }, onDeactivate: {}, onConfigure: { _ in }))),
            ("media-long", AnyView(NowPlayingDetailView(snapshot: media, actions: WidgetDetailMediaActions(), onClose: {}))),
            ("media-unavailable", AnyView(NowPlayingDetailView(snapshot: NowPlayingSnapshot(state: .unavailable, title: nil, artist: nil, appName: nil), actions: WidgetDetailMediaActions(), onClose: {})))
        ]
        for look in GlassDetailCheck.Look.allCases {
            for (name, view) in cases {
                let image = try GlassDetailCheck.render("detail-\(name)", look: look, content: view, entry: OfficialDetailEntry(contentInset: name.hasPrefix("awake") ? 0 : 20, make: { _ in AnyView(EmptyView()) }))
                GlassDetailCheck.assertContrast(image, look: look, name)
            }
        }
    }

    func testSolidDetailKeepsRoundedDesignAndDarkSurface() throws {
        // Solid is the default environment: the classic dark surface and white ink stay as they were.
        let surface = OfficialDetailSurface(entry: OfficialDetailEntry(make: { _ in AnyView(EmptyView()) }),
                                            content: AnyView(SystemHealthDetailView(rows: Self.healthRows(), onClose: {})))
            .frame(width: Self.size.width, height: Self.size.height)
        let image = try renderTestBitmap(AnyView(surface), size: Self.size)
        let centre = try XCTUnwrap(image.colorAt(x: 12, y: image.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(centre.redComponent + centre.greenComponent + centre.blueComponent, 0.45)
        XCTAssertGreaterThan(centre.alphaComponent, 0.95)
    }

    // MARK: Support

    /// Renders `content` in the old popup chrome at the popup size, checks that nothing bright touches the
    /// outer edge band (overflowing or clipped content).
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
