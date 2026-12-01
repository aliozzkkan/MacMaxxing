import Foundation

/// Per-feature settings storage; keys are namespaced as `feature.<id>.<key>`.
struct FeatureDefaults {
    let featureID: String
    let defaults: UserDefaults

    init(featureID: String, defaults: UserDefaults = .standard) {
        self.featureID = featureID
        self.defaults = defaults
    }

    func storageKey(_ key: String) -> String { "feature.\(featureID).\(key)" }

    func contains(_ key: String) -> Bool { defaults.object(forKey: storageKey(key)) != nil }

    func bool(_ key: String, default fallback: Bool = false) -> Bool {
        contains(key) ? defaults.bool(forKey: storageKey(key)) : fallback
    }

    func set(_ value: Bool, for key: String) { defaults.set(value, forKey: storageKey(key)) }

    func string(_ key: String, default fallback: String? = nil) -> String? {
        defaults.string(forKey: storageKey(key)) ?? fallback
    }

    func set(_ value: String?, for key: String) {
        if let value { defaults.set(value, forKey: storageKey(key)) } else { remove(key) }
    }

    func double(_ key: String, default fallback: Double = 0) -> Double {
        contains(key) ? defaults.double(forKey: storageKey(key)) : fallback
    }

    func set(_ value: Double, for key: String) { defaults.set(value, forKey: storageKey(key)) }

    func integer(_ key: String, default fallback: Int = 0) -> Int {
        contains(key) ? defaults.integer(forKey: storageKey(key)) : fallback
    }

    func set(_ value: Int, for key: String) { defaults.set(value, forKey: storageKey(key)) }

    func value<T: Decodable>(_ key: String, as type: T.Type = T.self) -> T? {
        guard let data = defaults.data(forKey: storageKey(key)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    func setValue<T: Encodable>(_ value: T?, for key: String) {
        guard let value, let data = try? JSONEncoder().encode(value) else { remove(key); return }
        defaults.set(data, forKey: storageKey(key))
    }

    func remove(_ key: String) { defaults.removeObject(forKey: storageKey(key)) }
}
