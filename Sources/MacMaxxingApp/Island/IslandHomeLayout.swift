import CoreGraphics
import Foundation
import MacMaxxingCore

/// Ana sekmedeki bir öğenin boyutu: küçük 1 birim, geniş 2 birim (satır 4 birimdir).
enum IslandHomeSize: String, Codable, Equatable, Sendable {
    case small
    case wide

    var units: Int { self == .small ? 1 : 2 }

    var toggled: IslandHomeSize { self == .small ? .wide : .small }
}

/// Ana sekmede yer alabilen öğe türü: yerleşik oynatıcı / takvim ya da kurulu bir paket widgetı.
enum IslandHomeKind: Hashable, Sendable {
    case player
    case calendar
    /// Hızlı ayarlar karosu: Wi-Fi, Bluetooth, Karanlık Mod, Odak.
    case quickSettings
    /// Odak zamanlayıcısı karosu.
    case focusTimer
    case package(WidgetPackageID)

    var storageKey: String {
        switch self {
        case .player: return "player"
        case .calendar: return "calendar"
        case .quickSettings: return "quickSettings"
        case .focusTimer: return "focusTimer"
        case .package(let id): return "package:" + id.rawValue
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "player": self = .player
        case "calendar": self = .calendar
        case "quickSettings": self = .quickSettings
        case "focusTimer": self = .focusTimer
        default:
            guard storageKey.hasPrefix("package:") else { return nil }
            let raw = String(storageKey.dropFirst("package:".count))
            guard !raw.isEmpty else { return nil }
            self = .package(WidgetPackageID(rawValue: raw))
        }
    }

    var isPackage: Bool {
        if case .package = self { return true }
        return false
    }

    /// Kendi yüzeyini çizen (karo gibi duran) öğe: paketler ve yeni yerleşik karolar. Yüzeysiz
    /// oynatıcı / takvim komşuları arasında ayırıcı çizgi vardır, yüzeyli öğelerde yoktur.
    var hasSurface: Bool {
        switch self {
        case .player, .calendar: return false
        case .quickSettings, .focusTimer, .package: return true
        }
    }
}

struct IslandHomeItem: Codable, Equatable, Identifiable, Sendable {
    var kind: IslandHomeKind
    var size: IslandHomeSize

    var id: String { kind.storageKey }

    private enum CodingKeys: String, CodingKey { case kind, size }

    init(kind: IslandHomeKind, size: IslandHomeSize) {
        self.kind = kind
        self.size = size
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let key = try values.decode(String.self, forKey: .kind)
        guard let kind = IslandHomeKind(storageKey: key) else {
            throw DecodingError.dataCorruptedError(forKey: .kind, in: values, debugDescription: "Bilinmeyen Ana öğesi")
        }
        self.kind = kind
        // Bilinmeyen boyut küçük sayılır; öğe düşmez.
        self.size = (try? values.decode(IslandHomeSize.self, forKey: .size)) ?? .small
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(kind.storageKey, forKey: .kind)
        try values.encode(size, forKey: .size)
    }
}

/// Ana sekmenin sıralı öğe listesi. En çok 4 öğe, toplam en çok 4 birim; her öğe yalnızca bir kez.
struct IslandHomeLayout: Equatable, Sendable {
    static let maxItems = 4
    static let totalUnits = 4

    /// Paketlerin Ana satırındaki sahte sayfa kimliği: paket çalıştırıcısı örneklerini bu sayfa altında tutar.
    static let hostPageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!

    private(set) var items: [IslandHomeItem]

    /// Bugünkü görünüm: geniş oynatıcı + geniş takvim.
    static let `default` = IslandHomeLayout(items: [
        IslandHomeItem(kind: .player, size: .wide),
        IslandHomeItem(kind: .calendar, size: .wide)
    ])

    /// Geçersiz listeleri düzeltir: yinelenenleri atar, sınırları aşanları düşürür, boşsa varsayılana döner.
    init(items: [IslandHomeItem]) {
        var seen = Set<String>()
        var kept: [IslandHomeItem] = []
        var units = 0
        for item in items {
            guard kept.count < Self.maxItems, seen.insert(item.id).inserted else { continue }
            var item = item
            if units + item.size.units > Self.totalUnits { item.size = .small }
            guard units + item.size.units <= Self.totalUnits else { continue }
            units += item.size.units
            kept.append(item)
        }
        self.items = kept.isEmpty ? Self.defaultItems : kept
    }

    private static var defaultItems: [IslandHomeItem] {
        [IslandHomeItem(kind: .player, size: .wide), IslandHomeItem(kind: .calendar, size: .wide)]
    }

    var isDefault: Bool { items == Self.defaultItems }
    var usedUnits: Int { items.reduce(0) { $0 + $1.size.units } }
    var freeUnits: Int { Self.totalUnits - usedUnits }
    var canAddItem: Bool { items.count < Self.maxItems && freeUnits >= 1 }

    func contains(_ kind: IslandHomeKind) -> Bool { items.contains { $0.kind == kind } }

    var packageIDs: [WidgetPackageID] {
        items.compactMap { if case .package(let id) = $0.kind { return id } else { return nil } }
    }

    // MARK: Düzenleme

    /// Boş yere göre uygun boyutla sona ekler; sığmıyorsa nil.
    func adding(_ kind: IslandHomeKind) -> IslandHomeLayout? {
        guard canAddItem, !contains(kind) else { return nil }
        let preferred: IslandHomeSize = kind.hasSurface ? .small : .wide
        let size: IslandHomeSize = (preferred.units <= freeUnits) ? preferred : .small
        return IslandHomeLayout(items: items + [IslandHomeItem(kind: kind, size: size)])
    }

    /// Son kalan öğe kaldırılamaz.
    func removing(_ kind: IslandHomeKind) -> IslandHomeLayout? {
        guard items.count > 1, contains(kind) else { return nil }
        return IslandHomeLayout(items: items.filter { $0.kind != kind })
    }

    func canResize(_ kind: IslandHomeKind, to size: IslandHomeSize) -> Bool {
        guard let item = items.first(where: { $0.kind == kind }) else { return false }
        return size.units - item.size.units <= freeUnits
    }

    func resizing(_ kind: IslandHomeKind, to size: IslandHomeSize) -> IslandHomeLayout? {
        guard canResize(kind, to: size) else { return nil }
        return IslandHomeLayout(items: items.map { $0.kind == kind ? IslandHomeItem(kind: kind, size: size) : $0 })
    }

    func moving(_ kind: IslandHomeKind, toIndex target: Int) -> IslandHomeLayout {
        guard let from = items.firstIndex(where: { $0.kind == kind }) else { return self }
        var next = items
        let moved = next.remove(at: from)
        next.insert(moved, at: min(max(target, 0), next.count))
        return IslandHomeLayout(items: next)
    }

    // MARK: Kalıcılık

    func encoded() -> Data? { try? JSONEncoder().encode(items) }

    /// Bozuk ya da boş veri varsayılana döner; tanınmayan tek tek öğeler atlanır.
    static func decoded(from data: Data?) -> IslandHomeLayout {
        guard let data,
              let raw = try? JSONDecoder().decode([Lossy<IslandHomeItem>].self, from: data) else { return .default }
        return IslandHomeLayout(items: raw.compactMap(\.value))
    }

    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    // MARK: Yerleşim

    static var gap: CGFloat { IslandLayoutMetrics.gridGap }
    /// Çıplak (yüzeysiz) iki öğe arasında ayırıcı çizgili 24 pt'lik boşluk.
    static var nakedGap: CGFloat { IslandLayoutMetrics.columnGap }

    /// Öğenin ayırıcıyla ayrılıp ayrılmadığı: yalnızca yüzeysiz iki komşu arasında.
    func hasDivider(after index: Int) -> Bool {
        guard index >= 0, index + 1 < items.count else { return false }
        return !items[index].kind.hasSurface && !items[index + 1].kind.hasSurface
    }

    func gap(after index: Int) -> CGFloat {
        guard index + 1 < items.count else { return 0 }
        return hasDivider(after: index) ? Self.nakedGap : Self.gap
    }

    /// Normal mod: öğeler satırı doldurur. Geniş takvim bugünkü gibi 232 pt'tir; kalan genişlik
    /// diğer öğeler arasında birim oranında paylaşılır.
    func frames(width: CGFloat) -> [CGRect] {
        let gaps = items.indices.reduce(CGFloat(0)) { $0 + gap(after: $1) }
        var fixed: [Int: CGFloat] = [:]
        var flexUnits = 0
        for (index, item) in items.enumerated() {
            if item.kind == .calendar, item.size == .wide, items.count > 1 {
                fixed[index] = IslandLayoutMetrics.calendarWidth
            } else {
                flexUnits += item.size.units
            }
        }
        let remaining = max(0, width - gaps - fixed.values.reduce(0, +))
        var x: CGFloat = 0
        var result: [CGRect] = []
        for (index, item) in items.enumerated() {
            let w = fixed[index] ?? (flexUnits > 0 ? remaining * CGFloat(item.size.units) / CGFloat(flexUnits) : 0)
            result.append(CGRect(x: x, y: 0, width: w, height: 0))
            x += w + gap(after: index)
        }
        return result
    }

    /// Düzenleme modu: sabit 4 birimlik ızgara; boş birimler "+" karosuna kalır.
    static func editUnitWidth(width: CGFloat) -> CGFloat {
        (width - CGFloat(totalUnits - 1) * gap) / CGFloat(totalUnits)
    }

    func editFrames(width: CGFloat) -> [CGRect] {
        let unit = Self.editUnitWidth(width: width)
        var x: CGFloat = 0
        return items.map { item in
            let w = CGFloat(item.size.units) * unit + CGFloat(item.size.units - 1) * Self.gap
            defer { x += w + Self.gap }
            return CGRect(x: x, y: 0, width: w, height: 0)
        }
    }

    /// "+" karosunun çerçevesi (yer yoksa nil).
    func addTileFrame(width: CGFloat) -> CGRect? {
        guard canAddItem else { return nil }
        let unit = Self.editUnitWidth(width: width)
        let x = CGFloat(usedUnits) * (unit + Self.gap)
        let free = CGFloat(freeUnits)
        return CGRect(x: x, y: 0, width: free * unit + (free - 1) * Self.gap, height: 0)
    }

    // MARK: Yükseklik

    /// Satırın içerik yüksekliği: en yüksek öğe. Paketler sabit satır yüksekliğini kullanır.
    func contentHeight(_ hint: IslandContentHint) -> CGFloat {
        items.map { item -> CGFloat in
            switch item.kind {
            case .player:
                return hint.hasMedia ? IslandLayoutMetrics.homeArtwork : IslandLayoutMetrics.homeIdleArtwork
            case .calendar:
                return IslandLayoutMetrics.calendarHeight(hint.calendar)
            case .package, .quickSettings, .focusTimer:
                return IslandLayoutMetrics.homePackageHeight
            }
        }.max() ?? IslandLayoutMetrics.homePackageHeight
    }
}
