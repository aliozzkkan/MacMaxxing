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
    /// Uzun süre çok işlemci ya da bellek kullanan uygulama uyarısı.
    case resourceHogs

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
        case .resourceHogs: return L10n.tr("Yoğun kaynak kullanımı")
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
