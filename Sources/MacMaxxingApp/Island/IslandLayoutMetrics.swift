import CoreGraphics
import Foundation
import MacMaxxingCore

/// Ada düzeninin alt sekmeleri.
enum IslandTab: String, CaseIterable, Identifiable, Sendable {
    case home
    case media
    case shelf
    case widgets

    var id: String { rawValue }

    var title: String {
        switch self {
        case .home: return L10n.tr("Ana")
        case .media: return L10n.tr("Medya")
        case .shelf: return L10n.tr("Raf")
        case .widgets: return L10n.tr("Widgetlar")
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .media: return "music.note"
        case .shelf: return "tray.full.fill"
        case .widgets: return "square.grid.2x2.fill"
        }
    }

    /// ⌘1…⌘4
    var shortcutKey: Character {
        switch self {
        case .home: return "1"
        case .media: return "2"
        case .shelf: return "3"
        case .widgets: return "4"
        }
    }
}

/// Medya sekmesinin iki sayfası.
enum IslandMediaPage: String, CaseIterable, Identifiable, Sendable {
    case player
    case mixer

    var id: String { rawValue }

    var title: String {
        switch self {
        case .player: return L10n.tr("Oynatıcı")
        case .mixer: return L10n.tr("Uygulama sesleri")
        }
    }
}

/// Sekme içeriğinin yüksekliğini belirleyen durum özeti.
struct IslandContentHint: Equatable, Sendable {
    enum CalendarKind: Equatable, Sendable {
        case list(rows: Int)
        case month
        case quiet
        case permission
    }

    var hasMedia = false
    var calendar: CalendarKind = .quiet
    var shelfCount = 0
    /// Medya sekmesinde açık sayfa.
    var mediaPage: IslandMediaPage = .player
    /// Ana sekmenin özelleştirilebilir öğe listesi.
    var home = IslandHomeLayout.default

    static let tallest = IslandContentHint(hasMedia: true, calendar: .list(rows: 3), shelfCount: IslandLayoutMetrics.shelfColumns * IslandLayoutMetrics.shelfMaxRows, mediaPage: .mixer)
}

/// Ada düzeninin ölçüleri. Boyutlar çentik bölgesi (connector) ve alttaki ayrı sekme çubuğu hariç,
/// yalnızca ada gövdesinin içerik boyutudur. İçerik yüksekliğe sığacak şekilde hesaplanır.
enum IslandLayoutMetrics {
    // MARK: Izgara

    /// Ana / Medya / Raf sekmelerinin genişliği.
    /// Ana / Medya / Raf içeriğinin sabit iç genişliği (660 pt'lik Normal gövdeden 2 × 20 pt dış boşluk çıkarılmış hâli).
    static let contentWidth: CGFloat = 620
    /// Gövde genişliği iç genişlik + dış boşluk olduğundan yoğunluk içeriği sıkıştırmaz, yalnızca kenar boşluğunu değiştirir.
    static var compactWidth: CGFloat { contentWidth + 2 * outerPadding }
    /// Ortak dış boşluk (dört kenar) ve sütunlar arası boşluk; "Yoğunluk" ayarıyla ölçeklenir (Normal = 20 / 24 pt).
    static var outerPadding: CGFloat { dense(20) }
    static var columnGap: CGFloat { dense(24) }
    /// Boşluğu geçerli yoğunluğa göre ölçekler; yarım noktaya yuvarlar.
    static func dense(_ points: CGFloat, density: IslandDensity = IslandCustomizationRuntime.current.density) -> CGFloat {
        (points * density.scale * 2).rounded() / 2
    }
    static let calendarWidth: CGFloat = 232
    static let queueWidth: CGFloat = 200
    /// Özelleştirilmiş Ana satırında karolar arası boşluk ve paket widgetı karosunun yüksekliği
    /// (en yüksek yerleşik öğe olan 3 satırlı takvimi, 130 pt, karşılar).
    static var gridGap: CGFloat { dense(12) }
    static let homePackageHeight: CGFloat = 146

    // MARK: Oynatıcı

    static let homeArtwork: CGFloat = 104
    static let homeIdleArtwork: CGFloat = 72
    static let mediaArtwork: CGFloat = 136
    static let mediaIdleArtwork: CGFloat = 88

    // MARK: Medya sayfaları

    /// Medya sekmesinin üstündeki "Oynatıcı / Uygulama sesleri" anahtarı ve altındaki boşluk.
    static let mediaSwitchHeight: CGFloat = 26
    static let mediaSwitchGap: CGFloat = 12
    /// Uygulama sesleri sayfası: izin notu satırı + üç satır (satır 40, aralık 8).
    static let mixerNoteHeight: CGFloat = 16
    static let mixerRowHeight: CGFloat = 40
    static let mixerRowGap: CGFloat = 8
    static let mixerVisibleRows = 3
    static var mixerListHeight: CGFloat {
        CGFloat(mixerVisibleRows) * mixerRowHeight + CGFloat(mixerVisibleRows - 1) * mixerRowGap
    }
    static var mixerContentHeight: CGFloat { mixerNoteHeight + 8 + mixerListHeight }
    /// Sıradakiler listesinde satır yüksekliği ve aralığı.
    static let queueRowHeight: CGFloat = 34
    static let queueRowGap: CGFloat = 4

    // MARK: Takvim

    static let calendarHeaderHeight: CGFloat = 20
    static let calendarHeaderGap: CGFloat = 6
    static let calendarRowHeight: CGFloat = 32
    static let calendarRowGap: CGFloat = 4
    static let calendarQuietHeight: CGFloat = 20
    static let calendarPermissionHeight: CGFloat = 60
    /// Ay ızgarası: hafta günü harfleri + her zaman 6 hafta satırı (yükseklik sabit kalır).
    static let calendarMonthWeekdayHeight: CGFloat = 12
    static let calendarMonthRowHeight: CGFloat = 15
    static let calendarMonthRows = 6

    // MARK: Raf

    static let shelfColumns = 6
    static let shelfMaxRows = 2
    static let shelfHeaderHeight: CGFloat = 20
    static let shelfHeaderGap: CGFloat = 8
    static let shelfRowHeight: CGFloat = 68
    static let shelfRowGap: CGFloat = 6
    static let shelfColumnGap: CGFloat = 8
    static let shelfEmptyHeight: CGFloat = 92

    // MARK: Şekil ve pencere payları

    static var cornerRadius: CGFloat { IslandShapeMetrics.expandedBottomRadius }
    /// Sekme çubuğunun adadan uzaklığı ve boyutu.
    static let tabBarGap: CGFloat = 8
    static let tabBarHeight: CGFloat = 36
    /// Pencerenin şeffaf payı: yay aşımı ve ters yaylar için yanlarda, gölge ve aşım için altta.
    static let sideMargin: CGFloat = 24
    static let bottomMargin: CGFloat = 18

    /// Adanın altındaki sekme çubuğu şeridi (boşluk + çubuk).
    static var tabBarReserve: CGFloat { tabBarGap + tabBarHeight }

    // MARK: Boyutlar

    static func calendarHeight(_ kind: IslandContentHint.CalendarKind) -> CGFloat {
        switch kind {
        case .list(let rows):
            let count = CGFloat(min(max(rows, 1), 3))
            return calendarHeaderHeight + calendarHeaderGap + count * calendarRowHeight + (count - 1) * calendarRowGap
        case .month:
            return calendarHeaderHeight + calendarHeaderGap + calendarMonthWeekdayHeight
                + CGFloat(calendarMonthRows) * calendarMonthRowHeight
        case .quiet:
            return calendarHeaderHeight + calendarHeaderGap + calendarQuietHeight
        case .permission:
            return calendarHeaderHeight + calendarHeaderGap + calendarPermissionHeight
        }
    }

    static func shelfRows(count: Int) -> Int {
        min(max((count + shelfColumns - 1) / shelfColumns, 0), shelfMaxRows)
    }

    static func shelfContentHeight(count: Int) -> CGFloat {
        let rows = shelfRows(count: count)
        guard rows > 0 else { return shelfHeaderHeight + shelfHeaderGap + shelfEmptyHeight }
        return shelfHeaderHeight + shelfHeaderGap + CGFloat(rows) * shelfRowHeight + CGFloat(rows - 1) * shelfRowGap
    }

    /// Seçili sekmenin gövde boyutu (çentik bölgesi ve sekme çubuğu hariç).
    static func bodySize(
        for tab: IslandTab, gridSize: CGSize, content: IslandContentHint = IslandContentHint()
    ) -> CGSize {
        let padding = outerPadding * 2
        switch tab {
        case .home:
            let height = content.home.contentHeight(content) + padding
            return CGSize(width: compactWidth, height: height)
        case .media:
            let page: CGFloat
            switch content.mediaPage {
            case .player: page = content.hasMedia ? mediaArtwork : mediaIdleArtwork
            case .mixer: page = max(mixerContentHeight, content.hasMedia ? mediaArtwork : mediaIdleArtwork)
            }
            return CGSize(width: compactWidth, height: mediaSwitchHeight + mediaSwitchGap + page + padding)
        case .shelf:
            return CGSize(width: compactWidth, height: shelfContentHeight(count: content.shelfCount) + padding)
        case .widgets:
            return CGSize(width: gridSize.width, height: gridSize.height)
        }
    }

    /// Pencerenin gövde boyutu: bütün sekmelerin en büyük hâli.
    static func windowBodySize(gridSize: CGSize) -> CGSize {
        IslandTab.allCases.reduce(CGSize.zero) { partial, tab in
            let size = bodySize(for: tab, gridSize: gridSize, content: .tallest)
            return CGSize(width: max(partial.width, size.width), height: max(partial.height, size.height))
        }
    }

    /// Pencerenin tam boyutu: gövde + çentik bölgesi + alttaki sekme çubuğu + şeffaf paylar.
    static func windowSize(gridSize: CGSize, connectorHeight: CGFloat) -> CGSize {
        let body = windowBodySize(gridSize: gridSize)
        return CGSize(
            width: body.width + 2 * sideMargin,
            height: connectorHeight + body.height + tabBarReserve + bottomMargin
        )
    }

    static func gridSize(settings: AppSettings) -> CGSize {
        let size = NotchPanelLayout.dashboardPanelSize(for: settings.canvasSize, pageCount: settings.dashboardPages.count)
        return CGSize(width: size.width, height: size.height)
    }
}
