import AppKit
import SwiftUI

/// Ada hareket jetonları. Hareketi azalt ayarını kendileri okur (çağıran unutamaz); kullanıcının
/// "Animasyon hızı" ve "Animasyon stili" tercihini de burada uygularlar. Dekoratif hareket (hover, kayma)
/// hareketi azalt açıkken `nil` döner; yer değiştirme animasyonları çok kısa bir yumuşak geçişe iner.
enum IslandMotion {
    /// 1 = varsayılan; büyük değer daha hızlı hareket demektir.
    static var speed: Double { IslandCustomizationRuntime.current.animationSpeed }
    static var style: IslandAnimationStyle { IslandCustomizationRuntime.current.animationStyle }

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Saf eşleme (yay jetonları): stil + hız + hareketi azalt → animasyon (`nil` = animasyonsuz).
    /// Hareketi azalt her zaman kazanır; "Anında" stili animasyonu tamamen kaldırır, "Yumuşak" yayı
    /// aynı süreli bir easeInOut eğrisine çevirir.
    static func resolve(
        response: Double, damping: Double, style: IslandAnimationStyle, speed: Double,
        reduceMotion: Bool, decorative: Bool = false
    ) -> Animation? {
        if reduceMotion { return decorative ? nil : .easeOut(duration: 0.08) }
        let animation: Animation
        switch style {
        case .instant: return nil
        case .spring: animation = .spring(response: response, dampingFraction: damping)
        case .smooth: animation = .easeInOut(duration: response * 1.2)
        }
        return speed == 1 ? animation : animation.speed(max(speed, 0.1))
    }

    /// Saf eşleme (kısa ease jetonları): stil yayı değil karakteri etkilemez; "Anında" kaldırır.
    static func resolveEase(
        duration: Double, inOut: Bool, style: IslandAnimationStyle, speed: Double, reduceMotion: Bool
    ) -> Animation? {
        if reduceMotion || style == .instant { return nil }
        let base: Animation = inOut ? .easeInOut(duration: duration) : .easeOut(duration: duration)
        return speed == 1 ? base : base.speed(max(speed, 0.1))
    }

    private static func spring(_ response: Double, _ damping: Double, decorative: Bool = false) -> Animation? {
        resolve(response: response, damping: damping, style: style, speed: speed, reduceMotion: reduceMotion, decorative: decorative)
    }

    private static func ease(_ duration: Double, inOut: Bool = false) -> Animation? {
        resolveEase(duration: duration, inOut: inOut, style: style, speed: speed, reduceMotion: reduceMotion)
    }

    /// Süreleri hızla ölçekler; "Anında" stilinde neredeyse sıfıra iner.
    static func scaledDuration(_ seconds: Double, style: IslandAnimationStyle, speed: Double) -> Double {
        style == .instant ? 0.01 : seconds / max(speed, 0.1)
    }

    static func scaled(_ seconds: Double) -> Double { scaledDuration(seconds, style: style, speed: speed) }

    static var tabSpring: Animation? { spring(0.42, 0.82) }
    /// Izgara düzeni / düzenleme kipi / seçici değişimleri.
    static var layout: Animation? { spring(0.34, 0.86) }
    /// Açılışta öğelerin yerine oturması.
    static var reveal: Animation? { spring(0.38, 0.86) }
    static var press: Animation? { spring(0.25, 0.62, decorative: true) }
    static var dropTarget: Animation? { spring(0.28, 0.8, decorative: true) }
    static var trackChange: Animation? { ease(0.3, inOut: true) }
    static var hover: Animation? { ease(0.12) }
    static var quick: Animation? { ease(0.15) }
    static var fade: Animation? { ease(0.2) }
    static var toggle: Animation? { ease(0.14) }

    /// Şekil morph'unun yayı: her zaman bir animasyon döner (`withAnimation` çağıranları isteksiz `nil` taşımasın).
    static func morph(response: Double, damping: Double, style: IslandAnimationStyle, speed: Double, reduceMotion: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.1) }
        switch style {
        case .instant: return .linear(duration: 0.01)
        case .smooth: return .easeInOut(duration: response * 1.2).speed(max(speed, 0.1))
        case .spring:
            let spring = Animation.spring(response: response, dampingFraction: damping)
            return speed == 1 ? spring : spring.speed(max(speed, 0.1))
        }
    }

    static func morph(response: Double, damping: Double) -> Animation {
        morph(response: response, damping: damping, style: style, speed: speed, reduceMotion: reduceMotion)
    }
}
