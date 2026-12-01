import AppKit
import MacMaxxingCore
import SwiftUI
@testable import MacMaxxingApp
import XCTest

final class MenuBarCenterTests: LocalizedTestCase {
    private func settings() -> MenuBarCenterSettings {
        let defaults = InMemoryTestDefaults(suiteName: "menu-bar-center-\(UUID().uuidString)")!
        return MenuBarCenterSettings(store: FeatureDefaults(featureID: MenuBarCenterFeature.featureID, defaults: defaults))
    }

    // MARK: Packing

    func testEveryPresetPacksIntoFullRows() {
        for preset in MenuBarCenterPreset.allCases {
            guard let tiles = preset.tiles else { continue }
            let rows = MenuBarGridPacker.pack(tiles)
            for row in rows { XCTAssertEqual(row.map(\.span).reduce(0, +), 4, "\(preset)") }
            XCTAssertEqual(Set(rows.flatMap { $0.map(\.tile) }), Set(tiles))
            XCTAssertEqual(rows.flatMap { $0 }.count, tiles.count)
        }
    }

    func testPresetRowShapes() {
        func shape(_ preset: MenuBarCenterPreset) -> [[Int]] {
            MenuBarGridPacker.pack(preset.tiles!).map { $0.map(\.span) }
        }
        XCTAssertEqual(shape(.compact), [[2, 2], [1, 1, 2], [4]])
        XCTAssertEqual(shape(.balanced), [[4], [2, 2], [1, 1, 2], [4]])
        XCTAssertEqual(shape(.wide), [[4], [2, 2], [1, 1, 2], [2, 2], [4]])
    }

    func testPackingIsDeterministicAndFillsGaps() {
        let odd: [MenuBarTile] = [.mute, .stayAwake, .shelf, .shortcuts, .nowPlaying, .power]
        XCTAssertEqual(MenuBarGridPacker.pack(odd), MenuBarGridPacker.pack(odd))
        for row in MenuBarGridPacker.pack(odd) { XCTAssertEqual(row.map(\.span).reduce(0, +), 4) }
        // A lone small tile is widened to the full row.
        XCTAssertEqual(MenuBarGridPacker.pack([.mute]).map { $0.map(\.span) }, [[4]])
        XCTAssertEqual(MenuBarGridPacker.pack([.mute, .shelf]).map { $0.map(\.span) }, [[2, 2]])
        XCTAssertTrue(MenuBarGridPacker.pack([]).isEmpty)
    }

    func testLaterTileFillsRowGap() {
        // The 2-wide tile does not fit after 3 cells, so the later 1-wide tile moves up.
        let rows = MenuBarGridPacker.pack([.stayAwake, .mute, .shelf, .nextEvent, .power])
        XCTAssertEqual(rows.map { $0.map(\.tile) }, [[.stayAwake, .mute, .shelf], [.nextEvent, .power]])
        XCTAssertEqual(rows.map { $0.map(\.span) }, [[2, 1, 1], [2, 2]])
        let reordered = MenuBarGridPacker.pack([.mute, .nextEvent, .shelf, .power])
        XCTAssertEqual(reordered.map { $0.map(\.tile) }, [[.mute, .nextEvent, .shelf], [.power]])
    }

    // MARK: Presets and persistence

    func testDefaultsAreBalancedAndIslandClick() {
        let settings = settings()
        XCTAssertEqual(settings.preset, .balanced)
        XCTAssertEqual(settings.tiles, MenuBarCenterPreset.balanced.tiles)
        XCTAssertEqual(settings.clickAction, .island)
    }

    func testPresetSelectsTileList() {
        let settings = settings()
        for preset in [MenuBarCenterPreset.compact, .wide] {
            settings.preset = preset
            XCTAssertEqual(settings.tiles, preset.tiles)
        }
    }

    func testCustomLayoutPersistsInOrder() {
        let settings = settings()
        settings.preset = .custom
        settings.customTiles = [.shortcuts, .mute, .nowPlaying]
        XCTAssertEqual(settings.tiles, [.shortcuts, .mute, .nowPlaying])
        XCTAssertEqual(settings.customTiles, [.shortcuts, .mute, .nowPlaying])
    }

    func testCustomLayoutDropsUnknownAndDuplicates() {
        let settings = settings()
        settings.preset = .custom
        settings.store.setValue(["mute", "ghost", "mute", "shelf", "", "shelf"], for: MenuBarCenterSettings.customKey)
        XCTAssertEqual(settings.customTiles, [.mute, .shelf])
        XCTAssertEqual(MenuBarCenterSettings.sanitized(["power", "power", "x"]), [.power])
    }

    func testEmptyCustomLayoutFallsBackToBalanced() {
        let settings = settings()
        settings.preset = .custom
        settings.customTiles = []
        XCTAssertEqual(settings.tiles, MenuBarCenterPreset.balanced.tiles)
    }

    // MARK: Click routing

    func testClickRouting() {
        XCTAssertEqual(MenuBarClickRouter.route(setting: .island, optionHeld: false), .island)
        XCTAssertEqual(MenuBarClickRouter.route(setting: .island, optionHeld: true), .controlCenter)
        XCTAssertEqual(MenuBarClickRouter.route(setting: .controlCenter, optionHeld: false), .controlCenter)
        XCTAssertEqual(MenuBarClickRouter.route(setting: .controlCenter, optionHeld: true), .island)
    }

    @MainActor
    func testFeatureMetadata() {
        let feature = MenuBarCenterFeature()
        XCTAssertEqual(feature.id, "menu-bar-center")
        XCTAssertTrue(feature.defaultEnabled)
        XCTAssertEqual(feature.category, .island)
        XCTAssertFalse(MenuBarCenterFeature.handleStatusItemClick(optionHeld: true), "inactive feature takes no clicks")
    }

    // MARK: Rendering

    private let margin: CGFloat = 24

    private func fullSnapshot(title: String = "Bir şarkı") -> MenuBarCenterSnapshot {
        var snapshot = MenuBarCenterSnapshot()
        snapshot.media = .init(title: title, artist: "Sanatçı • " + title, isPlaying: true, artwork: nil)
        snapshot.awakeActive = true
        snapshot.awakeEndsAt = Date().addingTimeInterval(5_400)
        snapshot.focus = .init(phaseTitle: "Odak", isRunning: true, isPaused: false, totalSeconds: 1500,
                               remainingSeconds: 900, endsAt: Date().addingTimeInterval(900))
        snapshot.isMuted = true
        snapshot.event = .init(title: "Çok uzun bir toplantı başlığı: üç ekip, dört konu", timeText: "14:30 – 15:30",
                               meetingURL: URL(string: "https://example.com/meet"))
        snapshot.power = PowerMetrics(adapterWatts: 96, incomingWatts: 61.4, systemLoadWatts: 22.1, batteryWatts: 39,
                                      batteryPercent: 78, isCharging: true, isConnected: true)
        snapshot.cpuLoad = 0.42
        snapshot.memoryUsage = 0.67
        snapshot.shelfCount = 12
        return snapshot
    }

    private func appearance(light: Bool) -> DashboardAppearance {
        DashboardAppearance.default
    }

    /// Renders inside a transparent margin and counts painted pixels outside the panel.
    @MainActor
    private func paintedOutside(tiles: [MenuBarTile], snapshot: MenuBarCenterSnapshot, dark: Bool, name: String) throws -> Int {
        let rows = MenuBarGridPacker.pack(tiles).count
        let panel = NSSize(width: MenuBarCenterView.width, height: MenuBarCenterView.height(rowCount: rows))
        let size = NSSize(width: panel.width + margin * 2, height: panel.height + margin * 2)
        let view = MenuBarCenterView(tiles: tiles, snapshot: snapshot, actions: MenuBarCenterActions(),
                                     appearance: appearance(light: !dark))
            .background(Color(white: dark ? 0.12 : 0.9))
            .padding(margin)
            .environment(\.colorScheme, dark ? .dark : .light)
        let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2,
                                          appearance: NSAppearance(named: dark ? .darkAqua : .aqua))
        if let dir = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            let url = URL(fileURLWithPath: dir, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try png.write(to: url.appendingPathComponent("\(name).png"))
        }
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let inner = CGRect(x: margin * scale, y: margin * scale, width: panel.width * scale, height: panel.height * scale)
        var painted = 0
        var inside = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if inner.contains(CGPoint(x: x, y: y)) { if alpha > 0.01 { inside += 1 } } else if alpha > 0.01 { painted += 1 }
            }
        }
        XCTAssertGreaterThan(inside, 0, "\(name) drew nothing")
        return painted
    }

    @MainActor
    func testControlCenterStaysInsideBoundsForEveryPresetAndTheme() throws {
        let presets: [(String, [MenuBarTile])] = [
            ("compact", MenuBarCenterPreset.compact.tiles!), ("balanced", MenuBarCenterPreset.balanced.tiles!),
            ("wide", MenuBarCenterPreset.wide.tiles!), ("custom", [.shortcuts, .mute, .power, .nowPlaying, .shelf]),
        ]
        for (name, tiles) in presets {
            for dark in [true, false] {
                for (dataName, data) in [("empty", MenuBarCenterSnapshot.empty), ("full", fullSnapshot()),
                                         ("long", fullSnapshot(title: String(repeating: "Çok uzun şarkı adı ", count: 12)))] {
                    let label = "menubar-\(name)-\(dark ? "dark" : "light")-\(dataName)"
                    let painted = try paintedOutside(tiles: tiles, snapshot: data, dark: dark, name: label)
                    XCTAssertEqual(painted, 0, label)
                }
            }
        }
    }

    func testTileWidthsFillTheGridExactly() {
        for span in 1...4 {
            XCTAssertGreaterThan(MenuBarCenterView.tileWidth(span: span), 0)
        }
        let total = MenuBarCenterView.tileWidth(span: 4) + MenuBarCenterView.padding * 2
        XCTAssertEqual(total, MenuBarCenterView.width, accuracy: 0.001)
    }
}
