import Foundation

public enum AppTheme: String, Equatable, Sendable {
    case system
    case light
    case dark
}

public struct AppColorValue: RawRepresentable, Equatable, Hashable, Sendable {
    public let rawValue: String

    public init?(rawValue: String) {
        let normalized = rawValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .uppercased()
        guard normalized.count == 6,
              normalized.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        self.rawValue = normalized
    }

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.rawValue = String(format: "%02X%02X%02X", red, green, blue)
    }
}

/// Fiziksel çentiği dashboard gövdesine bağlayan üst bölümün şekli.
public enum DashboardNotchConnectorStyle: String, CaseIterable, Equatable, Sendable {
    case classic
    case island
    case wave
    case compact
    case stepped
    case liquid

    public var title: String {
        switch self {
        case .classic: return L10n.tr("Klasik")
        case .island: return L10n.tr("Ada")
        case .wave: return L10n.tr("Dalga")
        case .compact: return L10n.tr("Kompakt")
        case .stepped: return L10n.tr("Kademeli")
        case .liquid: return L10n.tr("Akışkan")
        }
    }

    public var summary: String {
        switch self {
        case .classic: return L10n.tr("Mevcut yumuşak omuzlu bağlantı.")
        case .island: return L10n.tr("Dynamic Island gibi içe kıvrılan kısa köşeler.")
        case .wave: return L10n.tr("Geniş ve çok yumuşak bir S eğrisi.")
        case .compact: return L10n.tr("Daha kısa omuzlarla toplu bir geçiş.")
        case .stepped: return L10n.tr("Kısa bir basamakla iki aşamada yumuşakça iner.")
        case .liquid: return L10n.tr("Damla gibi dolgun, akışkan bir geçiş.")
        }
    }
}

/// Liquid Glass görünümünde panel yüzeyinin cam türü.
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
public enum LiveActivityKind: String, CaseIterable, Equatable, Sendable {
    case media
    case charging
    case devices
    case meetings
    case aiUsage
    case timers
    case agents
    case downloads
    case recording
    case builds
    case calls
    case notifications
    /// Yan bilgiler (saat, tarih, sonraki etkinlik, pil); kendi anahtarıyla kapalı başlar.
    case ambient
    /// Kopyalama ve gelen AirDrop için kısa geri bildirim.
    case clipboard
    /// Mikrofon veya kamera kullanımdayken gösterge.
    case privacy
    /// Kritik pil, dolan disk ve aşırı ısınma uyarıları.
    case systemAlerts

    /// 2.0 betasında `enabledLiveActivities` anahtarıyla saklanan ilk türler. Sonradan eklenen
    /// türler bu eski kayıtta bulunmadığı için kapalı sayılmaz.
    public static let legacyStoredKinds: Set<LiveActivityKind> = [
        .media, .charging, .devices, .meetings, .aiUsage, .timers, .agents
    ]

    /// Saklanan seçimden etkin türleri çıkarır. Yeni kayıt kapatılan türleri tutar; böylece
    /// ileride eklenen bir tür varsayılan olarak açık gelir.
    public static func enabledKinds(storedDisabled: [String]?, legacyStoredEnabled: [String]?) -> Set<LiveActivityKind>? {
        if let storedDisabled {
            return Set(allCases).subtracting(storedDisabled.compactMap(LiveActivityKind.init(rawValue:)))
        }
        guard let legacyStoredEnabled else { return nil }
        let enabled = Set(legacyStoredEnabled.compactMap(LiveActivityKind.init(rawValue:)))
        return Set(allCases).subtracting(legacyStoredKinds.subtracting(enabled))
    }

    public var title: String {
        switch self {
        case .media: return L10n.tr("Çalan medya")
        case .charging: return L10n.tr("Şarj")
        case .devices: return L10n.tr("Bluetooth cihazları")
        case .meetings: return L10n.tr("Yaklaşan toplantı")
        case .aiUsage: return L10n.tr("AI kullanım limiti")
        case .timers: return L10n.tr("Zamanlayıcılar")
        case .agents: return L10n.tr("AI ajanları")
        case .downloads: return L10n.tr("İndirmeler")
        case .recording: return L10n.tr("Ekran kaydı")
        case .builds: return L10n.tr("Xcode derlemeleri")
        case .calls: return L10n.tr("Görüşmeler")
        case .notifications: return L10n.tr("Bildirimler")
        case .ambient: return L10n.tr("Yan bilgiler")
        case .clipboard: return L10n.tr("Pano ve AirDrop")
        case .privacy: return L10n.tr("Mikrofon ve kamera")
        case .systemAlerts: return L10n.tr("Sistem uyarıları")
        }
    }
}

/// Liquid Glass ile gelen, panel kapalıyken çalışan ek çentik özellikleri.
/// Her biri Ayarlar'dan ayrı ayrı açılıp kapanır. Canlı aktiviteler ve sistem
/// göstergesi açık başlar; masaüstünde kendiliğinden pencere açan yüzen oynatıcı
/// ile özel sistem API'si kullanan kilit ekranı oynatıcısı kapalı başlar.
public struct NotchExtrasPreferences: Equatable, Sendable {
    /// Panel kapalıyken çentiğin iki yanında canlı aktiviteleri gösterir.
    public let liveActivitiesEnabled: Bool
    public let enabledLiveActivities: Set<LiveActivityKind>
    /// Ses ve parlaklık değişimini çentikten büyüyen göstergeyle gösterir.
    public let systemHUDEnabled: Bool
    /// Masaüstünde sürüklenebilir, her zaman üstte duran cam oynatıcı.
    public let floatingPlayerEnabled: Bool
    /// Kilit ekranında çalan parçayı gösteren cam oynatıcı (özel sistem API'si kullanır).
    public let lockScreenPlayerEnabled: Bool
    /// Kilit ekranı widget satırında gösterilecek türler (sıralı; sıra ekrandaki sırayı belirler).
    public let lockScreenWidgets: [LockScreenWidgetKind]
    /// Dalga formu çalan müziğin gerçek ses düzeyine tepki verir (sistem ses kaydı izni gerekir; varsayılan kapalı).
    public let audioReactiveWaveform: Bool

    public static let `default` = NotchExtrasPreferences()

    public init(
        liveActivitiesEnabled: Bool = true,
        enabledLiveActivities: Set<LiveActivityKind> = Set(LiveActivityKind.allCases),
        systemHUDEnabled: Bool = true,
        floatingPlayerEnabled: Bool = false,
        lockScreenPlayerEnabled: Bool = false,
        lockScreenWidgets: [LockScreenWidgetKind] = LockScreenWidgetKind.defaultEnabled,
        audioReactiveWaveform: Bool = false
    ) {
        self.liveActivitiesEnabled = liveActivitiesEnabled
        self.enabledLiveActivities = enabledLiveActivities
        self.systemHUDEnabled = systemHUDEnabled
        self.floatingPlayerEnabled = floatingPlayerEnabled
        self.lockScreenPlayerEnabled = lockScreenPlayerEnabled
        self.lockScreenWidgets = LockScreenWidgetKind.sanitized(lockScreenWidgets)
        self.audioReactiveWaveform = audioReactiveWaveform
    }

    public func isActive(_ kind: LiveActivityKind) -> Bool {
        liveActivitiesEnabled && enabledLiveActivities.contains(kind)
    }

    /// Yalnızca verilen alanları değiştirerek yeni bir kopya üretir.
    public func updating(
        liveActivitiesEnabled: Bool? = nil,
        enabledLiveActivities: Set<LiveActivityKind>? = nil,
        systemHUDEnabled: Bool? = nil,
        floatingPlayerEnabled: Bool? = nil,
        lockScreenPlayerEnabled: Bool? = nil,
        lockScreenWidgets: [LockScreenWidgetKind]? = nil,
        audioReactiveWaveform: Bool? = nil
    ) -> NotchExtrasPreferences {
        NotchExtrasPreferences(
            liveActivitiesEnabled: liveActivitiesEnabled ?? self.liveActivitiesEnabled,
            enabledLiveActivities: enabledLiveActivities ?? self.enabledLiveActivities,
            systemHUDEnabled: systemHUDEnabled ?? self.systemHUDEnabled,
            floatingPlayerEnabled: floatingPlayerEnabled ?? self.floatingPlayerEnabled,
            lockScreenPlayerEnabled: lockScreenPlayerEnabled ?? self.lockScreenPlayerEnabled,
            lockScreenWidgets: lockScreenWidgets ?? self.lockScreenWidgets,
            audioReactiveWaveform: audioReactiveWaveform ?? self.audioReactiveWaveform
        )
    }
}

public struct DashboardAppearance: Equatable, Sendable {
    public static let notchConnectorWidthRange = 0...200

    public let backgroundColor: AppColorValue
    public let widgetColor: AppColorValue
    public let buttonColor: AppColorValue
    public let borderColor: AppColorValue
    public let usesDarkOverlay: Bool
    public let notchConnectorStyle: DashboardNotchConnectorStyle
    /// Çentik bağlantısının yatay ölçeği; %100 varsayılan tasarımdır.
    public let notchConnectorWidthPercentage: Int
    public let liquidGlass: LiquidGlassAppearance
    public let notchExtras: NotchExtrasPreferences

    public static let `default` = DashboardAppearance(
        backgroundColor: AppColorValue(red: 0, green: 0, blue: 0),
        // Anlık Güç kartının nötr, koyu yüzeyi bütün widgetlar için ortak varsayılandır.
        widgetColor: AppColorValue(red: 31, green: 38, blue: 35),
        buttonColor: AppColorValue(red: 70, green: 155, blue: 255),
        borderColor: AppColorValue(red: 255, green: 255, blue: 255),
        usesDarkOverlay: true
    )

    public init(
        backgroundColor: AppColorValue,
        widgetColor: AppColorValue,
        buttonColor: AppColorValue,
        borderColor: AppColorValue,
        usesDarkOverlay: Bool = true,
        notchConnectorStyle: DashboardNotchConnectorStyle = .classic,
        notchConnectorWidthPercentage: Int = 100,
        liquidGlass: LiquidGlassAppearance = .default,
        notchExtras: NotchExtrasPreferences = .default
    ) {
        self.backgroundColor = backgroundColor
        self.widgetColor = widgetColor
        self.buttonColor = buttonColor
        self.borderColor = borderColor
        self.usesDarkOverlay = usesDarkOverlay
        self.notchConnectorStyle = notchConnectorStyle
        self.liquidGlass = liquidGlass
        self.notchExtras = notchExtras
        self.notchConnectorWidthPercentage = min(
            max(notchConnectorWidthPercentage, Self.notchConnectorWidthRange.lowerBound),
            Self.notchConnectorWidthRange.upperBound
        )
    }
}

public enum DashboardPageTransitionAxis: String, CaseIterable, Codable, Equatable, Sendable {
    case horizontal
    case vertical

    public var title: String {
        switch self {
        case .horizontal: return L10n.tr("Sağdan sola")
        case .vertical: return L10n.tr("Yukarıdan aşağıya")
        }
    }
}

public struct DashboardPage: Codable, Equatable, Identifiable, Sendable {
    public enum NameKind: Codable, Equatable, Sendable {
        case custom
        case home
        case numbered(Int)
    }
    public var nameKind: NameKind
    public var displayName: String {
        switch nameKind {
        case .custom: return name
        case .home: return L10n.tr("Ana Sayfa")
        case .numbered(let number): return L10n.tr("Sayfa \(number)")
        }
    }
    public let id: UUID
    public var name: String
    public var visibleWidgets: [DashboardWidgetID]
    public var widgetSizes: [DashboardWidgetID: AppWidgetSize]
    public var widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
    public var canvasSize: WidgetCanvasSize
    public var dashboardTemplateID: String?

    public init(
        id: UUID = UUID(),
        name: String,
        nameKind: NameKind = .custom,
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        widgetPlacements: [DashboardWidgetID: AppWidgetPlacement],
        canvasSize: WidgetCanvasSize,
        dashboardTemplateID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.nameKind = nameKind
        self.visibleWidgets = visibleWidgets
        self.widgetSizes = widgetSizes
        self.widgetPlacements = widgetPlacements
        self.canvasSize = canvasSize
        self.dashboardTemplateID = dashboardTemplateID
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, nameKind, visibleWidgets, widgetSizes, widgetPlacements, canvasSize, dashboardTemplateID
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        // Ids are read as plain strings so an id this version does not know
        // (a removed widget, a newer package) is dropped instead of failing the page.
        visibleWidgets = try values.decode([String].self, forKey: .visibleWidgets)
            .compactMap(DashboardWidgetID.init(storedValue:))
        widgetSizes = try Self.decodeWidgetDictionary(AppWidgetSize.self, from: values, forKey: .widgetSizes)
        widgetPlacements = try Self.decodeWidgetDictionary(AppWidgetPlacement.self, from: values, forKey: .widgetPlacements)
        canvasSize = try values.decode(WidgetCanvasSize.self, forKey: .canvasSize)
        dashboardTemplateID = try values.decodeIfPresent(String.self, forKey: .dashboardTemplateID)
        nameKind = try values.decodeIfPresent(NameKind.self, forKey: .nameKind)
            ?? Self.legacyNameKind(id: id, name: name)
    }

    /// Writes the current format: widget dictionaries become JSON objects keyed
    /// by `DashboardWidgetID.storedValue` (`"package:app.x"`).
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(nameKind, forKey: .nameKind)
        try values.encode(visibleWidgets.map(\.storedValue), forKey: .visibleWidgets)
        try values.encode(Self.storedDictionary(widgetSizes), forKey: .widgetSizes)
        try values.encode(Self.storedDictionary(widgetPlacements), forKey: .widgetPlacements)
        try values.encode(canvasSize, forKey: .canvasSize)
        try values.encodeIfPresent(dashboardTemplateID, forKey: .dashboardTemplateID)
    }

    /// The page as versions before downloadable widgets understand it: only
    /// built-in widgets, raw-value keyed dictionaries in Swift's synthesized
    /// key/value array form. Package widgets are left out so an older app reads
    /// a valid layout, except packages that replaced a built-in: those are written
    /// as that built-in (`LegacyPackageMapping`).
    public var legacyBuiltInRepresentation: some Encodable & Sendable {
        LegacyDashboardPage(
            id: id,
            name: name,
            nameKind: nameKind,
            visibleWidgets: LegacyPackageMapping.legacyWidgets(visibleWidgets),
            widgetSizes: LegacyPackageMapping.legacyDictionary(widgetSizes),
            widgetPlacements: LegacyPackageMapping.legacyDictionary(widgetPlacements),
            canvasSize: canvasSize,
            dashboardTemplateID: dashboardTemplateID
        )
    }

    private static func storedDictionary<Value>(_ dictionary: [DashboardWidgetID: Value]) -> [String: Value] {
        Dictionary(uniqueKeysWithValues: dictionary.map { ($0.key.storedValue, $0.value) })
    }

    /// Accepts both the current JSON-object form and the legacy key/value array
    /// form (`["calendar", {...}, ...]`), dropping keys that are not valid ids.
    private static func decodeWidgetDictionary<Value: Decodable>(
        _ valueType: Value.Type,
        from values: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> [DashboardWidgetID: Value] {
        var result: [DashboardWidgetID: Value] = [:]
        if let keyed = try? values.decode([String: Value].self, forKey: key) {
            for (storedValue, value) in keyed {
                guard let widget = DashboardWidgetID(storedValue: storedValue) else { continue }
                result[widget] = value
            }
            return result
        }
        var pairs = try values.nestedUnkeyedContainer(forKey: key)
        while !pairs.isAtEnd {
            let storedValue = try pairs.decode(String.self)
            let value = try pairs.decode(Value.self)
            guard let widget = DashboardWidgetID(storedValue: storedValue) else { continue }
            result[widget] = value
        }
        return result
    }

    private static func legacyNameKind(id: UUID, name: String) -> NameKind {
        // Old versions persisted translated defaults without recording their origin.
        // Match only exact generated names; all other user text stays verbatim.
        for language in L10n.availableLanguages {
            if id == AppSettings.defaultDashboardPageID,
               name == L10n.localized("Ana Sayfa", preferredLanguages: [language]) {
                return .home
            }
            let format = L10n.localized("Sayfa %1$@", preferredLanguages: [language])
            for number in 1...AppSettings.maximumDashboardPageCount {
                if name == String(format: format, String(number)) { return .numbered(number) }
            }
        }
        return .custom
    }
}

/// Mirrors the `DashboardPage` encoding shipped before downloadable widgets.
private struct LegacyDashboardPage: Encodable, Sendable {
    let id: UUID
    let name: String
    let nameKind: DashboardPage.NameKind
    /// `LegacyWidgetRawValue` strings: the pre-package built-in ids the old keys hold.
    let visibleWidgets: [String]
    let widgetSizes: [String: AppWidgetSize]
    let widgetPlacements: [String: AppWidgetPlacement]
    let canvasSize: WidgetCanvasSize
    let dashboardTemplateID: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, nameKind, visibleWidgets, widgetSizes, widgetPlacements, canvasSize, dashboardTemplateID
    }

    /// Same shape as the synthesized encoding (dictionaries as `[key, value, …]` arrays), but
    /// in a stable key order: an unchanged layout must encode to identical bytes so saving it
    /// again does not rewrite the preference.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(nameKind, forKey: .nameKind)
        try container.encode(visibleWidgets, forKey: .visibleWidgets)
        try Self.encodeOrdered(widgetSizes, in: &container, forKey: .widgetSizes)
        try Self.encodeOrdered(widgetPlacements, in: &container, forKey: .widgetPlacements)
        try container.encode(canvasSize, forKey: .canvasSize)
        try container.encodeIfPresent(dashboardTemplateID, forKey: .dashboardTemplateID)
    }

    private static func encodeOrdered<Value: Encodable>(
        _ dictionary: [String: Value],
        in container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        var pairs = container.nestedUnkeyedContainer(forKey: key)
        for (widget, value) in dictionary.sorted(by: { $0.key < $1.key }) {
            try pairs.encode(widget)
            try pairs.encode(value)
        }
    }
}

public enum AppWidgetSize: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case oneByOne = "1x1"
    case twoByOne = "2x1"
    case threeByOne = "3x1"
    case fourByOne = "4x1"
    case twoByTwo = "2x2"
    case threeByTwo = "3x2"
    case fourByTwo = "4x2"
    case twoByThree = "2x3"
    case threeByThree = "3x3"
    case fourByThree = "4x3"
    case twoByFour = "2x4"
    case fourByFour = "4x4"
    case eightByFour = "8x4"

    public init?(storedRawValue: String) {
        if let size = AppWidgetSize(rawValue: storedRawValue) {
            self = size
            return
        }

        switch storedRawValue {
        case "small":
            self = .twoByOne
        case "medium":
            self = .threeByOne
        case "wide":
            self = .fourByOne
        case "vertical":
            self = .twoByTwo
        case "square":
            self = .threeByTwo
        case "large":
            self = .fourByTwo
        default:
            return nil
        }
    }
}

public struct WidgetCanvasSize: RawRepresentable, Equatable, Hashable, Sendable, Codable {
    public let columns: Int
    public let rows: Int

    public static let allowedColumnRange = 5...16
    public static let allowedRowRange = 2...4
    public static let allowed: [WidgetCanvasSize] = allowedRowRange.flatMap { rows in
        allowedColumnRange.map { columns in
            WidgetCanvasSize(columns: columns, rows: rows)
        }
    }
    public static let `default` = WidgetCanvasSize(columns: 8, rows: 3)

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }

    public init?(rawValue: String) {
        let parts = rawValue.split(separator: "x")
        guard parts.count == 2,
              let columns = Int(parts[0]),
              let rows = Int(parts[1]) else {
            return nil
        }
        self.init(columns: columns, rows: rows)
    }

    public var rawValue: String {
        "\(columns)x\(rows)"
    }

    public var title: String {
        rawValue
    }

    public var columnRange: Range<Int> {
        0..<columns
    }

    public var rowRange: Range<Int> {
        0..<rows
    }

    public var isAllowed: Bool {
        Self.allowed.contains(self)
    }

    public static func sanitized(_ size: WidgetCanvasSize) -> WidgetCanvasSize {
        size.isAllowed ? size : .default
    }
}

public enum CapsuleMetric: String, CaseIterable, Equatable, Sendable {
    case incomingPower
    case systemLoad
    case battery
    case chargeStatus
}

public enum WidgetHoverEffect: String, CaseIterable, Equatable, Sendable {
    case frame
    case softGlow
    case scale
    case lift
    case brighten
    case glass
    case accent
    case none

    public var title: String {
        switch self {
        case .frame: return L10n.tr("Sadece Çerçeve")
        case .softGlow: return L10n.tr("Yumuşak Işıma")
        case .scale: return L10n.tr("Hafif Büyütme")
        case .lift: return L10n.tr("Yukarı Kalkma")
        case .brighten: return L10n.tr("Parlaklık")
        case .glass: return L10n.tr("Cam Katmanı")
        case .accent: return L10n.tr("Vurgu Rengi")
        case .none: return L10n.tr("Efekt Yok")
        }
    }

    public var summary: String {
        switch self {
        case .frame: return L10n.tr("Yalnızca widgetın dış çizgisi belirginleşir.")
        case .softGlow: return L10n.tr("Çevresinde hafif ve yumuşak bir ışık oluşur.")
        case .scale: return L10n.tr("Widget çok az büyür.")
        case .lift: return L10n.tr("Widget hafifçe yukarı çıkar ve gölge kazanır.")
        case .brighten: return L10n.tr("İçerik ve yüzey bir miktar aydınlanır.")
        case .glass: return L10n.tr("Widgetın üzerinde ince bir cam katmanı görünür.")
        case .accent: return L10n.tr("Seçili vurgu rengi widget yüzeyine uygulanır.")
        case .none: return L10n.tr("Mouse üzerine geldiğinde görsel değişiklik yapılmaz.")
        }
    }
}

public enum DashboardOpeningAnimation: String, CaseIterable, Equatable, Sendable {
    case dynamicIsland
    case slideDown
    case softScale
    case fade
    case bounce
    case horizontalExpand
    case floatUp
    case sideGlide
    case elasticPop
    case cinematicZoom

    public var title: String {
        switch self {
        case .dynamicIsland: return L10n.tr("Dynamic Island")
        case .slideDown: return L10n.tr("Aşağı Süzülme")
        case .softScale: return L10n.tr("Yumuşak Büyüme")
        case .fade: return L10n.tr("Soluklaşma")
        case .bounce: return L10n.tr("Zıplama")
        case .horizontalExpand: return L10n.tr("Yatay Açılma")
        case .floatUp: return L10n.tr("Yukarı Süzülme")
        case .sideGlide: return L10n.tr("Yandan Kayma")
        case .elasticPop: return L10n.tr("Esnek Belirme")
        case .cinematicZoom: return L10n.tr("Sinematik Yakınlaşma")
        }
    }

    public var summary: String {
        switch self {
        case .dynamicIsland: return L10n.tr("Dashboard çentikten aşağı ve yanlara doğru genişler.")
        case .slideDown: return L10n.tr("Dashboard ekranın üstünden yumuşakça aşağı iner.")
        case .softScale: return L10n.tr("Dashboard merkezinden hafifçe büyüyerek açılır.")
        case .fade: return L10n.tr("Dashboard konumu değişmeden görünür olur.")
        case .bounce: return L10n.tr("Dashboard kısa bir taşma hareketiyle yerine oturur.")
        case .horizontalExpand: return L10n.tr("Dashboard ince bir merkez şeridinden iki yana doğru açılır.")
        case .floatUp: return L10n.tr("Dashboard aşağıdan hafifçe yükselerek yerine oturur.")
        case .sideGlide: return L10n.tr("Dashboard soldan akıcı bir hareketle sahneye girer.")
        case .elasticPop: return L10n.tr("Dashboard esnekçe büyür, sınırı hafifçe aşıp yerine oturur.")
        case .cinematicZoom: return L10n.tr("Dashboard yakından geriye çekilerek yumuşakça netleşir.")
        }
    }
}

public struct AppSettings: Equatable, Sendable {
    public let refreshIntervalSeconds: Int
    public let showsTopBarHandle: Bool
    public let keepsMediaPlayerVisible: Bool
    public let topCapsuleOffsetX: Int
    public let topCapsuleOffsetY: Int
    public let topCapsuleSizePercentage: Int
    public let topCapsuleWidthAdjustment: Int
    public let mediaPlayerOpacity: Double
    public let theme: AppTheme
    public let dashboardOpacity: Double
    public let detailPanelOpacity: Double
    public let dashboardOffsetX: Int
    public let dashboardOffsetY: Int
    public let dashboardOpeningAnimation: DashboardOpeningAnimation
    public let dashboardAppearance: DashboardAppearance
    public let notchHiderEnabled: Bool
    public let launchAtLogin: Bool
    public let visibleWidgets: [DashboardWidgetID]
    public let widgetSizes: [DashboardWidgetID: AppWidgetSize]
    public let widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
    public let widgetPreferences: [DashboardWidgetID: WidgetPreferences]
    /// Per-instance package settings, keyed by `WidgetInstanceID.storageKey`.
    public let packageWidgetSettings: [String: [String: JSONValue]]
    /// Bundled packages the user removed; they are not reinstalled at launch.
    public let removedBundledPackages: Set<WidgetPackageID>
    public let canvasSize: WidgetCanvasSize
    public let dashboardTemplateID: String?
    public let dashboardPages: [DashboardPage]
    public let activeDashboardPageID: UUID
    public let dashboardPageTransitionAxis: DashboardPageTransitionAxis
    public let capsuleMetric: CapsuleMetric
    public let widgetHoverEffect: WidgetHoverEffect
    public let hoverOpenDelayMilliseconds: Int
    public let hoverCloseDelayMilliseconds: Int
    public let browserMediaControlsEnabled: Bool
    public let screenshotShelfEnabled: Bool
    public let screenshotShelfReplacesSystemThumbnail: Bool

    public static let allowedRefreshIntervals = [5, 10, 30, 60]
    public static let allowedHoverOpenDelays = [120, 220, 350, 500]
    public static let allowedHoverCloseDelays = [180, 320, 500, 750]
    public static let allowedCanvasSizes = WidgetCanvasSize.allowed
    public static let defaultCanvasSize = WidgetCanvasSize.default
    /// The first-launch home page: the seven bundled packages in the cells the first-launch
    /// profile (`FirstLaunchPreferences.plist`) gives them.
    public static let defaultVisibleWidgets: [DashboardWidgetID] = PackageMigrationTable.firstLaunchHomeLayout.map { .package($0.id) }
    public static let defaultCapsuleMetric: CapsuleMetric = .incomingPower
    public static let defaultWidgetHoverEffect: WidgetHoverEffect = .frame
    public static let defaultHoverOpenDelayMilliseconds = 220
    public static let defaultHoverCloseDelayMilliseconds = 320
    public static let defaultBrowserMediaControlsEnabled = true
    public static let defaultKeepsMediaPlayerVisible = true
    public static let defaultTopCapsuleOffsetX = 0
    public static let defaultTopCapsuleOffsetY = 0
    public static let defaultTopCapsuleSizePercentage = 100
    public static let defaultTopCapsuleWidthAdjustment = 0
    public static let defaultMediaPlayerOpacity = 1.0
    public static let topCapsuleOffsetRange = -500...500
    public static let topCapsuleSizePercentageRange = 60...180
    public static let topCapsuleWidthAdjustmentRange = 0...600
    public static let mediaPlayerOpacityRange = 0.0...1.0
    public static let defaultScreenshotShelfEnabled = false
    public static let defaultScreenshotShelfReplacesSystemThumbnail = false
    public static let defaultDashboardOpacity = 0.82
    public static let dashboardOpacityRange = 0.0...1.0
    public static let defaultDetailPanelOpacity = 1.0
    public static let detailPanelOpacityRange = 0.0...1.0
    public static let defaultDashboardOffsetX = 0
    public static let defaultDashboardOffsetY = 2
    public static let defaultDashboardOpeningAnimation: DashboardOpeningAnimation = .dynamicIsland
    public static let defaultNotchHiderEnabled = true
    public static let dashboardOffsetRange = -500...500
    public static let defaultDashboardPageID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let defaultDashboardPageTransitionAxis: DashboardPageTransitionAxis = .horizontal
    public static let maximumDashboardPageCount = 8
    public static let defaultWidgetSizes: [DashboardWidgetID: AppWidgetSize] = Dictionary(
        uniqueKeysWithValues: PackageMigrationTable.firstLaunchHomeLayout.map { (DashboardWidgetID.package($0.id), $0.size) }
    )
    public static let defaultWidgetPlacements: [DashboardWidgetID: AppWidgetPlacement] = Dictionary(
        uniqueKeysWithValues: PackageMigrationTable.firstLaunchHomeLayout.map { (DashboardWidgetID.package($0.id), $0.placement) }
    )
    public static let `default` = AppSettings(
        refreshIntervalSeconds: 10,
        showsTopBarHandle: true,
        keepsMediaPlayerVisible: defaultKeepsMediaPlayerVisible,
        topCapsuleOffsetX: defaultTopCapsuleOffsetX,
        topCapsuleOffsetY: defaultTopCapsuleOffsetY,
        topCapsuleSizePercentage: defaultTopCapsuleSizePercentage,
        topCapsuleWidthAdjustment: defaultTopCapsuleWidthAdjustment,
        mediaPlayerOpacity: defaultMediaPlayerOpacity,
        theme: .dark,
        dashboardOpacity: defaultDashboardOpacity,
        detailPanelOpacity: defaultDetailPanelOpacity,
        dashboardOffsetX: defaultDashboardOffsetX,
        dashboardOffsetY: defaultDashboardOffsetY,
        dashboardOpeningAnimation: defaultDashboardOpeningAnimation,
        dashboardAppearance: .default,
        notchHiderEnabled: defaultNotchHiderEnabled,
        launchAtLogin: false,
        visibleWidgets: defaultVisibleWidgets,
        widgetSizes: defaultWidgetSizes,
        widgetPlacements: defaultWidgetPlacements,
        widgetPreferences: [:],
        packageWidgetSettings: [:],
        removedBundledPackages: [],
        canvasSize: defaultCanvasSize,
        dashboardTemplateID: nil,
        dashboardPages: nil,
        activeDashboardPageID: defaultDashboardPageID,
        dashboardPageTransitionAxis: defaultDashboardPageTransitionAxis,
        capsuleMetric: defaultCapsuleMetric,
        widgetHoverEffect: defaultWidgetHoverEffect,
        hoverOpenDelayMilliseconds: defaultHoverOpenDelayMilliseconds,
        hoverCloseDelayMilliseconds: defaultHoverCloseDelayMilliseconds,
        browserMediaControlsEnabled: defaultBrowserMediaControlsEnabled,
        screenshotShelfEnabled: defaultScreenshotShelfEnabled,
        screenshotShelfReplacesSystemThumbnail: defaultScreenshotShelfReplacesSystemThumbnail
    )

    public init(
        refreshIntervalSeconds: Int,
        showsTopBarHandle: Bool,
        keepsMediaPlayerVisible: Bool = Self.defaultKeepsMediaPlayerVisible,
        topCapsuleOffsetX: Int = Self.defaultTopCapsuleOffsetX,
        topCapsuleOffsetY: Int = Self.defaultTopCapsuleOffsetY,
        topCapsuleSizePercentage: Int = Self.defaultTopCapsuleSizePercentage,
        topCapsuleWidthAdjustment: Int = Self.defaultTopCapsuleWidthAdjustment,
        mediaPlayerOpacity: Double = Self.defaultMediaPlayerOpacity,
        theme: AppTheme,
        dashboardOpacity: Double = Self.defaultDashboardOpacity,
        detailPanelOpacity: Double = Self.defaultDetailPanelOpacity,
        dashboardOffsetX: Int = Self.defaultDashboardOffsetX,
        dashboardOffsetY: Int = Self.defaultDashboardOffsetY,
        dashboardOpeningAnimation: DashboardOpeningAnimation = Self.defaultDashboardOpeningAnimation,
        dashboardAppearance: DashboardAppearance = .default,
        notchHiderEnabled: Bool = Self.defaultNotchHiderEnabled,
        launchAtLogin: Bool = false,
        visibleWidgets: [DashboardWidgetID] = Self.defaultVisibleWidgets,
        widgetSizes: [DashboardWidgetID: AppWidgetSize] = Self.defaultWidgetSizes,
        widgetPlacements: [DashboardWidgetID: AppWidgetPlacement] = Self.defaultWidgetPlacements,
        widgetPreferences: [DashboardWidgetID: WidgetPreferences] = [:],
        packageWidgetSettings: [String: [String: JSONValue]] = [:],
        removedBundledPackages: Set<WidgetPackageID> = [],
        canvasSize: WidgetCanvasSize = Self.defaultCanvasSize,
        dashboardTemplateID: String? = nil,
        dashboardPages: [DashboardPage]? = nil,
        activeDashboardPageID: UUID? = nil,
        dashboardPageTransitionAxis: DashboardPageTransitionAxis = Self.defaultDashboardPageTransitionAxis,
        capsuleMetric: CapsuleMetric = Self.defaultCapsuleMetric,
        widgetHoverEffect: WidgetHoverEffect = Self.defaultWidgetHoverEffect,
        hoverOpenDelayMilliseconds: Int = Self.defaultHoverOpenDelayMilliseconds,
        hoverCloseDelayMilliseconds: Int = Self.defaultHoverCloseDelayMilliseconds,
        browserMediaControlsEnabled: Bool = Self.defaultBrowserMediaControlsEnabled,
        screenshotShelfEnabled: Bool = Self.defaultScreenshotShelfEnabled,
        screenshotShelfReplacesSystemThumbnail: Bool = Self.defaultScreenshotShelfReplacesSystemThumbnail
    ) {
        self.refreshIntervalSeconds = refreshIntervalSeconds
        self.showsTopBarHandle = showsTopBarHandle
        self.keepsMediaPlayerVisible = keepsMediaPlayerVisible
        self.topCapsuleOffsetX = topCapsuleOffsetX
        self.topCapsuleOffsetY = topCapsuleOffsetY
        self.topCapsuleSizePercentage = topCapsuleSizePercentage
        self.topCapsuleWidthAdjustment = topCapsuleWidthAdjustment
        self.mediaPlayerOpacity = mediaPlayerOpacity
        self.theme = theme
        self.dashboardOpacity = dashboardOpacity
        self.detailPanelOpacity = detailPanelOpacity
        self.dashboardOffsetX = dashboardOffsetX
        self.dashboardOffsetY = dashboardOffsetY
        self.dashboardOpeningAnimation = dashboardOpeningAnimation
        self.dashboardAppearance = dashboardAppearance
        self.notchHiderEnabled = notchHiderEnabled
        self.launchAtLogin = launchAtLogin
        self.visibleWidgets = visibleWidgets
        self.widgetSizes = widgetSizes
        self.widgetPlacements = widgetPlacements
        self.widgetPreferences = widgetPreferences
        self.packageWidgetSettings = packageWidgetSettings
        self.removedBundledPackages = removedBundledPackages
        self.canvasSize = canvasSize
        self.dashboardTemplateID = dashboardTemplateID
        let fallbackPageID = activeDashboardPageID ?? Self.defaultDashboardPageID
        self.dashboardPages = dashboardPages?.isEmpty == false ? dashboardPages! : [DashboardPage(
            id: fallbackPageID,
            name: L10n.tr("Ana Sayfa"),
            nameKind: .home,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            canvasSize: canvasSize,
            dashboardTemplateID: dashboardTemplateID
        )]
        self.activeDashboardPageID = self.dashboardPages.contains(where: { $0.id == fallbackPageID })
            ? fallbackPageID
            : self.dashboardPages[0].id
        self.dashboardPageTransitionAxis = dashboardPageTransitionAxis
        self.capsuleMetric = capsuleMetric
        self.widgetHoverEffect = widgetHoverEffect
        self.hoverOpenDelayMilliseconds = hoverOpenDelayMilliseconds
        self.hoverCloseDelayMilliseconds = hoverCloseDelayMilliseconds
        self.browserMediaControlsEnabled = browserMediaControlsEnabled
        self.screenshotShelfEnabled = screenshotShelfEnabled
        self.screenshotShelfReplacesSystemThumbnail = screenshotShelfReplacesSystemThumbnail
    }

    /// A copy with new package widget settings and/or bundled-removal record. Neither value
    /// takes part in layout sanitizing, so the rest of the settings is kept as is.
    public func replacingPackageState(
        packageWidgetSettings: [String: [String: JSONValue]]? = nil,
        removedBundledPackages: Set<WidgetPackageID>? = nil
    ) -> AppSettings {
        AppSettings(
            refreshIntervalSeconds: refreshIntervalSeconds,
            showsTopBarHandle: showsTopBarHandle,
            keepsMediaPlayerVisible: keepsMediaPlayerVisible,
            topCapsuleOffsetX: topCapsuleOffsetX,
            topCapsuleOffsetY: topCapsuleOffsetY,
            topCapsuleSizePercentage: topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: topCapsuleWidthAdjustment,
            mediaPlayerOpacity: mediaPlayerOpacity,
            theme: theme,
            dashboardOpacity: dashboardOpacity,
            detailPanelOpacity: detailPanelOpacity,
            dashboardOffsetX: dashboardOffsetX,
            dashboardOffsetY: dashboardOffsetY,
            dashboardOpeningAnimation: dashboardOpeningAnimation,
            dashboardAppearance: dashboardAppearance,
            notchHiderEnabled: notchHiderEnabled,
            launchAtLogin: launchAtLogin,
            visibleWidgets: visibleWidgets,
            widgetSizes: widgetSizes,
            widgetPlacements: widgetPlacements,
            widgetPreferences: widgetPreferences,
            packageWidgetSettings: packageWidgetSettings ?? self.packageWidgetSettings,
            removedBundledPackages: removedBundledPackages ?? self.removedBundledPackages,
            canvasSize: canvasSize,
            dashboardTemplateID: dashboardTemplateID,
            dashboardPages: dashboardPages,
            activeDashboardPageID: activeDashboardPageID,
            dashboardPageTransitionAxis: dashboardPageTransitionAxis,
            capsuleMetric: capsuleMetric,
            widgetHoverEffect: widgetHoverEffect,
            hoverOpenDelayMilliseconds: hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: browserMediaControlsEnabled,
            screenshotShelfEnabled: screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: screenshotShelfReplacesSystemThumbnail
        )
    }

    public static func sanitized(
        refreshIntervalSeconds: Int,
        showsTopBarHandle: Bool,
        keepsMediaPlayerVisible: Bool = Self.defaultKeepsMediaPlayerVisible,
        topCapsuleOffsetX: Int = Self.defaultTopCapsuleOffsetX,
        topCapsuleOffsetY: Int = Self.defaultTopCapsuleOffsetY,
        topCapsuleSizePercentage: Int = Self.defaultTopCapsuleSizePercentage,
        topCapsuleWidthAdjustment: Int = Self.defaultTopCapsuleWidthAdjustment,
        mediaPlayerOpacity: Double = Self.defaultMediaPlayerOpacity,
        theme: AppTheme,
        dashboardOpacity: Double = Self.defaultDashboardOpacity,
        detailPanelOpacity: Double = Self.defaultDetailPanelOpacity,
        dashboardOffsetX: Int = Self.defaultDashboardOffsetX,
        dashboardOffsetY: Int = Self.defaultDashboardOffsetY,
        dashboardOpeningAnimation: DashboardOpeningAnimation = Self.defaultDashboardOpeningAnimation,
        dashboardAppearance: DashboardAppearance = .default,
        notchHiderEnabled: Bool = Self.defaultNotchHiderEnabled,
        launchAtLogin: Bool = false,
        visibleWidgets: [DashboardWidgetID] = Self.defaultVisibleWidgets,
        widgetSizes: [DashboardWidgetID: AppWidgetSize] = Self.defaultWidgetSizes,
        widgetPlacements: [DashboardWidgetID: AppWidgetPlacement] = Self.defaultWidgetPlacements,
        widgetPreferences: [DashboardWidgetID: WidgetPreferences] = [:],
        packageWidgetSettings: [String: [String: JSONValue]] = [:],
        removedBundledPackages: Set<WidgetPackageID> = [],
        canvasSize: WidgetCanvasSize = Self.defaultCanvasSize,
        dashboardTemplateID: String? = nil,
        dashboardPages: [DashboardPage]? = nil,
        activeDashboardPageID: UUID? = nil,
        dashboardPageTransitionAxis: DashboardPageTransitionAxis = Self.defaultDashboardPageTransitionAxis,
        capsuleMetric: CapsuleMetric = Self.defaultCapsuleMetric,
        widgetHoverEffect: WidgetHoverEffect = Self.defaultWidgetHoverEffect,
        hoverOpenDelayMilliseconds: Int = Self.defaultHoverOpenDelayMilliseconds,
        hoverCloseDelayMilliseconds: Int = Self.defaultHoverCloseDelayMilliseconds,
        browserMediaControlsEnabled: Bool = Self.defaultBrowserMediaControlsEnabled,
        screenshotShelfEnabled: Bool = Self.defaultScreenshotShelfEnabled,
        screenshotShelfReplacesSystemThumbnail: Bool = Self.defaultScreenshotShelfReplacesSystemThumbnail,
        preferredWidget: DashboardWidgetID? = nil,
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> AppSettings {
        let interval = allowedRefreshIntervals.contains(refreshIntervalSeconds) ? refreshIntervalSeconds : Self.default.refreshIntervalSeconds
        let openDelay = allowedHoverOpenDelays.contains(hoverOpenDelayMilliseconds) ? hoverOpenDelayMilliseconds : Self.default.hoverOpenDelayMilliseconds
        let closeDelay = allowedHoverCloseDelays.contains(hoverCloseDelayMilliseconds) ? hoverCloseDelayMilliseconds : Self.default.hoverCloseDelayMilliseconds
        let sanitizedDashboardOpacity = dashboardOpacity.isFinite
            ? min(max(dashboardOpacity, dashboardOpacityRange.lowerBound), dashboardOpacityRange.upperBound)
            : defaultDashboardOpacity
        let sanitizedDetailPanelOpacity = detailPanelOpacity.isFinite
            ? min(max(detailPanelOpacity, detailPanelOpacityRange.lowerBound), detailPanelOpacityRange.upperBound)
            : defaultDetailPanelOpacity
        let sanitizedDashboardOffsetX = min(max(dashboardOffsetX, dashboardOffsetRange.lowerBound), dashboardOffsetRange.upperBound)
        let sanitizedDashboardOffsetY = min(max(dashboardOffsetY, dashboardOffsetRange.lowerBound), dashboardOffsetRange.upperBound)
        let sanitizedTopCapsuleOffsetX = min(max(topCapsuleOffsetX, topCapsuleOffsetRange.lowerBound), topCapsuleOffsetRange.upperBound)
        let sanitizedTopCapsuleOffsetY = min(max(topCapsuleOffsetY, topCapsuleOffsetRange.lowerBound), topCapsuleOffsetRange.upperBound)
        let sanitizedTopCapsuleSizePercentage = min(
            max(topCapsuleSizePercentage, topCapsuleSizePercentageRange.lowerBound),
            topCapsuleSizePercentageRange.upperBound
        )
        let sanitizedTopCapsuleWidthAdjustment = min(
            max(topCapsuleWidthAdjustment, topCapsuleWidthAdjustmentRange.lowerBound),
            topCapsuleWidthAdjustmentRange.upperBound
        )
        let sanitizedMediaPlayerOpacity = mediaPlayerOpacity.isFinite
            ? min(max(mediaPlayerOpacity, mediaPlayerOpacityRange.lowerBound), mediaPlayerOpacityRange.upperBound)
            : defaultMediaPlayerOpacity
        let sanitizedCanvasSize = WidgetCanvasSize.sanitized(canvasSize)
        var seenWidgets: Set<DashboardWidgetID> = []
        // Package ids are kept even when the package is not installed (yet):
        // removing them here would silently delete the user's placement.
        let sanitizedWidgets = visibleWidgets.filter { widget in
            guard !seenWidgets.contains(widget) else {
                return false
            }
            seenWidgets.insert(widget)
            return true
        }
        // Boş liste geçerli bir kullanıcı tercihidir: kullanıcı dashboard'daki
        // tüm isteğe bağlı widget'ları kaldırmış olabilir. Varsayılan widget'lar
        // yalnızca hiç kayıt yokken çağıran katman tarafından sağlanır.
        let visible = sanitizedWidgets
        var sanitizedSizes = widgetSizes.reduce(into: [DashboardWidgetID: AppWidgetSize]()) { result, entry in
            let (widget, requestedSize) = entry
            guard WidgetCatalog.allowedSizes(for: widget, canvasSize: sanitizedCanvasSize, packages: packages)
                    .contains(requestedSize) else {
                return
            }
            result[widget] = requestedSize
        }
        for widget in visible where sanitizedSizes[widget] == nil {
            let allowedSizes = WidgetCatalog.allowedSizes(for: widget, canvasSize: sanitizedCanvasSize, packages: packages)
            let defaultSize = WidgetGridLayout.defaultSize(for: widget, packages: packages)
            sanitizedSizes[widget] = allowedSizes.contains(defaultSize) ? defaultSize : allowedSizes[0]
        }
        let selectedTemplate = DashboardLayoutTemplateCatalog.template(id: dashboardTemplateID)
            .flatMap { $0.canvasSize == sanitizedCanvasSize ? $0 : nil }
        let canvasVisibleWidgets = visible.filter(WidgetCatalog.isDashboardCanvasWidget)
        let fittedLayout = selectedTemplate.map { template in
            lockedTemplateLayout(
                visibleWidgets: canvasVisibleWidgets,
                widgetSizes: sanitizedSizes,
                requestedPlacements: widgetPlacements,
                template: template,
                preferredWidget: preferredWidget,
                packages: packages
            )
        } ?? fittedCanvasLayout(
            visibleWidgets: canvasVisibleWidgets,
            widgetSizes: sanitizedSizes,
            requestedPlacements: widgetPlacements,
            canvasSize: sanitizedCanvasSize,
            preferredWidget: preferredWidget,
            packages: packages
        )
        let finalVisibleWidgets = selectedTemplate == nil
            ? visible
            : visible.filter { !WidgetCatalog.isDashboardCanvasWidget($0) || fittedLayout.widgetPlacements[$0] != nil }
        let sanitizedPreferences = widgetPreferences.reduce(into: [DashboardWidgetID: WidgetPreferences]()) { result, entry in
            result[entry.key] = WidgetPreferences.sanitized(entry.value)
        }
        let requestedActivePageID = activeDashboardPageID.flatMap { candidate in
            dashboardPages?.contains(where: { $0.id == candidate }) == true ? candidate : nil
        } ?? dashboardPages?.first?.id ?? Self.defaultDashboardPageID
        let activePage = DashboardPage(
            id: requestedActivePageID,
            name: dashboardPages?.first(where: { $0.id == requestedActivePageID })?.name ?? L10n.tr("Ana Sayfa"),
            nameKind: dashboardPages?.first(where: { $0.id == requestedActivePageID })?.nameKind ?? .home,
            visibleWidgets: finalVisibleWidgets,
            widgetSizes: fittedLayout.widgetSizes,
            widgetPlacements: fittedLayout.widgetPlacements,
            canvasSize: fittedLayout.canvasSize,
            dashboardTemplateID: selectedTemplate?.id
        )
        var sanitizedPages: [DashboardPage]
        if let dashboardPages, !dashboardPages.isEmpty {
            var seenPageIDs: Set<UUID> = []
            sanitizedPages = dashboardPages.prefix(Self.maximumDashboardPageCount).compactMap { page in
                guard seenPageIDs.insert(page.id).inserted else { return nil }
                if page.id == requestedActivePageID { return activePage }
                let sanitizedPageSettings = AppSettings.sanitized(
                    refreshIntervalSeconds: interval,
                    showsTopBarHandle: showsTopBarHandle,
                    theme: theme,
                    visibleWidgets: page.visibleWidgets,
                    widgetSizes: page.widgetSizes,
                    widgetPlacements: page.widgetPlacements,
                    canvasSize: page.canvasSize,
                    dashboardTemplateID: page.dashboardTemplateID,
                    packages: packages
                )
                return DashboardPage(
                    id: page.id,
                    name: Self.sanitizedDashboardPageName(page.name, fallbackIndex: seenPageIDs.count),
                    nameKind: page.nameKind,
                    visibleWidgets: sanitizedPageSettings.visibleWidgets,
                    widgetSizes: sanitizedPageSettings.widgetSizes,
                    widgetPlacements: sanitizedPageSettings.widgetPlacements,
                    canvasSize: sanitizedPageSettings.canvasSize,
                    dashboardTemplateID: sanitizedPageSettings.dashboardTemplateID
                )
            }
            if !sanitizedPages.contains(where: { $0.id == requestedActivePageID }) {
                sanitizedPages.insert(activePage, at: 0)
            }
        } else {
            sanitizedPages = [activePage]
        }
        if let activeIndex = sanitizedPages.firstIndex(where: { $0.id == requestedActivePageID }) {
            sanitizedPages[activeIndex].name = Self.sanitizedDashboardPageName(
                sanitizedPages[activeIndex].name,
                fallbackIndex: activeIndex + 1
            )
        }

        return AppSettings(
            refreshIntervalSeconds: interval,
            showsTopBarHandle: showsTopBarHandle,
            keepsMediaPlayerVisible: keepsMediaPlayerVisible,
            topCapsuleOffsetX: sanitizedTopCapsuleOffsetX,
            topCapsuleOffsetY: sanitizedTopCapsuleOffsetY,
            topCapsuleSizePercentage: sanitizedTopCapsuleSizePercentage,
            topCapsuleWidthAdjustment: sanitizedTopCapsuleWidthAdjustment,
            mediaPlayerOpacity: sanitizedMediaPlayerOpacity,
            theme: theme,
            dashboardOpacity: sanitizedDashboardOpacity,
            detailPanelOpacity: sanitizedDetailPanelOpacity,
            dashboardOffsetX: sanitizedDashboardOffsetX,
            dashboardOffsetY: sanitizedDashboardOffsetY,
            dashboardOpeningAnimation: dashboardOpeningAnimation,
            dashboardAppearance: dashboardAppearance,
            notchHiderEnabled: notchHiderEnabled,
            launchAtLogin: launchAtLogin,
            visibleWidgets: finalVisibleWidgets,
            widgetSizes: fittedLayout.widgetSizes,
            widgetPlacements: fittedLayout.widgetPlacements,
            widgetPreferences: sanitizedPreferences,
            packageWidgetSettings: packageWidgetSettings,
            removedBundledPackages: removedBundledPackages,
            canvasSize: fittedLayout.canvasSize,
            dashboardTemplateID: selectedTemplate?.id,
            dashboardPages: sanitizedPages,
            activeDashboardPageID: requestedActivePageID,
            dashboardPageTransitionAxis: dashboardPageTransitionAxis,
            capsuleMetric: capsuleMetric,
            widgetHoverEffect: widgetHoverEffect,
            hoverOpenDelayMilliseconds: openDelay,
            hoverCloseDelayMilliseconds: closeDelay,
            browserMediaControlsEnabled: browserMediaControlsEnabled,
            screenshotShelfEnabled: screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: screenshotShelfReplacesSystemThumbnail
        )
    }

    private static func sanitizedDashboardPageName(_ name: String, fallbackIndex: Int) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? L10n.tr("Sayfa \(fallbackIndex)") : String(trimmed.prefix(32))
    }

    private static func lockedTemplateLayout(
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        requestedPlacements: [DashboardWidgetID: AppWidgetPlacement],
        template: DashboardLayoutTemplate,
        preferredWidget: DashboardWidgetID?,
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> FittedCanvasLayout {
        var fittedSizes = widgetSizes
        var fittedPlacements: [DashboardWidgetID: AppWidgetPlacement] = [:]
        var occupiedSlotIDs: Set<String> = []
        let orderedWidgets: [DashboardWidgetID]
        if let preferredWidget, visibleWidgets.contains(preferredWidget) {
            orderedWidgets = [preferredWidget] + visibleWidgets.filter { $0 != preferredWidget }
        } else {
            orderedWidgets = visibleWidgets
        }

        // Önce kullanıcının halen aynı slota bağlı widgetlarını koru.
        for widget in orderedWidgets {
            guard let requestedPlacement = requestedPlacements[widget],
                  let slot = template.slots.first(where: {
                      $0.placement == requestedPlacement
                          && !occupiedSlotIDs.contains($0.id)
                          && WidgetCatalog.allowedSizes(for: widget, packages: packages).contains($0.size)
                  }) else {
                continue
            }
            fittedPlacements[widget] = slot.placement
            fittedSizes[widget] = slot.size
            occupiedSlotIDs.insert(slot.id)
        }

        // Yeni veya eski konumu artık geçerli olmayan widgetları ilk uyumlu
        // boş slota yerleştir. Slotların konumu ve boyutu hiçbir zaman değişmez.
        for widget in orderedWidgets where fittedPlacements[widget] == nil {
            guard let slot = template.slots.first(where: {
                !occupiedSlotIDs.contains($0.id)
                    && WidgetCatalog.allowedSizes(for: widget, packages: packages).contains($0.size)
            }) else {
                continue
            }
            fittedPlacements[widget] = slot.placement
            fittedSizes[widget] = slot.size
            occupiedSlotIDs.insert(slot.id)
        }

        return FittedCanvasLayout(
            widgetSizes: fittedSizes,
            widgetPlacements: fittedPlacements,
            canvasSize: template.canvasSize
        )
    }

    private static func fittedCanvasLayout(
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        requestedPlacements: [DashboardWidgetID: AppWidgetPlacement],
        canvasSize: WidgetCanvasSize,
        preferredWidget: DashboardWidgetID?,
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> FittedCanvasLayout {
        var fittedSizes = widgetSizes
        var fittedPlacements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: visibleWidgets,
            widgetSizes: fittedSizes,
            requestedPlacements: requestedPlacements,
            canvasSize: canvasSize,
            preferredWidget: preferredWidget,
            packages: packages
        )

        while fittedPlacements.count < visibleWidgets.count {
            let widgetToReduce: DashboardWidgetID?
            if let preferredWidget,
               visibleWidgets.contains(preferredWidget),
               nextSmallerSize(
                   than: fittedSizes[preferredWidget] ?? WidgetGridLayout.defaultSize(for: preferredWidget, packages: packages),
                   widget: preferredWidget,
                   canvasSize: canvasSize,
                   packages: packages
               ) != nil {
                widgetToReduce = preferredWidget
            } else {
                widgetToReduce = visibleWidgets.enumerated()
                    .compactMap { index, widget -> (index: Int, widget: DashboardWidgetID, area: Int)? in
                        let size = fittedSizes[widget] ?? WidgetGridLayout.defaultSize(for: widget, packages: packages)
                        guard nextSmallerSize(than: size, widget: widget, canvasSize: canvasSize, packages: packages) != nil else {
                            return nil
                        }
                        return (index, widget, widgetArea(for: size))
                    }
                    .sorted { lhs, rhs in
                        lhs.area == rhs.area ? lhs.index < rhs.index : lhs.area > rhs.area
                    }
                    .first?.widget
            }

            guard let widgetToReduce,
                  let smallerSize = nextSmallerSize(
                      than: fittedSizes[widgetToReduce] ?? WidgetGridLayout.defaultSize(for: widgetToReduce, packages: packages),
                      widget: widgetToReduce,
                      canvasSize: canvasSize,
                      packages: packages
                  ) else {
                break
            }

            fittedSizes[widgetToReduce] = smallerSize
            fittedPlacements = WidgetGridLayout.sanitizedPlacements(
                visibleWidgets: visibleWidgets,
                widgetSizes: fittedSizes,
                requestedPlacements: requestedPlacements,
                canvasSize: canvasSize,
                preferredWidget: preferredWidget,
                packages: packages
            )
        }

        if fittedPlacements.count < visibleWidgets.count {
            let expandedCanvasSizes = WidgetCanvasSize.allowed
                .filter { $0.columns >= canvasSize.columns && $0.rows >= canvasSize.rows }
                .sorted { lhs, rhs in
                    let lhsArea = lhs.columns * lhs.rows
                    let rhsArea = rhs.columns * rhs.rows
                    if lhsArea != rhsArea {
                        return lhsArea < rhsArea
                    }
                    let lhsGrowth = lhs.columns - canvasSize.columns + lhs.rows - canvasSize.rows
                    let rhsGrowth = rhs.columns - canvasSize.columns + rhs.rows - canvasSize.rows
                    return lhsGrowth < rhsGrowth
                }

            for expandedCanvasSize in expandedCanvasSizes where expandedCanvasSize != canvasSize {
                let expandedPlacements = WidgetGridLayout.sanitizedPlacements(
                    visibleWidgets: visibleWidgets,
                    widgetSizes: fittedSizes,
                    requestedPlacements: requestedPlacements,
                    canvasSize: expandedCanvasSize,
                    preferredWidget: preferredWidget,
                    packages: packages
                )
                guard expandedPlacements.count == visibleWidgets.count else {
                    continue
                }

                return FittedCanvasLayout(
                    widgetSizes: fittedSizes,
                    widgetPlacements: expandedPlacements,
                    canvasSize: expandedCanvasSize
                )
            }
        }

        return FittedCanvasLayout(
            widgetSizes: fittedSizes,
            widgetPlacements: fittedPlacements,
            canvasSize: canvasSize
        )
    }

    private static func nextSmallerSize(
        than currentSize: AppWidgetSize,
        widget: DashboardWidgetID,
        canvasSize: WidgetCanvasSize,
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> AppWidgetSize? {
        let currentSpan = WidgetGridLayout.span(for: currentSize)
        let currentArea = currentSpan.columns * currentSpan.rows

        return WidgetCatalog.allowedSizes(for: widget, canvasSize: canvasSize, packages: packages)
            .filter { widgetArea(for: $0) < currentArea }
            .sorted { lhs, rhs in
                let lhsArea = widgetArea(for: lhs)
                let rhsArea = widgetArea(for: rhs)
                if lhsArea != rhsArea {
                    return lhsArea > rhsArea
                }

                let lhsSpan = WidgetGridLayout.span(for: lhs)
                let rhsSpan = WidgetGridLayout.span(for: rhs)
                let lhsDistance = abs(lhsSpan.columns - currentSpan.columns) + abs(lhsSpan.rows - currentSpan.rows)
                let rhsDistance = abs(rhsSpan.columns - currentSpan.columns) + abs(rhsSpan.rows - currentSpan.rows)
                return lhsDistance == rhsDistance ? lhs.rawValue < rhs.rawValue : lhsDistance < rhsDistance
            }
            .first
    }

    private static func widgetArea(for size: AppWidgetSize) -> Int {
        let span = WidgetGridLayout.span(for: size)
        return span.columns * span.rows
    }

    private struct FittedCanvasLayout {
        let widgetSizes: [DashboardWidgetID: AppWidgetSize]
        let widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
        let canvasSize: WidgetCanvasSize
    }
}
