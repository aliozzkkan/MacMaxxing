import Foundation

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
