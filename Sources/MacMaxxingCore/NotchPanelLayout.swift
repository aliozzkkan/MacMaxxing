public struct NotchPanelPopupOffset: Equatable, Sendable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct NotchPanelDashboardSize: Equatable, Sendable {
    public let width: Double
    public let height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct DashboardNotchConnectorMetrics: Equatable, Sendable {
    public let height: Double
    public let bridgeWidth: Double
    public let shoulderWidth: Double

    public init(height: Double, bridgeWidth: Double, shoulderWidth: Double) {
        self.height = height
        self.bridgeWidth = bridgeWidth
        self.shoulderWidth = shoulderWidth
    }
}

public enum NotchPanelLayout {
    public static let dashboardGridRowHeight = 81.5
    public static let dashboardGridColumnSpacing = 8.0
    public static let dashboardGridRowSpacing = 8.0
    public static let dashboardContentTopPadding = 12.0
    public static let dashboardContentBottomPadding = 12.0
    public static let dashboardHorizontalPadding = 24.0
    public static let dashboardPageIndicatorGap = 4.0
    public static let dashboardPageIndicatorHeight = 20.0
    public static let dashboardPopupHeight = 420.0

    public static func dashboardTopGap(topSafeAreaInset: Double) -> Double {
        // Notch'lu ekranlarda paneli menü çubuğu hattına iki piksel bindirmek,
        // ayrı pencerelerin kenar yumuşatmasından kalan ince ışık çizgisini kapatır.
        topSafeAreaInset > 0 ? -2 : 10
    }

    public static func dashboardCanvasWidth(for canvasSize: WidgetCanvasSize) -> Double {
        let sanitizedSize = WidgetCanvasSize.sanitized(canvasSize)
        let columns = max(1, sanitizedSize.columns)
        let gapWidth = Double(max(0, columns - 1)) * dashboardGridColumnSpacing
        return Double(columns) * dashboardGridRowHeight + gapWidth
    }

    public static func dashboardCanvasHeight(for canvasSize: WidgetCanvasSize) -> Double {
        let sanitizedSize = WidgetCanvasSize.sanitized(canvasSize)
        let rows = max(1, sanitizedSize.rows)
        let gapHeight = Double(max(0, rows - 1)) * dashboardGridRowSpacing
        return Double(rows) * dashboardGridRowHeight + gapHeight
    }

    public static func dashboardPanelSize(for canvasSize: WidgetCanvasSize, pageCount: Int = 1) -> NotchPanelDashboardSize {
        let canvasWidth = dashboardCanvasWidth(for: canvasSize)
        let canvasHeight = dashboardCanvasHeight(for: canvasSize)
        return NotchPanelDashboardSize(
            width: dashboardHorizontalPadding + canvasWidth,
            height: dashboardContentTopPadding + dashboardContentBottomPadding + canvasHeight
                + (pageCount > 1 ? dashboardPageIndicatorGap + dashboardPageIndicatorHeight : 0)
        )
    }

    /// Fiziksel notch ile dashboard arasındaki bağlantıyı panel genişliğiyle
    /// birlikte ölçekler. Küçük panellerde bağlantı gereksiz yere yayılmaz;
    /// geniş panellerdeyse omuzlar seçilen tasarımdaki yumuşak oranı korur.
    public static func dashboardNotchConnectorMetrics(
        forPanelWidth panelWidth: Double
    ) -> DashboardNotchConnectorMetrics {
        let width = max(panelWidth, 0)

        return DashboardNotchConnectorMetrics(
            height: min(max(width * 0.036, 28), 44),
            bridgeWidth: min(max(width * 0.20, 100), 250),
            shoulderWidth: min(max(width * 0.20, 90), 240)
        )
    }

    /// Köprü menü çubuğunun arkasından ekranın tepesine kadar uzanır. Menü çubuğu yüksekliği Mac'e
    /// ve ekran ölçeğine göre değişir; dar panelde genişlikten gelen yükseklik buna yetmeyebilir.
    public static func dashboardNotchConnectorMetrics(
        forPanelWidth panelWidth: Double,
        widthPercentage: Int,
        menuBarHeight: Double
    ) -> DashboardNotchConnectorMetrics {
        let metrics = dashboardNotchConnectorMetrics(forPanelWidth: panelWidth, widthPercentage: widthPercentage)
        return DashboardNotchConnectorMetrics(
            height: max(metrics.height, menuBarHeight),
            bridgeWidth: metrics.bridgeWidth,
            shoulderWidth: metrics.shoulderWidth
        )
    }

    /// Dar ayarlarda bile köprünün ince bir boyun olarak kalacağı en küçük genişlik.
    public static let minimumNotchConnectorBridgeWidth = 24.0

    /// Kullanıcının genişlik ayarını köprüye ve omuzlara birlikte uygular; üst
    /// bölüm daraldıkça çentik üstündeki köprü de küçülür.
    public static func dashboardNotchConnectorMetrics(
        forPanelWidth panelWidth: Double,
        widthPercentage: Int
    ) -> DashboardNotchConnectorMetrics {
        let base = dashboardNotchConnectorMetrics(forPanelWidth: panelWidth)
        let scale = Double(min(max(widthPercentage, 0), 400)) / 100
        return DashboardNotchConnectorMetrics(
            height: base.height,
            bridgeWidth: max(base.bridgeWidth * scale, minimumNotchConnectorBridgeWidth),
            shoulderWidth: base.shoulderWidth * scale
        )
    }

    public static func clampedPopupOffset(
        proposed: NotchPanelPopupOffset,
        containerWidth: Double,
        containerHeight: Double,
        popupWidth: Double,
        popupHeight: Double,
        margin: Double = 12
    ) -> NotchPanelPopupOffset {
        let maxX = max(0, (containerWidth - popupWidth) / 2 - margin)
        let maxY = max(0, (containerHeight - popupHeight) / 2 - margin)

        return NotchPanelPopupOffset(
            x: min(max(proposed.x, -maxX), maxX),
            y: min(max(proposed.y, -maxY), maxY)
        )
    }
}
