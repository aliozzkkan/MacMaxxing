import SwiftUI

/// Dynamic Island gibi ekran kenarından sarkan ada şekli.
/// Üst kenar düz ve ekranın tepesine yapışıktır; iki üst dış köşede küçük, içe kıvrılan (ters) yaylar
/// adanın menü çubuğu/çentik siyahına erimesini sağlar. Alt köşeler sürekli (squircle benzeri) yuvarlaktır.
///
/// `rect` yayların açıklığı dahil dış dikdörtgendir: gövde her yandan `flare` kadar içeridedir.
/// `flare == 0` iken üst köşeler `topCornerRadius` ile yuvarlanır (çentiksiz ekranda yüzen ada).
struct IslandHangingShape: Shape {
    var flare: CGFloat
    var bottomRadius: CGFloat
    var topCornerRadius: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let flare = min(max(flare, 0), rect.width / 4, rect.height / 4)
        let bodyLeft = rect.minX + flare
        let bodyRight = rect.maxX - flare
        let bodyWidth = bodyRight - bodyLeft
        let bottom = min(max(bottomRadius, 0), bodyWidth / 2, max(rect.height - flare, 0) / 1.3)
        let top = flare > 0 ? 0 : min(max(topCornerRadius, 0), bodyWidth / 2, rect.height / 2)
        // Sürekli köşe: eğri düz kenarda biraz erken başlar.
        let reach: CGFloat = 1.22
        let handle: CGFloat = 0.34

        // Sol üst uç noktadan başla.
        if flare > 0 {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            // Sağ ters yay: uçtan (maxX, minY) gövde kenarına (bodyRight, minY + flare).
            let k: CGFloat = 0.5523
            path.addCurve(
                to: CGPoint(x: bodyRight, y: rect.minY + flare),
                control1: CGPoint(x: rect.maxX - k * flare, y: rect.minY),
                control2: CGPoint(x: bodyRight, y: rect.minY + flare - k * flare)
            )
        } else {
            path.move(to: CGPoint(x: bodyLeft + top, y: rect.minY))
            path.addLine(to: CGPoint(x: bodyRight - top, y: rect.minY))
            if top > 0 {
                path.addQuadCurve(
                    to: CGPoint(x: bodyRight, y: rect.minY + top),
                    control: CGPoint(x: bodyRight, y: rect.minY)
                )
            }
        }

        // Sağ kenar ve sağ alt köşe.
        let reachDistance = bottom * reach
        path.addLine(to: CGPoint(x: bodyRight, y: rect.maxY - reachDistance))
        path.addCurve(
            to: CGPoint(x: bodyRight - reachDistance, y: rect.maxY),
            control1: CGPoint(x: bodyRight, y: rect.maxY - reachDistance * handle),
            control2: CGPoint(x: bodyRight - reachDistance * handle, y: rect.maxY)
        )

        // Alt kenar ve sol alt köşe.
        path.addLine(to: CGPoint(x: bodyLeft + reachDistance, y: rect.maxY))
        path.addCurve(
            to: CGPoint(x: bodyLeft, y: rect.maxY - reachDistance),
            control1: CGPoint(x: bodyLeft + reachDistance * handle, y: rect.maxY),
            control2: CGPoint(x: bodyLeft, y: rect.maxY - reachDistance * handle)
        )

        // Sol kenar ve sol ters yay.
        if flare > 0 {
            path.addLine(to: CGPoint(x: bodyLeft, y: rect.minY + flare))
            let k: CGFloat = 0.5523
            path.addCurve(
                to: CGPoint(x: rect.minX, y: rect.minY),
                control1: CGPoint(x: bodyLeft, y: rect.minY + flare - k * flare),
                control2: CGPoint(x: rect.minX + k * flare, y: rect.minY)
            )
        } else {
            path.addLine(to: CGPoint(x: bodyLeft, y: rect.minY + top))
            if top > 0 {
                path.addQuadCurve(
                    to: CGPoint(x: bodyLeft + top, y: rect.minY),
                    control: CGPoint(x: bodyLeft, y: rect.minY)
                )
            }
        }
        path.closeSubpath()
        return path
    }
}

/// Ada düzeninin ölçüleri ve şekil sabitleri. Köşe yuvarlaklığı ve ters yay yarıçapı kullanıcı
/// tercihinden (`IslandCustomization`) türetilir; varsayılanlar bugünkü değerlerdir.
enum IslandShapeMetrics {
    /// Üst dış köşelerdeki ters yayın yarıçapı.
    static var flareRadius: CGFloat { CGFloat(IslandCustomizationRuntime.current.flareRadius) }
    static var collapsedBottomRadius: CGFloat { 10 }
    static var expandedBottomRadius: CGFloat { scaled(32) }
    /// Çentiksiz ekranda üst köşelerin yarıçapı.
    static var floatingTopRadius: CGFloat { 22 }
    /// Yay aşımının izin verilen en büyük ilerlemesi.
    static let maximumProgress: CGFloat = 1.3

    /// Köşe yuvarlaklığı çarpanını (0,5–1,5) uygular.
    static func scaled(_ radius: CGFloat) -> CGFloat {
        radius * CGFloat(IslandCustomizationRuntime.current.cornerScale)
    }
}
