import Foundation
import MacMaxxingCore
import SwiftUI

/// Hareket, renk, şekil, yoğunluk, geri bildirim ve cam ince ayarı tercihleri. Tüm değerlerin
/// varsayılanı mevcut görünüm ve davranıştır; kayıt yalnızca varsayılandan farklı olanı tutar.
enum IslandAnimationStyle: String, CaseIterable, Identifiable, Sendable {
    case spring, smooth, instant

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spring: return L10n.tr("Yaylı")
        case .smooth: return L10n.tr("Yumuşak")
        case .instant: return L10n.tr("Anında")
        }
    }
}

enum IslandAccentSource: String, CaseIterable, Identifiable, Sendable {
    case system, artwork, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return L10n.tr("Sistem")
        case .artwork: return L10n.tr("Albüm kapağından")
        case .custom: return L10n.tr("Özel")
        }
    }
}

enum IslandDensity: String, CaseIterable, Identifiable, Sendable {
    case compact, normal, wide

    var id: String { rawValue }

    /// Dış boşluk, sütun aralığı ve ızgara boşluğuna uygulanan çarpan.
    var scale: CGFloat {
        switch self {
        case .compact: return 0.8
        case .normal: return 1
        case .wide: return 1.15
        }
    }

    var title: String {
        switch self {
        case .compact: return L10n.tr("Kompakt")
        case .normal: return L10n.tr("Normal")
        case .wide: return L10n.tr("Geniş")
        }
    }
}

struct IslandCustomization: Equatable, Sendable {
    // MARK: Aralıklar

    static let animationSpeedRange = 0.5...1.5
    static let cornerScaleRange = 0.5...1.5
    static let flareRadiusRange = 0.0...20.0
    static let glassIntensityRange = 0.0...1.5
    static let defaultFlareRadius = 11.0

    // MARK: Hareket

    var animationSpeed = 1.0
    var animationStyle = IslandAnimationStyle.spring

    // MARK: Renk

    var accentSource = IslandAccentSource.system
    /// `AppColorValue` onaltılık değeri; yalnızca `custom` kaynakta kullanılır.
    var customAccentHex = "0A84FF"

    // MARK: Şekil ve yoğunluk

    /// Açık adanın alt köşe yarıçapına çarpan (1 = bugünkü 32/34 pt).
    var cornerScale = 1.0
    /// Üst dış köşelerdeki ters yayın yarıçapı (pt).
    var flareRadius = IslandCustomization.defaultFlareRadius
    var density = IslandDensity.normal

    // MARK: Geri bildirim

    var hapticsEnabled = true
    var interfaceSoundsEnabled = false
    /// Dokunsal geri bildirimi ve arayüz seslerini birlikte kapatan ana anahtar.
    var silentMode = false

    // MARK: Cam ince ayarı

    var glassBlurIntensity = 1.0
    var glassTintIntensity = 1.0
    var glassRefractionEnabled = true

    static let `default` = IslandCustomization()

    var hapticsActive: Bool { hapticsEnabled && !silentMode }
    var soundsActive: Bool { interfaceSoundsEnabled && !silentMode }

    var customAccent: AppColorValue { AppColorValue(rawValue: customAccentHex) ?? AppColorValue(rawValue: "0A84FF")! }

    /// Her değeri izin verilen aralığa çeker (bozuk yedek ya da elle yazılmış değer güvenli kalır).
    func clamped() -> IslandCustomization {
        var value = self
        value.animationSpeed = Self.clamp(animationSpeed, Self.animationSpeedRange, fallback: 1)
        value.cornerScale = Self.clamp(cornerScale, Self.cornerScaleRange, fallback: 1)
        value.flareRadius = Self.clamp(flareRadius, Self.flareRadiusRange, fallback: Self.defaultFlareRadius)
        value.glassBlurIntensity = Self.clamp(glassBlurIntensity, Self.glassIntensityRange, fallback: 1)
        value.glassTintIntensity = Self.clamp(glassTintIntensity, Self.glassIntensityRange, fallback: 1)
        if AppColorValue(rawValue: customAccentHex) == nil { value.customAccentHex = Self.default.customAccentHex }
        return value
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }

    // MARK: Kayıt

    enum Key {
        static let animationSpeed = "animationSpeed"
        static let animationStyle = "animationStyle"
        static let accentSource = "islandAccentSource"
        static let customAccent = "islandAccentCustomColor"
        static let cornerScale = "islandCornerScale"
        static let flareRadius = "islandFlareRadius"
        static let density = "islandDensity"
        static let haptics = "hapticsEnabled"
        static let sounds = "interfaceSoundsEnabled"
        static let silentMode = "silentModeEnabled"
        static let glassBlur = "glassBlurIntensity"
        static let glassTint = "glassTintIntensity"
        static let glassRefraction = "glassRefractionEnabled"
    }

    /// Ayar yedeğine giren anahtarlar ve değer kuralları (`SettingsTransferService` bunları ekler).
    enum TransferRule {
        case bool, string, double(ClosedRange<Double>)
    }

    static let transferRules: [String: TransferRule] = [
        Key.animationSpeed: .double(animationSpeedRange),
        Key.animationStyle: .string, Key.accentSource: .string, Key.customAccent: .string,
        Key.cornerScale: .double(cornerScaleRange), Key.flareRadius: .double(flareRadiusRange),
        Key.density: .string, Key.haptics: .bool, Key.sounds: .bool, Key.silentMode: .bool,
        Key.glassBlur: .double(glassIntensityRange), Key.glassTint: .double(glassIntensityRange),
        Key.glassRefraction: .bool
    ]

    static func load(from defaults: UserDefaults = .standard) -> IslandCustomization {
        var value = IslandCustomization()
        func double(_ key: String) -> Double? { defaults.object(forKey: key) as? Double }
        func bool(_ key: String) -> Bool? { defaults.object(forKey: key) as? Bool }
        value.animationSpeed = double(Key.animationSpeed) ?? value.animationSpeed
        value.animationStyle = defaults.string(forKey: Key.animationStyle).flatMap(IslandAnimationStyle.init(rawValue:)) ?? .spring
        value.accentSource = defaults.string(forKey: Key.accentSource).flatMap(IslandAccentSource.init(rawValue:)) ?? .system
        value.customAccentHex = defaults.string(forKey: Key.customAccent) ?? value.customAccentHex
        value.cornerScale = double(Key.cornerScale) ?? value.cornerScale
        value.flareRadius = double(Key.flareRadius) ?? value.flareRadius
        value.density = defaults.string(forKey: Key.density).flatMap(IslandDensity.init(rawValue:)) ?? .normal
        value.hapticsEnabled = bool(Key.haptics) ?? value.hapticsEnabled
        value.interfaceSoundsEnabled = bool(Key.sounds) ?? value.interfaceSoundsEnabled
        value.silentMode = bool(Key.silentMode) ?? value.silentMode
        value.glassBlurIntensity = double(Key.glassBlur) ?? value.glassBlurIntensity
        value.glassTintIntensity = double(Key.glassTint) ?? value.glassTintIntensity
        value.glassRefractionEnabled = bool(Key.glassRefraction) ?? value.glassRefractionEnabled
        return value.clamped()
    }

    /// Varsayılana eşit değerin anahtarı silinir; yedek ve disk temiz kalır.
    func save(to defaults: UserDefaults = .standard) {
        let value = clamped()
        let base = Self.default
        func store(_ key: String, _ current: Any, _ fallback: Any, equal: Bool) {
            if equal { defaults.removeObject(forKey: key) } else { defaults.set(current, forKey: key) }
        }
        store(Key.animationSpeed, value.animationSpeed, base.animationSpeed, equal: value.animationSpeed == base.animationSpeed)
        store(Key.animationStyle, value.animationStyle.rawValue, base.animationStyle.rawValue, equal: value.animationStyle == base.animationStyle)
        store(Key.accentSource, value.accentSource.rawValue, base.accentSource.rawValue, equal: value.accentSource == base.accentSource)
        store(Key.customAccent, value.customAccentHex, base.customAccentHex, equal: value.customAccentHex == base.customAccentHex)
        store(Key.cornerScale, value.cornerScale, base.cornerScale, equal: value.cornerScale == base.cornerScale)
        store(Key.flareRadius, value.flareRadius, base.flareRadius, equal: value.flareRadius == base.flareRadius)
        store(Key.density, value.density.rawValue, base.density.rawValue, equal: value.density == base.density)
        store(Key.haptics, value.hapticsEnabled, base.hapticsEnabled, equal: value.hapticsEnabled == base.hapticsEnabled)
        store(Key.sounds, value.interfaceSoundsEnabled, base.interfaceSoundsEnabled, equal: value.interfaceSoundsEnabled == base.interfaceSoundsEnabled)
        store(Key.silentMode, value.silentMode, base.silentMode, equal: value.silentMode == base.silentMode)
        store(Key.glassBlur, value.glassBlurIntensity, base.glassBlurIntensity, equal: value.glassBlurIntensity == base.glassBlurIntensity)
        store(Key.glassTint, value.glassTintIntensity, base.glassTintIntensity, equal: value.glassTintIntensity == base.glassTintIntensity)
        store(Key.glassRefraction, value.glassRefractionEnabled, base.glassRefractionEnabled, equal: value.glassRefractionEnabled == base.glassRefractionEnabled)
    }
}

// MARK: - Çalışma zamanı

/// Güncel tercihlerin süreç genelindeki kopyası. Hareket, şekil ve yoğunluk jetonları (ana iş parçacığı
/// dışından da okunabilir) buradan okur; ayar penceresi `update` ile yazar, içe aktarma `reload` çağırır.
enum IslandCustomizationRuntime {
    static let didChange = Notification.Name("com.macmaxxing.island.customization.didChange")
    private static let storage = LockedValue(IslandCustomization.default)

    static var current: IslandCustomization { storage.value }

    /// Testlerde ve ilk yüklemede kullanılır; bildirim göndermez.
    static func install(_ value: IslandCustomization) { storage.value = value.clamped() }

    @MainActor
    static func reload(from defaults: UserDefaults = .standard) {
        let loaded = IslandCustomization.load(from: defaults)
        guard loaded != current else { return }
        storage.value = loaded
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    @MainActor
    static func update(defaults: UserDefaults = .standard, _ edit: (inout IslandCustomization) -> Void) {
        var value = current
        edit(&value)
        value = value.clamped()
        value.save(to: defaults)
        guard value != current else { return }
        storage.value = value
        NotificationCenter.default.post(name: didChange, object: nil)
    }
}

/// SwiftUI görünümlerinin tercihleri gözlemlemesi için tek kaynak.
@MainActor
final class IslandCustomizationModel: ObservableObject {
    static let shared = IslandCustomizationModel()

    @Published private(set) var value = IslandCustomizationRuntime.current
    private var tokens: [NSObjectProtocol] = []

    private init() {
        let center = NotificationCenter.default
        tokens.append(center.addObserver(forName: IslandCustomizationRuntime.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.value = IslandCustomizationRuntime.current }
        })
        // Ayar yedeği içe aktarılınca anahtarlar doğrudan diske yazılır; yeniden oku.
        tokens.append(center.addObserver(forName: .macMaxxingSettingsDidImport, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                IslandCustomizationRuntime.reload()
                self?.value = IslandCustomizationRuntime.current
            }
        })
    }
}
