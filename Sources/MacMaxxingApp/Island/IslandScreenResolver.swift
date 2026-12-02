import AppKit
import CoreGraphics
import Foundation
import MacMaxxingCore

// MARK: - Veri tipleri

/// Bağlı bir ekranın çözümleyiciye giren özeti. `id`, ekranın kalıcı UUID'sidir.
struct IslandDisplayInfo: Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var isBuiltIn: Bool
    /// Fiziksel çentik var mı (`safeAreaInsets.top > 0`).
    var hasNotch: Bool
    var frame: CGRect
}

/// "Ada hangi ekranda açılsın" tercihi.
enum IslandTargetScreen: Hashable, Sendable {
    /// Etkin pencerenin ekranı (`NSScreen.main`); eski davranış ve varsayılan.
    case activeWindow
    case pointer
    case builtIn
    case display(String)

    private static let displayPrefix = "display:"

    var storageValue: String {
        switch self {
        case .activeWindow: return "activeWindow"
        case .pointer: return "pointer"
        case .builtIn: return "builtIn"
        case .display(let id): return Self.displayPrefix + id
        }
    }

    init(storageValue: String?) {
        switch storageValue {
        case "pointer": self = .pointer
        case "builtIn": self = .builtIn
        case let value? where value.hasPrefix(Self.displayPrefix) && value.count > Self.displayPrefix.count:
            self = .display(String(value.dropFirst(Self.displayPrefix.count)))
        default: self = .activeWindow
        }
    }
}

/// Çentiksiz bir ekranda adanın görünümü.
enum IslandNotchlessStyle: String, Codable, CaseIterable, Sendable {
    /// Menü çubuğunun altında yüzen kapsül (eski davranış).
    case island
    /// Ekranın üst ortasına yapışık sanal çentik.
    case notch

    var title: String {
        switch self {
        case .island: return L10n.tr("Ada")
        case .notch: return L10n.tr("Çentik")
        }
    }
}

/// Bir ekrana özel ayar; ekranın UUID'siyle anahtarlanır.
struct IslandDisplaySettings: Codable, Equatable, Sendable {
    var hidden = false
    var style: IslandNotchlessStyle = .island
    /// Bu ekranda kapsül boyutu (yüzde); `nil` = genel ayar.
    var capsuleSizePercentage: Int?
    /// Bu ekranda cam türü; `nil` = genel ayar.
    var glassMaterial: LiquidGlassMaterial?

    private enum CodingKeys: String, CodingKey { case hidden, style, capsuleSizePercentage, glassMaterial }

    init(
        hidden: Bool = false, style: IslandNotchlessStyle = .island,
        capsuleSizePercentage: Int? = nil, glassMaterial: LiquidGlassMaterial? = nil
    ) {
        self.hidden = hidden
        self.style = style
        self.capsuleSizePercentage = capsuleSizePercentage
        self.glassMaterial = glassMaterial
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hidden = try container.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        style = try container.decodeIfPresent(IslandNotchlessStyle.self, forKey: .style) ?? .island
        capsuleSizePercentage = try container.decodeIfPresent(Int.self, forKey: .capsuleSizePercentage)
        glassMaterial = (try container.decodeIfPresent(String.self, forKey: .glassMaterial)).flatMap(LiquidGlassMaterial.init(rawValue:))
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hidden, forKey: .hidden)
        try container.encode(style, forKey: .style)
        try container.encodeIfPresent(capsuleSizePercentage, forKey: .capsuleSizePercentage)
        try container.encodeIfPresent(glassMaterial?.rawValue, forKey: .glassMaterial)
    }

    /// Kapsül boyutu yüzdesinin izin verilen aralığı (genel ayarla aynı).
    static let capsuleSizeRange = AppSettings.topCapsuleSizePercentageRange

    /// Ekrana özel değer varsa o, yoksa genel değer; aralığa çekilir.
    func effectiveCapsuleSize(global: Int) -> Int {
        let value = capsuleSizePercentage ?? global
        return min(max(value, Self.capsuleSizeRange.lowerBound), Self.capsuleSizeRange.upperBound)
    }
}

/// Yüzeylerin (hap, HUD, ada paneli) tutunduğu çentiğin ölçüleri; gerçek ya da sanal.
struct IslandNotchMetrics: Equatable, Sendable {
    var width: CGFloat
    var height: CGFloat
    /// `true` ise çentik yoktur, `Çentik` biçimi için üretilmiştir.
    var isVirtual: Bool
}

// MARK: - Saf çözümleyici

/// Hangi ekranı kullanacağını ve çentik ölçülerini hesaplayan saf mantık.
enum IslandScreenResolver {
    static let fallbackNotchWidth: CGFloat = LiveActivityLayout.fallbackNotchWidth
    static let minimumMenuBarHeight: CGFloat = 24

    /// Adanın, hapın ve HUD'un kullanacağı ekranın kimliği. Ekran yoksa `nil`.
    /// - `explicit`: kullanıcının belirli bir ekranda yaptığı hareket (o ekranın tutamacı, hapı, çentiği);
    ///   gizli değilse tercihlere bakılmadan korunur.
    static func resolve(
        displays: [IslandDisplayInfo],
        pointer: CGPoint,
        mainID: String?,
        target: IslandTargetScreen,
        hidden: Set<String>,
        explicit: String? = nil
    ) -> String? {
        guard !displays.isEmpty else { return nil }
        let allowed = displays.filter { !hidden.contains($0.id) }
        let builtIn = displays.first(where: \.isBuiltIn)

        // Hepsi gizliyse kullanıcı ekransız kalmasın: yerleşik, o yoksa birincil ekran.
        guard !allowed.isEmpty else { return (builtIn ?? displays[0]).id }
        let allowedIDs = Set(allowed.map(\.id))

        if let explicit, allowedIDs.contains(explicit) { return explicit }

        let preferred: String?
        switch target {
        case .activeWindow: preferred = mainID
        case .pointer: preferred = displays.first(where: { $0.frame.contains(pointer) })?.id
        case .builtIn: preferred = builtIn?.id
        case .display(let id): preferred = displays.contains(where: { $0.id == id }) ? id : nil
        }

        // Sıradaki izinli ekran: tercih, etkin pencere, yerleşik, sonra bağlantı sırası.
        let chain = [preferred, mainID, builtIn?.id] + displays.map { Optional($0.id) }
        return chain.compactMap { $0 }.first(where: allowedIDs.contains) ?? allowed[0].id
    }

    /// Hap, HUD ve panelin tutunacağı çentik. Gerçek çentik varsa onu, çentiksiz ekranda `Çentik` biçimi
    /// seçiliyse sentezlenmiş bir çentiği, aksi halde `nil` (yüzen kapsül) döndürür.
    /// Tüm geometri çağrıları çentik kararını buradan alır.
    static func notchMetrics(
        safeAreaTop: CGFloat,
        screenWidth: CGFloat,
        leftAreaWidth: CGFloat?,
        rightAreaWidth: CGFloat?,
        menuBarHeight: CGFloat,
        style: IslandNotchlessStyle
    ) -> IslandNotchMetrics? {
        if safeAreaTop > 0 {
            var width = fallbackNotchWidth
            if let leftAreaWidth, let rightAreaWidth {
                let measured = screenWidth - leftAreaWidth - rightAreaWidth
                if measured > 60, measured < screenWidth / 2 { width = measured }
            }
            return IslandNotchMetrics(width: width, height: safeAreaTop, isVirtual: false)
        }
        guard style == .notch else { return nil }
        return IslandNotchMetrics(
            width: fallbackNotchWidth, height: max(menuBarHeight, minimumMenuBarHeight), isVirtual: true
        )
    }

    /// Bir ekranı gizlemek, görünür son ekranı da gizliyorsa izin verilmez.
    static func canHide(_ id: String, among displays: [IslandDisplayInfo], hidden: Set<String>) -> Bool {
        let visible = displays.filter { !hidden.contains($0.id) }
        return !(visible.count == 1 && visible[0].id == id)
    }
}

// MARK: - Tercihler

/// `island.screen.*` tercihleri. Ekran başına değerler tek bir Codable sözlükte, ekran UUID'siyle tutulur;
/// bağlı olmayan ekranların ayarları silinmez.
struct IslandScreenPreferences: @unchecked Sendable {
    static let targetKey = "island.screen.target"
    static let displaysKey = "island.screen.displays"
    /// Tercih değişince yayımlanır; yüzeyler yeniden konumlanır, Ayarlar yenilenir.
    static let didChange = Notification.Name("com.macmaxxing.island.screen.preferencesDidChange")
    static var shared: IslandScreenPreferences { IslandScreenPreferences(defaults: .standard) }

    let defaults: UserDefaults
    var notifies = true

    init(defaults: UserDefaults, notifies: Bool = true) {
        self.defaults = defaults
        self.notifies = notifies
    }

    var target: IslandTargetScreen {
        get { IslandTargetScreen(storageValue: defaults.string(forKey: Self.targetKey)) }
        nonmutating set {
            defaults.set(newValue.storageValue, forKey: Self.targetKey)
            changed()
        }
    }

    var displaySettings: [String: IslandDisplaySettings] {
        get {
            guard let data = defaults.data(forKey: Self.displaysKey),
                  let decoded = try? JSONDecoder().decode([String: IslandDisplaySettings].self, from: data)
            else { return [:] }
            return decoded
        }
        nonmutating set {
            // Varsayılan değerler saklanmaz; bağlı olmayan ekranlar ise bilerek budanmaz.
            let trimmed = newValue.filter { $0.value != IslandDisplaySettings() }
            if trimmed.isEmpty {
                defaults.removeObject(forKey: Self.displaysKey)
            } else if let data = try? JSONEncoder().encode(trimmed) {
                defaults.set(data, forKey: Self.displaysKey)
            }
            changed()
        }
    }

    var hiddenIDs: Set<String> {
        Set(displaySettings.filter { $0.value.hidden }.keys)
    }

    func settings(for id: String) -> IslandDisplaySettings { displaySettings[id] ?? IslandDisplaySettings() }

    func setHidden(_ hidden: Bool, for id: String) {
        var all = displaySettings
        var value = all[id] ?? IslandDisplaySettings()
        value.hidden = hidden
        all[id] = value
        displaySettings = all
    }

    func setCapsuleSize(_ percentage: Int?, for id: String) {
        var all = displaySettings
        var value = all[id] ?? IslandDisplaySettings()
        value.capsuleSizePercentage = percentage
        all[id] = value
        displaySettings = all
    }

    func setGlassMaterial(_ material: LiquidGlassMaterial?, for id: String) {
        var all = displaySettings
        var value = all[id] ?? IslandDisplaySettings()
        value.glassMaterial = material
        all[id] = value
        displaySettings = all
    }

    /// Ekrana özel kapsül boyutu ya da genel değer (üst tutamaç ve kayan oynatıcı).
    @MainActor
    func effectiveCapsuleSize(global: Int, on screen: NSScreen?) -> Int {
        guard let screen else { return global }
        return settings(for: IslandScreenResolver.displayID(of: screen)).effectiveCapsuleSize(global: global)
    }

    func setStyle(_ style: IslandNotchlessStyle, for id: String) {
        var all = displaySettings
        var value = all[id] ?? IslandDisplaySettings()
        value.style = style
        all[id] = value
        displaySettings = all
    }

    private func changed() {
        guard notifies else { return }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

// MARK: - AppKit sarmalayıcı

extension IslandScreenResolver {
    @MainActor
    static func displayID(of screen: NSScreen) -> String {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return "screen-\(screen.localizedName)"
        }
        let cgID = CGDirectDisplayID(number.uint32Value)
        if let uuid = CGDisplayCreateUUIDFromDisplayID(cgID)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) as String? {
            return string
        }
        return "display-\(cgID)"
    }

    @MainActor
    static func displayInfo(for screen: NSScreen) -> IslandDisplayInfo {
        let isBuiltIn: Bool = {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return false
            }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
        }()
        return IslandDisplayInfo(
            id: displayID(of: screen), name: screen.localizedName, isBuiltIn: isBuiltIn,
            hasNotch: screen.safeAreaInsets.top > 0, frame: screen.frame
        )
    }

    @MainActor
    static func connectedDisplays() -> [IslandDisplayInfo] {
        NSScreen.screens.map(displayInfo(for:))
    }

    /// Menü çubuğu yüksekliği (çentiksiz ekranda sanal çentiğin yüksekliği).
    @MainActor
    static func menuBarHeight(of screen: NSScreen) -> CGFloat {
        max(screen.frame.maxY - screen.visibleFrame.maxY, 0)
    }

    /// Ekranın gerçek ya da sentezlenmiş çentiği; yüzen kapsül kullanılan ekranda `nil`.
    @MainActor
    static func notchMetrics(
        for screen: NSScreen, preferences: IslandScreenPreferences = .shared
    ) -> IslandNotchMetrics? {
        let safeAreaTop = screen.safeAreaInsets.top
        let style = safeAreaTop > 0 ? IslandNotchlessStyle.island : preferences.settings(for: displayID(of: screen)).style
        return notchMetrics(
            safeAreaTop: safeAreaTop,
            screenWidth: screen.frame.width,
            leftAreaWidth: screen.auxiliaryTopLeftArea?.width,
            rightAreaWidth: screen.auxiliaryTopRightArea?.width,
            menuBarHeight: menuBarHeight(of: screen),
            style: style
        )
    }

    /// Tercihlere göre adanın, hapın ve HUD'un kullanacağı ekran.
    @MainActor
    static func currentTarget(preferences: IslandScreenPreferences = .shared) -> NSScreen? {
        resolvedScreen(explicit: nil, preferences: preferences)
    }

    /// Belirli bir ekranda yapılan açık bir hareket için ekran: gizli değilse aynı ekran, yoksa hedef ekran.
    @MainActor
    static func screenForOpening(
        preferred: NSScreen?, preferences: IslandScreenPreferences = .shared
    ) -> NSScreen? {
        resolvedScreen(explicit: preferred.map(displayID(of:)), preferences: preferences)
    }

    /// Ada bu ekranda gösterilebilir mi (kullanıcı gizlemediyse).
    @MainActor
    static func isAllowed(_ screen: NSScreen, preferences: IslandScreenPreferences = .shared) -> Bool {
        !preferences.hiddenIDs.contains(displayID(of: screen))
    }

    @MainActor
    private static func resolvedScreen(explicit: String?, preferences: IslandScreenPreferences) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return NSScreen.main }
        let id = resolve(
            displays: screens.map(displayInfo(for:)),
            pointer: NSEvent.mouseLocation,
            mainID: NSScreen.main.map(displayID(of:)),
            target: preferences.target,
            hidden: preferences.hiddenIDs,
            explicit: explicit
        )
        return screens.first(where: { displayID(of: $0) == id }) ?? NSScreen.main
    }
}
