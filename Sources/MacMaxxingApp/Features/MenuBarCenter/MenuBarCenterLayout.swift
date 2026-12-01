import Foundation
import MacMaxxingCore

/// The tiles the control center can show.
enum MenuBarTile: String, CaseIterable, Codable, Identifiable, Sendable {
    case nowPlaying, stayAwake, focusTimer, mute, nextEvent, power, systemLoad, shelf, shortcuts

    var id: String { rawValue }

    /// Natural width in grid cells (the grid is four cells wide, every tile is one row high).
    var cells: Int {
        switch self {
        case .nowPlaying, .shortcuts: return 4
        case .stayAwake, .focusTimer, .nextEvent, .power, .systemLoad: return 2
        case .mute, .shelf: return 1
        }
    }

    var title: String {
        switch self {
        case .nowPlaying: return L10n.tr("Şimdi çalıyor")
        case .stayAwake: return L10n.tr("Uyanık Tut")
        case .focusTimer: return L10n.tr("Odak sayacı")
        case .mute: return L10n.tr("Sessiz")
        case .nextEvent: return L10n.tr("Sıradaki etkinlik")
        case .power: return L10n.tr("Pil ve güç")
        case .systemLoad: return L10n.tr("İşlemci ve bellek")
        case .shelf: return L10n.tr("Raf")
        case .shortcuts: return L10n.tr("Kısayollar")
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: return "music.note"
        case .stayAwake: return "sun.max"
        case .focusTimer: return "timer"
        case .mute: return "speaker.slash"
        case .nextEvent: return "calendar"
        case .power: return "battery.75percent"
        case .systemLoad: return "cpu"
        case .shelf: return "tray.full"
        case .shortcuts: return "square.grid.2x2"
        }
    }
}

enum MenuBarCenterPreset: String, CaseIterable, Identifiable, Sendable {
    case compact, balanced, wide, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: return L10n.tr("Kompakt")
        case .balanced: return L10n.tr("Dengeli")
        case .wide: return L10n.tr("Geniş")
        case .custom: return L10n.tr("Özel")
        }
    }

    /// Tile order of the three fixed presets; `custom` has no fixed list.
    var tiles: [MenuBarTile]? {
        switch self {
        case .compact: return [.stayAwake, .focusTimer, .mute, .shelf, .power, .shortcuts]
        case .balanced: return [.nowPlaying, .stayAwake, .focusTimer, .mute, .shelf, .nextEvent, .shortcuts]
        case .wide: return [.nowPlaying, .stayAwake, .focusTimer, .mute, .shelf, .nextEvent, .power, .systemLoad, .shortcuts]
        case .custom: return nil
        }
    }
}

struct MenuBarPlacedTile: Equatable {
    let tile: MenuBarTile
    /// Cells the tile occupies after packing (can exceed `tile.cells` when a row is stretched to close a gap).
    let span: Int
}

/// Pure grid packer: in order, a tile that does not fit the rest of a row is replaced by the next later tile that does;
/// a row that still has room is closed by widening its tiles, so every row is exactly `columns` wide.
enum MenuBarGridPacker {
    static let columns = 4

    static func pack(_ tiles: [MenuBarTile], columns: Int = MenuBarGridPacker.columns) -> [[MenuBarPlacedTile]] {
        var pending = tiles.map { (tile: $0, width: min($0.cells, columns)) }
        var rows: [[MenuBarPlacedTile]] = []
        while !pending.isEmpty {
            var row: [(tile: MenuBarTile, width: Int)] = []
            var remaining = columns
            while remaining > 0 {
                guard let index = pending.firstIndex(where: { $0.width <= remaining }) else { break }
                let item = pending.remove(at: index)
                row.append(item)
                remaining -= item.width
            }
            var index = 0
            while remaining > 0, !row.isEmpty {
                row[index % row.count].width += 1
                remaining -= 1
                index += 1
            }
            rows.append(row.map { MenuBarPlacedTile(tile: $0.tile, span: $0.width) })
        }
        return rows
    }
}

/// What a click on the status item does.
enum MenuBarClickAction: String, CaseIterable, Identifiable, Sendable {
    case island, controlCenter
    var id: String { rawValue }
    var title: String {
        switch self {
        case .island: return L10n.tr("Adayı aç")
        case .controlCenter: return L10n.tr("Kontrol merkezini aç")
        }
    }
}

enum MenuBarClickRouter {
    enum Route: Equatable { case island, controlCenter }

    /// A plain click does what the setting says; holding ⌥ picks the other one.
    static func route(setting: MenuBarClickAction, optionHeld: Bool) -> Route {
        let primary: Route = setting == .controlCenter ? .controlCenter : .island
        guard optionHeld else { return primary }
        return primary == .island ? .controlCenter : .island
    }
}

/// Persistent choices of the control center (stored through `FeatureDefaults`).
struct MenuBarCenterSettings {
    static let presetKey = "layout"
    static let customKey = "customTiles"
    static let clickKey = "clickAction"
    static let hotkeyKey = "hotkey"

    let store: FeatureDefaults

    var preset: MenuBarCenterPreset {
        get { store.string(Self.presetKey).flatMap(MenuBarCenterPreset.init(rawValue:)) ?? .balanced }
        nonmutating set { store.set(newValue.rawValue, for: Self.presetKey) }
    }

    var clickAction: MenuBarClickAction {
        get { store.string(Self.clickKey).flatMap(MenuBarClickAction.init(rawValue:)) ?? .island }
        nonmutating set { store.set(newValue.rawValue, for: Self.clickKey) }
    }

    /// Unknown ids are dropped and repeats removed, keeping the first occurrence.
    static func sanitized(_ ids: [String]) -> [MenuBarTile] {
        var seen = Set<MenuBarTile>()
        return ids.compactMap(MenuBarTile.init(rawValue:)).filter { seen.insert($0).inserted }
    }

    var customTiles: [MenuBarTile] {
        get { Self.sanitized(store.value(Self.customKey, as: [String].self) ?? MenuBarCenterPreset.balanced.tiles!.map(\.rawValue)) }
        nonmutating set { store.setValue(Self.sanitized(newValue.map(\.rawValue)).map(\.rawValue), for: Self.customKey) }
    }

    /// The tiles to show; an empty custom list falls back to the balanced preset.
    var tiles: [MenuBarTile] {
        if let fixed = preset.tiles { return fixed }
        let custom = customTiles
        return custom.isEmpty ? MenuBarCenterPreset.balanced.tiles! : custom
    }
}
