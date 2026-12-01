import Foundation

/// Uygulama başına ses kazancı için saf mantık: sınırlar, 100 % kilidi ve örnek ölçekleme.
enum MixerGain {
    /// En yüksek kazanç (200 %).
    static let maximum: Double = 2
    /// 100 % çevresinde kaydırıcının yapışacağı aralık.
    static let detentRange: Double = 0.03

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(maximum, max(0, value))
    }

    /// 100 % yakınındaki değerleri tam 100 %'e yapıştırır.
    static func snap(_ value: Double) -> Double {
        let clamped = clamp(value)
        return abs(clamped - 1) <= detentRange ? 1 : clamped
    }

    static func isBoosted(_ value: Double) -> Bool { value > 1.0001 }

    /// Tek bir float örneği ölçekler; yükseltmede ±1.0'a kırpar.
    @inline(__always)
    static func scaled(_ sample: Float, gain: Float) -> Float {
        let value = sample * gain
        return gain > 1 ? min(1, max(-1, value)) : value
    }

    static func apply(to samples: UnsafeMutablePointer<Float>, count: Int, gain: Float) {
        for index in 0..<max(0, count) { samples[index] = scaled(samples[index], gain: gain) }
    }
}

/// Uygulama başına hatırlanan ses seviyeleri (`bundleID -> kazanç`).
struct AppAudioLevelStore {
    static let key = "levels"
    private let defaults: FeatureDefaults

    init(defaults: FeatureDefaults = FeatureDefaults(featureID: "app-audio")) {
        self.defaults = defaults
    }

    var levels: [String: Double] { defaults.value(Self.key, as: [String: Double].self) ?? [:] }

    /// Bilinmeyen uygulama için 1.0.
    func level(for bundleID: String) -> Double {
        guard let stored = levels[bundleID] else { return 1 }
        return MixerGain.clamp(stored)
    }

    func save(_ level: Double, for bundleID: String) {
        var current = levels
        let clamped = MixerGain.clamp(level)
        if clamped == 1 { current.removeValue(forKey: bundleID) } else { current[bundleID] = clamped }
        defaults.setValue(current.isEmpty ? nil : current, for: Self.key)
    }

    func resetAll() { defaults.remove(Self.key) }
}
