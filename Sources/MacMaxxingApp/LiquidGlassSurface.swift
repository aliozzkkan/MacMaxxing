import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Pencere denetleyicisinden SwiftUI panel görünümüne açılış/kapanış komutu taşır.
/// Pencere son boyutunda kalır; çentikten büyüme yalnızca SwiftUI şeklinde olur.
@MainActor
final class NotchRevealModel: ObservableObject {
    @Published private(set) var isExpanded = true
    /// Son değişikliğin yaylı animasyonla mı yoksa anında mı uygulanacağı.
    private(set) var animatesChange = false
    /// Fiziksel çentik genişliği; bilinmiyorsa görünüm kendi tahminini kullanır.
    var collapsedNotchWidth: CGFloat?

    func setExpanded(_ expanded: Bool, animated: Bool) {
        animatesChange = animated
        isExpanded = expanded
    }

    /// Ekranın üst ortasındaki fiziksel çentik boşluğu; çentiksiz ekranda `nil`.
    static func notchWidth(on screen: NSScreen) -> CGFloat? {
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return nil }
        let gap = right.minX - left.maxX
        return gap > 0 ? gap : nil
    }
}

enum NotchMorphMotion {
    /// Hareketi azalt açıkken yaylar çok kısa bir yumuşak geçişe iner (çağıran unutamaz); animasyon hızı ve
    /// stili kullanıcının tercihinden gelir (`IslandMotion.morph`).
    static var openSpring: Animation { IslandMotion.morph(response: 0.38, damping: 0.76) }
    static var closeSpring: Animation { IslandMotion.morph(response: 0.27, damping: 0.96) }
    static var contentOpenDelay: Double { IslandMotion.scaled(0.05) }
    static var contentCloseDuration: Double { IslandMotion.scaled(0.16) }
    /// Kapanış yayının oturması için pencerenin gizlenmeden önce beklediği süre.
    static var collapseDuration: Double { IslandMotion.scaled(0.34) }
    /// Klasik düzende açık panelin köşe yarıçapı; "Köşe yuvarlaklığı" ayarıyla ölçeklenir.
    static var expandedCornerRadius: CGFloat { IslandShapeMetrics.scaled(34) }
    /// Ada düzeni: sekme çubuğu içerikten sonra gelir, kapanışta önce gider.
    static var tabBarOpenSpring: Animation { IslandMotion.morph(response: 0.32, damping: 0.8) }
    static var tabBarOpenDelay: Double { IslandMotion.scaled(0.12) }
    static var tabBarCloseDuration: Double { IslandMotion.scaled(0.12) }
    /// Ada kapanırken yayın sekme çubuğundan sonra başlama gecikmesi.
    static var islandCloseDelay: Double { IslandMotion.scaled(0.06) }
    static var islandCollapseDuration: Double { IslandMotion.scaled(0.34) }

    static func collapsedSize(notchWidth: CGFloat?, panelWidth: CGFloat, connectorHeight: CGFloat) -> CGSize {
        CGSize(
            width: notchWidth ?? max(112, panelWidth * 0.22),
            height: max(24, connectorHeight)
        )
    }
}

/// `DashboardNotchPanelShape` yolunu üst orta çıpalı, ilerlemeyle büyüyen bir dikdörtgene çizer.
/// `expandedSize` verilirse tam açık hâlin hedefi pencere değil bu boyuttur (ada düzeni sekmeleri);
/// boyut da canlandırılabilir olduğundan sekmeler arası geçiş tek bir şekil morph'u olur.
///
/// `hangsFromEdge` (ada düzeni) şekli `IslandHangingShape` ile çizer: üst kenar düz ve ekran tepesine yapışık,
/// üst dış köşelerde küçük ters yaylar, sürekli yuvarlak alt köşeler. Bu kipte `expandedSize` yaylar hariç
/// gövde boyutudur ve ilerleme 1'i aşınca (yay aşımı) şekil pencere sınırına kadar büyüyebilir.
struct NotchMorphShape: Shape {
    var progress: CGFloat
    let collapsedSize: CGSize
    let connectorMetrics: DashboardNotchConnectorMetrics?
    var style: DashboardNotchConnectorStyle = .classic
    /// 0 = pencerenin tamamı.
    var expandedWidth: CGFloat = 0
    var expandedHeight: CGFloat = 0
    /// Ada düzeni: ekran kenarından sarkan şekil.
    var hangsFromEdge = false
    /// Ada düzeninde üstte ters yay (çentik/ekran kenarı var) mı, yoksa yuvarlak üst köşe mi.
    var hasScreenEdge = true

    init(
        progress: CGFloat,
        collapsedSize: CGSize,
        connectorMetrics: DashboardNotchConnectorMetrics?,
        style: DashboardNotchConnectorStyle = .classic,
        expandedSize: CGSize? = nil,
        hangsFromEdge: Bool = false,
        hasScreenEdge: Bool = true
    ) {
        self.progress = progress
        self.collapsedSize = collapsedSize
        self.connectorMetrics = connectorMetrics
        self.style = style
        self.expandedWidth = expandedSize?.width ?? 0
        self.expandedHeight = expandedSize?.height ?? 0
        self.hangsFromEdge = hangsFromEdge
        self.hasScreenEdge = hasScreenEdge
    }

    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(progress, AnimatablePair(expandedWidth, expandedHeight)) }
        set {
            progress = newValue.first
            expandedWidth = newValue.second.first
            expandedHeight = newValue.second.second
        }
    }

    /// Tam açık hâlin boyutu; yay aşımı pencere sınırına taşmasın diye pencereyle kırpılır.
    func expandedSize(in rect: CGRect) -> CGSize {
        CGSize(
            width: expandedWidth > 0 ? min(expandedWidth, rect.width) : rect.width,
            height: expandedHeight > 0 ? min(expandedHeight, rect.height) : rect.height
        )
    }

    /// Yayların o anki yarıçapı: çentikten açılırken 0'dan büyür.
    func flareRadius() -> CGFloat {
        guard hangsFromEdge, hasScreenEdge else { return 0 }
        return IslandShapeMetrics.flareRadius * min(max(progress, 0), 1)
    }

    func morphRect(in rect: CGRect) -> CGRect {
        guard hangsFromEdge else {
            let t = min(max(progress, 0), 1)
            let target = expandedSize(in: rect)
            let width = collapsedSize.width + (target.width - collapsedSize.width) * t
            let height = collapsedSize.height + (target.height - collapsedSize.height) * t
            return CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
        }
        // Ada kipi: ilerleme 1'i aşabilir (yay aşımı); şekil pencere sınırını aşmaz.
        let t = min(max(progress, 0), IslandShapeMetrics.maximumProgress)
        let flare = flareRadius()
        let bodyWidth = collapsedSize.width + (max(expandedWidth, 1) - collapsedSize.width) * t
        let bodyHeight = collapsedSize.height + (max(expandedHeight, 1) - collapsedSize.height) * t
        let width = min(bodyWidth + 2 * flare, rect.width)
        let height = min(bodyHeight, rect.height)
        return CGRect(x: rect.midX - width / 2, y: rect.minY, width: width, height: height)
    }

    func cornerRadius() -> CGFloat {
        let t = min(max(progress, 0), 1)
        if hangsFromEdge {
            return IslandShapeMetrics.collapsedBottomRadius
                + (IslandShapeMetrics.expandedBottomRadius - IslandShapeMetrics.collapsedBottomRadius) * t
        }
        let start = collapsedSize.height / 2
        return start + (NotchMorphMotion.expandedCornerRadius - start) * t
    }

    func path(in rect: CGRect) -> Path {
        if hangsFromEdge {
            return IslandHangingShape(
                flare: flareRadius(),
                bottomRadius: cornerRadius(),
                topCornerRadius: hasScreenEdge ? 0 : IslandShapeMetrics.floatingTopRadius
            ).path(in: morphRect(in: rect))
        }
        return DashboardNotchPanelShape(
            connectorMetrics: connectorMetrics,
            cornerRadius: cornerRadius(),
            style: style
        ).path(in: morphRect(in: rect))
    }
}

/// Liquid Glass açıkken klasik panel arka planının yerine geçen cam yüzey.
struct LiquidGlassPanelBackground: View {
    let material: LiquidGlassMaterial
    let shape: AnyShape
    let opacity: Double
    let connectorHeight: CGFloat
    let panelHeight: CGFloat
    /// Şekil pencereden küçükken (ada düzeni) geçişin bittiği yükseklik; `nil` = pencerenin tamamı.
    var visibleHeight: CGFloat?
    var edge: Edge = .classic
    /// Camın kurulduğu sabit şekil; `shape` bunu maske olarak açar. Sistem camı şekli her değiştiğinde
    /// filtresini yeniden kurar, Şeffaf Cam'ın ayarı da açılış boyunca kaybolurdu.
    var restingShape: AnyShape?
    /// Camın üzerindeki renk tonu (`nil` = nötr). Okunurluk için `LiquidGlassTintContrast` ile kısılır.
    var glassTint: AppColorValue?

    /// Yüzeyin kenar parlaması.
    enum Edge {
        /// Klasik panel: üstten alta solan 1 pt iç çizgi.
        case classic
        /// Ada: üst kenar ekrana yapışık olduğundan çizgi yalnızca çentik altında başlar.
        case island
        /// Çentiksiz ekranda yüzen ada: üst kenar da görünür olduğundan çizgi tüm çevreyi eşit çizer.
        case floating
        /// Çizgi yok (çizgiyi kullanan görünüm kendisi çizer).
        case none
    }

    @Environment(\.widgetPanelIsLight) private var isLight
    /// "Bulanıklık yoğunluğu", "Renk tonu yoğunluğu" ve "Kırılma efekti" (cam ince ayarı).
    @ObservedObject private var customization = IslandCustomizationModel.shared

    private var fine: IslandCustomization { customization.value }

    private var level: Double { min(max(opacity, 0), 1) }

    var body: some View {
        ZStack {
            // Cam yoğunluğu azaldıkça arkadaki koyu (açık temada beyaz) katman öne çıkar.
            // Şeffaf Cam bu katmanı almaz: arkasını göstermek onun tek işi.
            if material != .clear {
                (isLight ? Color.white : Color.black).opacity((1 - level) * 0.6)
            }

            if material.isGlass {
                glassLayer.opacity(min(fine.glassBlurIntensity, 1))
                if fine.glassBlurIntensity > 1 { extraFrost }
            }

            Self.tint(material, isLight: isLight, intensity: fine.glassTintIntensity)

            if let wash = washColor {
                wash.opacity(washOpacity).allowsHitTesting(false)
            }

            // Menü çubuğunun arkasında kalan bölge siyahtır: çentikle birleşir, menü yazıları okunur.
            // Geçiş yoktur; camın kendisi her türde ve temada menü çubuğunun hemen altından başlar.
            if connectorHeight > 0 {
                VStack(spacing: 0) {
                    Color.black.frame(height: connectorHeight)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
            }

            edgeHighlight
        }
        .accessibilityHidden(true)
    }

    /// Tonun en güçlü hâli; Şeffaf Cam'da arkasını gösterme işi bozulmasın diye daha hafiftir.
    private var requestedWash: Double { (material == .clear ? 0.18 : 0.3) * fine.glassTintIntensity }

    private var washColor: Color? { material.isGlass ? glassTint.map(\.swiftUIColor) : nil }

    /// Metin okunurluğu için kısılmış karışım oranı.
    private var washOpacity: Double {
        guard material.isGlass, let glassTint else { return 0 }
        return LiquidGlassTintContrast.clampedOpacity(requested: requestedWash, color: glassTint, isLight: isLight)
    }

    /// Camın üstündeki ton. Derin Cam içeriği her zeminde okutur, Şeffaf Cam arkasını gösterir.
    /// Ayarlardaki önizlemeler de buradan çizilir.
    static func tint(_ material: LiquidGlassMaterial, isLight: Bool, intensity: Double = 1) -> Color {
        func scaled(_ opacity: Double) -> Double { min(max(opacity * intensity, 0), 1) }
        switch (material, isLight) {
        case (.deep, false): return Color.black.opacity(scaled(0.7))
        case (.clear, false): return Color.black.opacity(scaled(0.3))
        case (.deep, true): return Color.white.opacity(scaled(0.72))
        case (.clear, true): return Color.white.opacity(scaled(0.24))
        case (.solid, _): return Color.black
        }
    }

    /// Bulanıklık yoğunluğu 1'i aşınca camın üstüne eklenen ince buzlanma katmanı (en çok 0,5 → yarı opak).
    private var extraFrost: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .opacity(min((fine.glassBlurIntensity - 1) / 0.5, 1))
            .clipShape(shape)
            .allowsHitTesting(false)
    }

    /// Şeffaf camın kenarı daha parlaktır: cam gövdeyi ince ışık çizgisi taşır.
    private var rimOpacity: Double { material == .clear ? 0.42 : 0.2 }

    @ViewBuilder
    private var edgeHighlight: some View {
        switch edge {
        case .classic:
            shape
                .stroke(
                    LinearGradient(
                        colors: isLight
                            ? [Color.black.opacity(0.16), Color.black.opacity(0.04)]
                            : [Color.white.opacity(0.22), Color.white.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 2
                )
                .clipShape(shape)
                .allowsHitTesting(false)
        case .island:
            let start = min(max(connectorHeight / max(panelHeight, 1), 0), 0.9)
            let end = min(max((visibleHeight ?? panelHeight) / max(panelHeight, 1), start + 0.01), 1)
            shape
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .clear, location: start),
                            .init(color: isLight ? Color.black.opacity(0.12) : Color.white.opacity(rimOpacity), location: end)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
                .clipShape(shape)
                .allowsHitTesting(false)
        case .floating:
            shape
                .stroke(isLight ? Color.black.opacity(0.12) : Color.white.opacity(rimOpacity), lineWidth: 1.5)
                .clipShape(shape)
                .allowsHitTesting(false)
        case .none:
            EmptyView()
        }
    }

    @available(macOS 26.0, *)
    private var glassVariant: Glass {
        let base: Glass = material == .clear ? .clear : .regular
        guard glassTint != nil, let color = washColor else { return base }
        return base.tint(color.opacity(washOpacity))
    }

    /// macOS 26+ sistem Liquid Glass'ı; daha eskide `NSVisualEffectView`.
    @ViewBuilder
    private var glassLayer: some View {
        if #available(macOS 26.0, *) {
            Color.clear
                .glassEffect(glassVariant, in: restingShape ?? shape)
                .environment(\.colorScheme, isLight ? .light : .dark)
                .background { if material == .clear && fine.glassRefractionEnabled { LiquidGlassRefractionTuner() } }
                .id(fine.glassRefractionEnabled)
                .mask { if restingShape == nil { Rectangle() } else { shape } }
        } else {
            GlassBackdropView(role: .panel(isLight: isLight))
        }
    }
}
