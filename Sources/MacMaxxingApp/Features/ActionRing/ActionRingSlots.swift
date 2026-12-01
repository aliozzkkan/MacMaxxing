import Carbon
import Foundation
import MacMaxxingCore

/// Actions the ring owns itself (not palette commands).
enum ActionRingBuiltin: String, CaseIterable {
    case palette = "ring:palette"
    case playPause = "ring:playPause"
    case next = "ring:next"
    case previous = "ring:previous"
    case island = "ring:island"

    var title: String {
        switch self {
        case .palette: return L10n.tr("Komut Paleti")
        case .playPause: return L10n.tr("Oynat/Duraklat")
        case .next: return L10n.tr("Sonraki parça")
        case .previous: return L10n.tr("Önceki parça")
        case .island: return L10n.tr("Adayı aç")
        }
    }

    var symbol: String {
        switch self {
        case .palette: return "command"
        case .playPause: return "playpause.fill"
        case .next: return "forward.fill"
        case .previous: return "backward.fill"
        case .island: return "capsule.tophalf.filled"
        }
    }
}

/// One drawable slot.
struct ActionRingItem: Identifiable, Equatable {
    var id: String { "\(index)-\(slotID)" }
    let index: Int
    let slotID: String
    let title: String
    let symbol: String
    /// The command no longer exists: drawn dimmed with a question mark, does nothing.
    let isMissing: Bool
}

struct ActionRingResolvedSlot {
    let item: ActionRingItem
    let run: (@MainActor () -> Void)?
}

enum ActionRingResolver {
    /// Turns stored slot ids into drawable items. Empty ids are skipped; at most eight are kept.
    @MainActor
    static func resolve(slotIDs: [String], commands: [PaletteCommand],
                        runBuiltin: @escaping @MainActor (ActionRingBuiltin) -> Void) -> [ActionRingResolvedSlot] {
        var lookup: [String: PaletteCommand] = [:]
        for command in commands where lookup[command.id] == nil { lookup[command.id] = command }
        var result: [ActionRingResolvedSlot] = []
        for slotID in slotIDs where !slotID.isEmpty {
            guard result.count < ActionRingGeometry.maxItems else { break }
            let index = result.count
            if let builtin = ActionRingBuiltin(rawValue: slotID) {
                result.append(ActionRingResolvedSlot(
                    item: ActionRingItem(index: index, slotID: slotID, title: builtin.title, symbol: builtin.symbol, isMissing: false),
                    run: { runBuiltin(builtin) }))
            } else if let command = lookup[slotID] {
                result.append(ActionRingResolvedSlot(
                    item: ActionRingItem(index: index, slotID: slotID, title: command.title, symbol: command.symbol, isMissing: false),
                    run: command.action))
            } else {
                result.append(ActionRingResolvedSlot(
                    item: ActionRingItem(index: index, slotID: slotID, title: L10n.tr("Kullanılamıyor"),
                                         symbol: "questionmark", isMissing: true),
                    run: nil))
            }
        }
        return result
    }

    /// Commands worth offering in the slot picker: stable ids only (no clipboard entries, running apps, outputs).
    static func pickableCommands(from commands: [PaletteCommand]) -> [PaletteCommand] {
        let skipped = ["clipboard-", "app-", "audio-output-", "lastShot", "calculator", "unit-convert"]
        var seen = Set<String>()
        return commands.filter { command in
            !skipped.contains(where: { command.id.hasPrefix($0) }) && seen.insert(command.id).inserted
        }
    }
}

/// Persistence of the ring's settings through `FeatureDefaults`.
struct ActionRingStore {
    static let slotCount = ActionRingGeometry.maxItems
    static let defaultSlotIDs: [String] = [
        ActionRingBuiltin.palette.rawValue, "scratchpad", "read", "color",
        ActionRingBuiltin.playPause.rawValue, "plainPaste", "awake30", "settings"
    ]
    /// ⌃⌥A
    static let defaultHotkey = Hotkey(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey))

    let store: FeatureDefaults

    private func normalized(_ ids: [String]) -> [String] {
        var padded = Array(ids.prefix(Self.slotCount))
        while padded.count < Self.slotCount { padded.append("") }
        return padded
    }

    var slotIDs: [String] {
        if let stored: [String] = store.value("slots") { return normalized(stored) }
        return Self.defaultSlotIDs
    }

    func setSlotIDs(_ ids: [String]) { store.setValue(normalized(ids), for: "slots") }
    func resetSlots() { store.remove("slots") }

    var pinOnTap: Bool { store.bool("pinOnTap", default: true) }
    func setPinOnTap(_ value: Bool) { store.set(value, for: "pinOnTap") }

    var hotkey: Hotkey? {
        if let stored: StoredHotkey = store.value("hotkey") { return stored.hotkey }
        return Self.defaultHotkey
    }

    func setHotkey(_ hotkey: Hotkey?) { store.setValue(StoredHotkey(hotkey: hotkey), for: "hotkey") }
}
