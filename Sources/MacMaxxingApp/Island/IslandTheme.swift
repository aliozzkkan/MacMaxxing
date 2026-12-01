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
        static let artwork: CGFloat = 14
        static let small: CGFloat = 8
        static let control: CGFloat = 10
    }

    // MARK: Boşluklar

    enum Spacing {
        static let outer: CGFloat = IslandLayoutMetrics.outerPadding
        static let columnGap: CGFloat = IslandLayoutMetrics.columnGap
        static let xs: CGFloat = 2
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
    }

    // MARK: Yazı ölçeği (SF Pro, varsayılan tasarım)

    enum Typography {
        static func title(large: Bool = false) -> Font { .system(size: large ? 19 : 16, weight: .semibold) }
        static func secondary(large: Bool = false) -> Font { .system(size: large ? 14 : 13, weight: .regular) }
        static let headline = Font.system(size: 13, weight: .semibold)
        static let body = Font.system(size: 12, weight: .regular)
        static let bodyStrong = Font.system(size: 12, weight: .semibold)
        static let caption = Font.system(size: 10.5, weight: .regular)
        static let time = Font.system(size: 10.5, weight: .medium).monospacedDigit()
        static let button = Font.system(size: 12, weight: .semibold)
    }

    // MARK: Hareket

    enum Motion {
        static let trackChange = Animation.easeInOut(duration: 0.3)
        static let press = Animation.spring(response: 0.25, dampingFraction: 0.62)
        /// Açılışta öğeler arasındaki gecikme (saniye).
        static let staggerStep: Double = 0.035
        static let staggerBase: Double = 0.06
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
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { shown = true }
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
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .opacity(configuration.isPressed ? 0.78 : (hovering ? 1 : 0.86))
                .brightness(hovering && !configuration.isPressed ? 0.06 : 0)
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
                .animation(reduceMotion ? nil : IslandTheme.Motion.press, value: configuration.isPressed)
                .animation(.easeOut(duration: 0.12), value: hovering)
                .onHover { hovering = $0 }
        }
    }
}

/// Eski ad (takvim görünümü hâlâ kullanıyor).
typealias IslandPressStyle = IslandButtonStyle
