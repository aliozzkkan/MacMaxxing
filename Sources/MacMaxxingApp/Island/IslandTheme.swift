import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Ada düzeninin ortak tasarım değerleri: yüzey dolguları, metin opaklıkları, köşe yarıçapları,
/// boşluklar ve yazı ölçeği. Düz `enum`; başka görünümler de kullanabilir.
enum IslandTheme {
    // MARK: Yüzeyler

    enum Surface {
        /// Pasif iç yüzey (boş kapak, kuyruk görseli yer tutucusu).
        static let fill = WidgetInk.fg(0.06)
        /// Seçili / vurgulu iç yüzey (seçili sekme).
        static let fillStrong = WidgetInk.fg(0.17)
        /// İnce çerçeve ve ayırıcı çizgiler.
        static let hairline = WidgetInk.fg(0.12)
        static let divider = WidgetInk.fg(0.08)
        static let track = WidgetInk.fg(0.14)
        static let outline = WidgetInk.fg(0.22)
    }

    // MARK: Metin

    enum Text {
        static let primary = WidgetInk.fg(0.96)
        static let secondary = WidgetInk.fg(0.60)
        static let tertiary = WidgetInk.fg(0.42)
    }

    // MARK: Köşe yarıçapları

    enum Radius {
        /// Küçük etiket / kapak köşesi.
        static let chip: CGFloat = 6
        static let small: CGFloat = 8
        static let control: CGFloat = 10
        static let tile: CGFloat = 12
        static let artwork: CGFloat = 14
        static let card: CGFloat = 16
        /// Büyük kart / bildirim yüzeyi.
        static let sheet: CGFloat = 22
    }

    // MARK: Anlamsal renkler

    enum Accent {
        /// Uyarı / yükseltilmiş değer (ör. 100% üstü ses).
        static let warning = Color.orange
        /// Yıkıcı veya "bugün" vurgusu (takvim kırmızısı).
        static let destructive = Color(red: 1.0, green: 0.27, blue: 0.23)
        /// Seçili / etkin kontrolün üstündeki yazı rengi.
        static let onControl = Color.white
        static let onControlDark = Color.black

        /// Açık dolgulu kontrol (oynat düğmesi vb.) üstündeki ikon rengi: koyu panelde siyah, açık panelde beyaz.
        static func onControlFill(panelIsLight: Bool) -> Color {
            panelIsLight ? onControl.opacity(0.96) : onControlDark.opacity(0.88)
        }
        /// Düzenleme kipinde karonun üstüne inen perde.
        static func scrim(panelIsLight: Bool) -> Color {
            panelIsLight ? onControl.opacity(0.5) : onControlDark.opacity(0.42)
        }
        /// Karo üstü yuvarlak düğmenin dolgusu.
        static func chipFill(panelIsLight: Bool) -> Color {
            panelIsLight ? onControl.opacity(0.92) : onControlDark.opacity(0.55)
        }
    }

    // MARK: Odak halkası (klavye)

    enum Focus {
        static let color = Color.accentColor
        static let lineWidth: CGFloat = 2
    }

    // MARK: Boşluklar

    enum Spacing {
        static var outer: CGFloat { IslandLayoutMetrics.outerPadding }
        static var columnGap: CGFloat { IslandLayoutMetrics.columnGap }
        static let xs: CGFloat = 2
        static var s: CGFloat { IslandLayoutMetrics.dense(8) }
        static var m: CGFloat { IslandLayoutMetrics.dense(12) }
        static var l: CGFloat { IslandLayoutMetrics.dense(16) }
    }

    // MARK: Yazı ölçeği (SF Pro; `islandFont` kullanıcının metin boyutu ayarıyla ölçekler)

    /// Ölçeklenebilir yazı tanımı. Boyut `Arayüz metin boyutu` ayarıyla çarpılır.
    struct TextStyle: Sendable {
        let size: CGFloat
        let weight: Font.Weight
        var design: Font.Design = .default
        var monospacedDigits = false

        /// Aynı stil, sabit genişlikli rakamlarla.
        var digits: TextStyle { TextStyle(size: size, weight: weight, design: design, monospacedDigits: true) }

        func font(scale: CGFloat = 1) -> Font {
            let base = Font.system(size: (size * scale * 2).rounded() / 2, weight: weight, design: design)
            return monospacedDigits ? base.monospacedDigit() : base
        }
    }

    enum Typography {
        static func title(large: Bool = false) -> TextStyle { .init(size: large ? 19 : 16, weight: .semibold) }
        static func secondary(large: Bool = false) -> TextStyle { .init(size: large ? 14 : 13, weight: .regular) }
        /// Büyük yuvarlak başlık (raf başlığı, takvim ayı).
        static let display = TextStyle(size: 14, weight: .bold, design: .rounded)
        /// Odak sayacı gibi büyük rakamlar.
        static let numeral = TextStyle(size: 28, weight: .semibold, design: .rounded, monospacedDigits: true)
        static let headline = TextStyle(size: 13, weight: .semibold)
        static let headlineRounded = TextStyle(size: 13, weight: .semibold, design: .rounded)
        static let body = TextStyle(size: 12, weight: .regular)
        static let bodyStrong = TextStyle(size: 12, weight: .semibold)
        static let label = TextStyle(size: 12, weight: .semibold, design: .rounded)
        static let labelMedium = TextStyle(size: 12, weight: .medium, design: .rounded)
        static let detail = TextStyle(size: 11, weight: .medium, design: .rounded)
        static let detailStrong = TextStyle(size: 11, weight: .semibold, design: .rounded)
        static let micro = TextStyle(size: 10, weight: .medium, design: .rounded)
        static let microStrong = TextStyle(size: 10, weight: .semibold, design: .rounded)
        static let caption = TextStyle(size: 10.5, weight: .regular)
        static let captionStrong = TextStyle(size: 10.5, weight: .semibold)
        static let time = TextStyle(size: 10.5, weight: .medium, monospacedDigits: true)
        static let button = TextStyle(size: 12, weight: .semibold)
        static let headlineMedium = TextStyle(size: 13, weight: .medium)
        static let bodyBold = TextStyle(size: 12, weight: .bold)
        static let smallStrong = TextStyle(size: 11, weight: .semibold)
        static let captionBold = TextStyle(size: 10.5, weight: .bold)
        static let microBold = TextStyle(size: 10, weight: .bold)
        static let microPlainStrong = TextStyle(size: 10, weight: .semibold)
        /// Boş durum simgesi.
        static let symbol = TextStyle(size: 20, weight: .semibold)
        static let symbolMedium = TextStyle(size: 14, weight: .semibold)
        static let symbolSmall = TextStyle(size: 16, weight: .regular)
        static let symbolLarge = TextStyle(size: 26, weight: .medium)
        /// Küçük rozet / sayaç yazısı.
        static let badgeRegular = TextStyle(size: 9.5, weight: .regular)
        static let badge = TextStyle(size: 9.5, weight: .bold)
    }

    // MARK: Hareket

    enum Motion {
        static var trackChange: Animation? { IslandMotion.trackChange }
        static var press: Animation? { IslandMotion.press }
        /// Açılışta öğeler arasındaki gecikme (saniye).
        static let staggerStep: Double = 0.035
        static let staggerBase: Double = 0.06
    }
}

// MARK: - Metin boyutu

/// Kullanıcının "Arayüz metin boyutu" tercihi. Varsayılan `normal` mevcut boyutlardır.
enum IslandTextSize: String, CaseIterable, Identifiable {
    case small, normal, large

    static let defaultsKey = "interfaceTextSize"

    var id: String { rawValue }

    var scale: CGFloat {
        switch self {
        case .small: return 0.9
        case .normal: return 1
        case .large: return 1.14
        }
    }

    var title: String {
        switch self {
        case .small: return L10n.tr("Küçük")
        case .normal: return L10n.tr("Normal")
        case .large: return L10n.tr("Büyük")
        }
    }

    /// Kayıtlı değerden ölçek; `maxScale` sabit boyutlu yüzeylerde taşmayı önler.
    static func scale(forRawValue raw: String?, maxScale: CGFloat? = nil) -> CGFloat {
        let value = (raw.flatMap(IslandTextSize.init(rawValue:)) ?? .normal).scale
        guard let maxScale else { return value }
        return min(value, maxScale)
    }

    static func stored(in defaults: UserDefaults = .standard) -> IslandTextSize {
        defaults.string(forKey: defaultsKey).flatMap(IslandTextSize.init(rawValue:)) ?? .normal
    }
}

private struct IslandTextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    var islandTextScale: CGFloat {
        get { self[IslandTextScaleKey.self] }
        set { self[IslandTextScaleKey.self] = newValue }
    }
}

private struct IslandFontModifier: ViewModifier {
    let style: IslandTheme.TextStyle
    @Environment(\.islandTextScale) private var scale

    func body(content: Content) -> some View {
        content.font(style.font(scale: scale))
    }
}

/// Ada köküne uygulanır: kullanıcı metin boyutunu ortama yazar (değişince canlı güncellenir).
private struct IslandThemed: ViewModifier {
    @AppStorage(IslandTextSize.defaultsKey) private var rawSize = IslandTextSize.normal.rawValue
    /// Sabit boyutlu pencereler için üst sınır; `nil` sınırsız.
    var maxScale: CGFloat?

    func body(content: Content) -> some View {
        content
            .environment(\.islandTextScale, IslandTextSize.scale(forRawValue: rawSize, maxScale: maxScale))
            .modifier(IslandAccentProvider())
    }
}

extension View {
    /// Ada tipografisi: `IslandTheme.Typography` jetonu kullanıcının metin boyutuyla ölçeklenir.
    func islandFont(_ style: IslandTheme.TextStyle) -> some View {
        modifier(IslandFontModifier(style: style))
    }

    /// Ada ve dashboard köklerinde bir kez çağrılır (metin boyutu ortamı).
    func islandThemed() -> some View {
        modifier(IslandThemed())
    }

    /// Sabit pencere boyutlu yüzeyler (yüzen oynatıcı, kilit ekranı, canlı etkinlik hapı): ölçek `maxScale` ile sınırlanır.
    func islandThemed(maxScale: CGFloat) -> some View {
        modifier(IslandThemed(maxScale: maxScale))
    }
}

/// Ada açılınca içeriğin sırayla (kapak → başlık → kontroller → takvim) küçük bir kayma ve
/// solmayla girmesi. `trigger` her açılışta değişir; hareketi azalt açıkken hiçbir şey yapmaz.
/// Varsayılan durum görünürdür, böylece sıralama çalışmazsa içerik asla gizli kalmaz.
private struct IslandStagger: ViewModifier {
    let index: Int
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = true

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 8)
            .onChange(of: trigger) { _, _ in
                guard !reduceMotion else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { shown = false }
                let delay = IslandTheme.Motion.staggerBase + Double(index) * IslandTheme.Motion.staggerStep
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    withAnimation(IslandMotion.reveal) { shown = true }
                }
            }
    }
}

extension View {
    func islandStagger(_ index: Int, trigger: Int) -> some View {
        modifier(IslandStagger(index: index, trigger: trigger))
    }
}

/// Ada düğmeleri: basınca 0,94 yaylı küçülme, üzerine gelince parlama.
struct IslandButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IslandButtonBody(configuration: configuration)
    }

    struct IslandButtonBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        @Environment(\.isFocused) private var focused
        @Environment(\.islandAccent) private var accent

        var body: some View {
            configuration.label
                .overlay {
                    if focused {
                        RoundedRectangle(cornerRadius: IslandTheme.Radius.control, style: .continuous)
                            .strokeBorder(accent, lineWidth: IslandTheme.Focus.lineWidth)
                            .padding(-2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .opacity(configuration.isPressed ? 0.78 : (hovering ? 1 : 0.86))
                .brightness(hovering && !configuration.isPressed ? 0.06 : 0)
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(IslandMotion.press, value: configuration.isPressed)
                .animation(IslandMotion.hover, value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// Eski ad (takvim görünümü hâlâ kullanıyor).
typealias IslandPressStyle = IslandButtonStyle
