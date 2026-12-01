import Foundation
import MacMaxxingCore

/// Service settings a capability keeps beyond any widget instance (plan decision 8), stored as
/// JSON under `capability.<name>.config`. The migration fills one once from old preferences;
/// from then on the capability owns it.
final class CapabilityConfigStore: @unchecked Sendable {
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func config(for capability: String) -> JSONValue? {
        defaults.data(forKey: Self.key(for: capability)).flatMap { try? JSONDecoder().decode(JSONValue.self, from: $0) }
    }

    func setConfig(_ value: JSONValue, for capability: String) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        defaults.set(data, forKey: Self.key(for: capability))
    }

    static func key(for capability: String) -> String {
        "capability.\(capability).config"
    }
}
