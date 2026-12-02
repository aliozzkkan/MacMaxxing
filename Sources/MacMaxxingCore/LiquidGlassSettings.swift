import Foundation

public enum LiquidGlassMaterial: String, CaseIterable, Equatable, Sendable {
    /// Yoğun, buzlu cam: içerik her zeminde okunur.
    case deep
    /// İnce, berrak cam: arkadaki masaüstü görünür.
    case clear
    /// Cam yok: düz siyah yüzey. En düşük güç tüketimi; mevcut tüm düz yüzey yolları yeniden kullanılır.
    case solid

    /// Gerçek cam çizen türler; cam tonu ve panel teması yalnızca bunlar için anlamlıdır.
    public var isGlass: Bool { self != .solid }

    public var title: String {
        switch self {
        case .deep: return L10n.tr("Derin Cam")
        case .clear: return L10n.tr("Şeffaf Cam")
        case .solid: return L10n.tr("Düz Siyah")
        }
    }

    public var summary: String {
        switch self {
        case .deep: return L10n.tr("Yoğun buzlu cam; içerik her zeminde rahat okunur.")
        case .clear: return L10n.tr("Panelin tamamı arkadaki masaüstünü gösteren şeffaf cam olur.")
        case .solid: return L10n.tr("Cam yok: düz siyah yüzey. En az güç harcayan görünüm.")
        }
    }
}

/// Camın üzerine verilen ton: nötr, vurgu rengini izleyen veya özel bir renk.
public enum LiquidGlassTint: Equatable, Sendable {
    case neutral
    case accent
    case custom(AppColorValue)

    /// UserDefaults'ta tek bir metin olarak saklanır: `neutral`, `accent` veya altı haneli hex.
    public var storageValue: String {
        switch self {
        case .neutral: return "neutral"
        case .accent: return "accent"
        case .custom(let color): return color.rawValue
        }
    }

    /// Geçersiz veya boş değer nötre düşer.
    public init(storageValue: String?) {
        let trimmed = storageValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch trimmed {
        case "", "neutral": self = .neutral
        case "accent": self = .accent
        default:
            if let color = AppColorValue(rawValue: trimmed) { self = .custom(color) } else { self = .neutral }
        }
    }

    /// Ton verilmişse çizilecek renk; nötrde `nil`.
    public func resolvedColor(accent: AppColorValue) -> AppColorValue? {
        switch self {
        case .neutral: return nil
        case .accent: return accent
        case .custom(let color): return color
        }
    }
}

/// Cam tonunun metin okunurluğunu bozmaması için en yüksek karışım oranını hesaplar.
/// Ton, koyu temada siyahın, açık temada beyazın üzerine karıştırılır; koyu temada beyaz,
/// açık temada koyu metinle en az `minimumContrast` oranı korunur.
public enum LiquidGlassTintContrast {
    public static let minimumContrast = 4.5
    /// Tonun, kontrast sınırı dışında, hiçbir zaman aşmayacağı karışım oranı.
    public static let strongestWash = 0.34
    static let lightInk = (red: 0.06, green: 0.07, blue: 0.1)

    private static func channels(_ color: AppColorValue) -> (Double, Double, Double) {
        let value = UInt64(color.rawValue, radix: 16) ?? 0
        return (Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
    }

    /// WCAG göreli parlaklığı (sRGB bileşenleri 0...1).
    public static func luminance(red: Double, green: Double, blue: Double) -> Double {
        func linear(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    public static func contrastRatio(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Tonun zemine `opacity` oranında karışmasından sonra metinle ölçülen kontrast.
    public static func contrast(of color: AppColorValue, opacity: Double, isLight: Bool) -> Double {
        let c = channels(color)
        let base = isLight ? 1.0 : 0.0
        let a = min(max(opacity, 0), 1)
        let mixed = luminance(
            red: base + (c.0 - base) * a, green: base + (c.1 - base) * a, blue: base + (c.2 - base) * a
        )
        let ink = isLight
            ? luminance(red: lightInk.red, green: lightInk.green, blue: lightInk.blue)
            : 1.0
        return contrastRatio(mixed, ink)
    }

    /// İstenen karışım oranını, metin okunurluğunu koruyacak şekilde kısar.
    public static func clampedOpacity(requested: Double, color: AppColorValue, isLight: Bool) -> Double {
        let wanted = min(max(requested, 0), strongestWash)
        if contrast(of: color, opacity: wanted, isLight: isLight) >= minimumContrast { return wanted }
        var low = 0.0
        var high = wanted
        for _ in 0..<24 {
            let mid = (low + high) / 2
            if contrast(of: color, opacity: mid, isLight: isLight) >= minimumContrast { low = mid } else { high = mid }
        }
        return low
    }
}

/// Vurgu rengi için hazır, dengeli 12 renk (koyu ve açık camda okunur). İlki varsayılan mavidir.
public enum AccentColorPalette {
    public struct Swatch: Equatable, Sendable {
        public let id: String
        public let name: String
        public let color: AppColorValue
    }

    public static var swatches: [Swatch] {
        [
            Swatch(id: "blue", name: L10n.tr("Mavi"), color: AppColorValue(red: 70, green: 155, blue: 255)),
            Swatch(id: "sky", name: L10n.tr("Gökyüzü"), color: AppColorValue(red: 90, green: 200, blue: 250)),
            Swatch(id: "teal", name: L10n.tr("Turkuaz"), color: AppColorValue(red: 48, green: 200, blue: 190)),
            Swatch(id: "green", name: L10n.tr("Yeşil"), color: AppColorValue(red: 60, green: 200, blue: 115)),
            Swatch(id: "lime", name: L10n.tr("Limon yeşili"), color: AppColorValue(red: 160, green: 215, blue: 75)),
            Swatch(id: "amber", name: L10n.tr("Kehribar"), color: AppColorValue(red: 250, green: 195, blue: 60)),
            Swatch(id: "orange", name: L10n.tr("Turuncu"), color: AppColorValue(red: 255, green: 150, blue: 60)),
            Swatch(id: "red", name: L10n.tr("Kırmızı"), color: AppColorValue(red: 255, green: 95, blue: 90)),
            Swatch(id: "pink", name: L10n.tr("Pembe"), color: AppColorValue(red: 255, green: 105, blue: 170)),
            Swatch(id: "orchid", name: L10n.tr("Orkide"), color: AppColorValue(red: 215, green: 110, blue: 230)),
            Swatch(id: "purple", name: L10n.tr("Mor"), color: AppColorValue(red: 170, green: 110, blue: 255)),
            Swatch(id: "indigo", name: L10n.tr("Çivit"), color: AppColorValue(red: 112, green: 118, blue: 255))
        ]
    }
}

/// Liquid Glass açıkken panelin koyu mu açık mı çizileceği.
public enum LiquidGlassPanelTheme: String, CaseIterable, Equatable, Sendable {
    /// Varsayılan: panel her zaman koyu cam.
    case dark
    /// Açık cam; menü çubuğunun arkasında kalan bölge siyahtır.
    case light
    /// macOS görünümünü izler.
    case system

    public var title: String {
        switch self {
        case .dark: return L10n.tr("Koyu")
        case .light: return L10n.tr("Açık")
        case .system: return L10n.tr("Sistem")
        }
    }

    public var summary: String {
        switch self {
        case .dark: return L10n.tr("Panel her zaman koyu cam olur.")
        case .light: return L10n.tr("Panel açık cam olur.")
        case .system: return L10n.tr("Panel macOS'in açık veya koyu görünümünü izler.")
        }
    }

    /// Sistem görünümüne göre panelin açık çizilip çizilmeyeceği.
    public func isLight(systemIsDark: Bool) -> Bool {
        switch self {
        case .dark: return false
        case .light: return true
        case .system: return !systemIsDark
        }
    }
}

/// Uygulamanın varsayılan görünümü (v2.0). Ayarlardan tek anahtarla kapatılabilir;
/// kapalıyken klasik görünüm birebir korunur. Alt seçenekler yalnızca `isEnabled`
/// açıkken etkilidir. Kayıtlı bir seçimi olan kullanıcının değeri korunur.
public struct LiquidGlassAppearance: Equatable, Sendable {
    public let isEnabled: Bool
    public let material: LiquidGlassMaterial
    /// Panel çerçeve animasyonu yerine çentikten büyüyen yaylı şekil morph'u.
    public let usesMorphTransition: Bool
    /// Kartlarda yarı saydam yüzey, ince ışık kenarı ve daha hafif başlıklar.
    public let usesMinimalCards: Bool
    /// Medya kartında kapak rengini vurgu olarak kullanır ve dalga formu gösterir.
    public let usesMediaArtworkTint: Bool
    /// Düşük Güç Modu açıkken cam yerine düz siyah yüzey kullanır.
    public let usesSolidInLowPowerMode: Bool
    /// Açık panel, bir alt sekme çubuğu olan tek bir ada olarak açılır; widget ızgarası Widgetlar sekmesine taşınır.
    public let usesIslandLayout: Bool
    /// Panelin koyu/açık teması; yalnızca cam gerçekten çizilirken etkilidir.
    public let panelTheme: LiquidGlassPanelTheme
    /// Camın üzerindeki renk tonu; yalnızca gerçek cam çizilirken etkilidir. Medya kapak rengi bundan bağımsızdır.
    public let glassTint: LiquidGlassTint

    public static let `default` = LiquidGlassAppearance()

    public init(
        isEnabled: Bool = true,
        material: LiquidGlassMaterial = .deep,
        usesMorphTransition: Bool = true,
        usesMinimalCards: Bool = true,
        usesMediaArtworkTint: Bool = true,
        usesSolidInLowPowerMode: Bool = true,
        usesIslandLayout: Bool = true,
        panelTheme: LiquidGlassPanelTheme = .dark,
        glassTint: LiquidGlassTint = .neutral
    ) {
        self.isEnabled = isEnabled
        self.material = material
        self.usesMorphTransition = usesMorphTransition
        self.usesMinimalCards = usesMinimalCards
        self.usesMediaArtworkTint = usesMediaArtworkTint
        self.usesSolidInLowPowerMode = usesSolidInLowPowerMode
        self.usesIslandLayout = usesIslandLayout
        self.panelTheme = panelTheme
        self.glassTint = glassTint
    }

    public func withPanelTheme(_ theme: LiquidGlassPanelTheme) -> LiquidGlassAppearance {
        LiquidGlassAppearance(
            isEnabled: isEnabled, material: material, usesMorphTransition: usesMorphTransition,
            usesMinimalCards: usesMinimalCards, usesMediaArtworkTint: usesMediaArtworkTint,
            usesSolidInLowPowerMode: usesSolidInLowPowerMode, usesIslandLayout: usesIslandLayout,
            panelTheme: theme, glassTint: glassTint
        )
    }

    public func withMaterial(_ newMaterial: LiquidGlassMaterial) -> LiquidGlassAppearance {
        LiquidGlassAppearance(
            isEnabled: isEnabled, material: newMaterial, usesMorphTransition: usesMorphTransition,
            usesMinimalCards: usesMinimalCards, usesMediaArtworkTint: usesMediaArtworkTint,
            usesSolidInLowPowerMode: usesSolidInLowPowerMode, usesIslandLayout: usesIslandLayout,
            panelTheme: panelTheme, glassTint: glassTint
        )
    }

    public func withGlassTint(_ tint: LiquidGlassTint) -> LiquidGlassAppearance {
        LiquidGlassAppearance(
            isEnabled: isEnabled, material: material, usesMorphTransition: usesMorphTransition,
            usesMinimalCards: usesMinimalCards, usesMediaArtworkTint: usesMediaArtworkTint,
            usesSolidInLowPowerMode: usesSolidInLowPowerMode, usesIslandLayout: usesIslandLayout,
            panelTheme: panelTheme, glassTint: tint
        )
    }

    /// Açık panel yalnızca gerçek cam çizilirken (düz siyah yüzeyde değil) geçerlidir.
    public func lightPanelActive(
        reduceTransparency: Bool, lowPowerMode: Bool, systemIsDark: Bool
    ) -> Bool {
        effectiveMaterial(reduceTransparency: reduceTransparency, lowPowerMode: lowPowerMode) != nil
            && panelTheme.isLight(systemIsDark: systemIsDark)
    }

    /// Ana anahtar açıkken etkin olan alt özellikler.
    public var morphTransitionActive: Bool { isEnabled && usesMorphTransition }
    public var minimalCardsActive: Bool { isEnabled && usesMinimalCards }
    public var mediaArtworkTintActive: Bool { isEnabled && usesMediaArtworkTint }
    public var islandLayoutActive: Bool { isEnabled && usesIslandLayout }

    /// Erişilebilirlik ve güç durumuna göre o an çizilecek cam türü; `nil` düz yüzey demektir.
    public func effectiveMaterial(reduceTransparency: Bool, lowPowerMode: Bool) -> LiquidGlassMaterial? {
        guard isEnabled, !reduceTransparency else { return nil }
        if lowPowerMode && usesSolidInLowPowerMode { return nil }
        // Düz Siyah seçiliyse cam yoktur; ton ve açık tema da bu yolda uygulanmaz.
        return material.isGlass ? material : nil
    }
}

/// Çentiğin yanında beliren canlı aktivitelerin türleri.
