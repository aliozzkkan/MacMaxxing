import Foundation

/// Kilit ekranı widget satırında gösterilebilen bilgi türleri.
public enum LockScreenWidgetKind: String, CaseIterable, Codable, Sendable, Hashable {
    case nowPlaying
    case awake
    case focus
    case battery
    case weather
    case nextEvent
    case timer
    case connectivity
    case bluetoothBattery

    /// Varsayılan olarak açık olan türler (görünme sırasıyla).
    public static let defaultEnabled: [LockScreenWidgetKind] = [.nowPlaying, .battery, .focus, .awake, .nextEvent]

    /// Aynı türü bir kez tutar, sırayı korur.
    public static func sanitized(_ kinds: [LockScreenWidgetKind]) -> [LockScreenWidgetKind] {
        var seen = Set<LockScreenWidgetKind>()
        return kinds.filter { seen.insert($0).inserted }
    }

    /// Saklanan ham değerlerden sıralı liste. Kayıt yoksa varsayılan; bilinmeyen değerler atılır.
    public static func enabledKinds(stored: [String]?) -> [LockScreenWidgetKind] {
        guard let stored else { return defaultEnabled }
        return sanitized(stored.compactMap(LockScreenWidgetKind.init(rawValue:)))
    }

    /// Ayarlar listesi için: önce açık olanlar kayıtlı sırayla, sonra kapalılar.
    public static func orderedForSettings(enabled: [LockScreenWidgetKind]) -> [LockScreenWidgetKind] {
        let on = sanitized(enabled)
        return on + allCases.filter { !on.contains($0) }
    }
}
