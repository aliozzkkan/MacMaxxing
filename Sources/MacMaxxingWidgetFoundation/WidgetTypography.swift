import SwiftUI

/// Dashboard widgetlarında okunabilirliğin alt sınırı.
/// Kullanıcı metin ölçeğini küçültse veya bir widget daha küçük bir değer istese bile
/// görünür metin bu punto değerinin altına inmez.
public enum WidgetTypographyMetrics {
    public static let minimumReadablePointSize: CGFloat = 10

    public static func contentPointSize(baseSize: CGFloat, scale: CGFloat) -> CGFloat {
        max(minimumReadablePointSize, baseSize * scale)
    }

    public static func titlePointSize(baseSize: CGFloat) -> CGFloat {
        max(minimumReadablePointSize, baseSize)
    }
}

private struct WidgetFontScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

public extension EnvironmentValues {
    var widgetFontScale: CGFloat {
        get { self[WidgetFontScaleKey.self] }
        set { self[WidgetFontScaleKey.self] = max(0.5, min(newValue, 2)) }
    }
}

private struct WidgetSystemFontModifier: ViewModifier {
    @Environment(\.widgetFontScale) private var scale

    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(.system(
            size: WidgetTypographyMetrics.contentPointSize(baseSize: size, scale: scale),
            weight: weight,
            design: design
        ))
    }
}

private struct WidgetTitleFontModifier: ViewModifier {
    let size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        // Widget başlıkları kullanıcı tarafından ölçeklenen içerik tipografisinin
        // parçası değildir. Bu nedenle ortamın widgetFontScale değerini okumaz.
        content.font(.system(
            size: WidgetTypographyMetrics.titlePointSize(baseSize: size),
            weight: weight,
            design: design
        ))
    }
}

public extension View {
    /// Widget içindeki sabit punto değerlerini, yalnızca o widget'a ait ayarla ölçekler.
    func widgetFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default
    ) -> some View {
        modifier(WidgetSystemFontModifier(size: size, weight: weight, design: design))
    }

    func widgetFontScale(percentage: Int) -> some View {
        environment(\.widgetFontScale, CGFloat(percentage) / 100)
    }

    /// Widget adları için sabit tipografi. İçerik metni boyutu ayarından etkilenmez.
    func widgetTitleFont(
        size: CGFloat,
        weight: Font.Weight = .semibold,
        design: Font.Design = .rounded
    ) -> some View {
        modifier(WidgetTitleFontModifier(size: size, weight: weight, design: design))
    }
}
