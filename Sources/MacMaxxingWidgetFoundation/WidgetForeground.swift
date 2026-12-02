import SwiftUI

private struct WidgetPanelIsLightKey: EnvironmentKey {
    static let defaultValue = false
}

public extension EnvironmentValues {
    /// Liquid Glass paneli açık temada çiziliyor mu. Varsayılan `false`: her şey eskisi gibi beyaz
    /// ön planla çizilir. Panel kökü yalnızca açık cam gerçekten çizilirken `true` yapar.
    var widgetPanelIsLight: Bool {
        get { self[WidgetPanelIsLightKey.self] }
        set { self[WidgetPanelIsLightKey.self] = newValue }
    }
}

private struct WidgetContrastOverrideKey: EnvironmentKey {
    static let defaultValue: ColorSchemeContrast? = nil
}

public extension EnvironmentValues {
    /// Sistem kontrast ayarını geçersiz kılar (`nil` = sistem). Sistem ortam değeri salt okunur olduğundan
    /// render testleri ve ileride uygulama içi kontrast anahtarı bunu kullanır.
    var widgetContrastOverride: ColorSchemeContrast? {
        get { self[WidgetContrastOverrideKey.self] }
        set { self[WidgetContrastOverrideKey.self] = newValue }
    }

    /// Sistem ayarı ile geçersiz kılma birleşimi: Artırılmış Kontrast etkin mi.
    var widgetIncreasedContrast: Bool {
        (widgetContrastOverride ?? colorSchemeContrast) == .increased
    }
}

/// Panel temasına göre değişen anlamsal ön plan stili.
///
/// Koyu panelde (`widgetPanelIsLight == false`) tam olarak `Color.white.opacity(x)` çözülür, yani
/// çıktı piksel piksel eskisiyle aynıdır. Açık panelde aynı opaklık koyu mürekkebe çevrilir.
public struct WidgetInkStyle: ShapeStyle {
    public let darkAlpha: Double

    public init(_ darkAlpha: Double = 1) {
        self.darkAlpha = darkAlpha
    }

    public func resolve(in environment: EnvironmentValues) -> Color {
        let alpha = environment.widgetIncreasedContrast ? WidgetInk.increasedContrastAlpha(darkAlpha) : darkAlpha
        return WidgetInk.color(alpha, isLight: environment.widgetPanelIsLight)
    }
}

public enum WidgetInk {
    /// Açık panelde metin ve çizgi rengi.
    public static let lightInk = (red: 0.04, green: 0.06, blue: 0.10)

    /// Koyu paneldeki beyaz opaklığının açık paneldeki karşılığı. Soluk dolgu ve çizgiler (<0,2)
    /// hafif kalır; metin düzeyleri (>=0,2) açık zeminde okunur kalacak biçimde güçlendirilir.
    public static func lightAlpha(forDarkAlpha x: Double) -> Double {
        let x = min(max(x, 0), 1)
        if x < 0.2 { return x * 0.8 }
        return min(1, 0.16 + (x - 0.2) * 1.15)
    }

    /// Artırılmış Kontrast açıkken opaklığı yükseltir: ince çizgi ve dolgular (<0,2) belirgin bir
    /// çizgi düzeyine (en çok 0,4), metin düzeyleri beyaza/tam mürekkebe doğru çekilir.
    /// Standart kontrastta kullanılmaz; çıktı eskisiyle aynıdır.
    public static func increasedContrastAlpha(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        if x <= 0.001 { return 0 }
        if x < 0.2 { return min(0.4, x * 2 + 0.1) }
        return x + (1 - x) * 0.45
    }

    public static func color(_ x: Double, isLight: Bool) -> Color {
        guard isLight else { return Color.white.opacity(x) }
        return Color(red: lightInk.red, green: lightInk.green, blue: lightInk.blue)
            .opacity(lightAlpha(forDarkAlpha: x))
    }

    /// Koyu panelde `white.opacity(x)`, açık panelde koyu mürekkep.
    public static func fg(_ x: Double = 1) -> WidgetInkStyle { WidgetInkStyle(x) }
}
