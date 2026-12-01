import Combine
import Foundation

@MainActor
final class FeatureCenter: ObservableObject {
    static let shared = FeatureCenter(features: FeatureRegistry.makeAll(), defaults: .standard)

    let features: [any AppFeature]
    private let defaults: UserDefaults
    private var context: FeatureContext?
    private var running: Set<String> = []

    init(features: [any AppFeature], defaults: UserDefaults) {
        self.features = features
        self.defaults = defaults
    }

    private func enabledKey(_ id: String) -> String { "feature.\(id).enabled" }

    func isEnabled(_ id: String) -> Bool {
        if defaults.object(forKey: enabledKey(id)) != nil { return defaults.bool(forKey: enabledKey(id)) }
        return features.first { $0.id == id }?.defaultEnabled ?? false
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        guard let feature = features.first(where: { $0.id == id }) else { return }
        defaults.set(enabled, forKey: enabledKey(id))
        if context != nil { reconcile(feature) }
        objectWillChange.send()
    }

    /// Starts every enabled feature once.
    func start(context: FeatureContext) {
        self.context = context
        for feature in features { reconcile(feature) }
        objectWillChange.send()
    }

    func stopAll() {
        for feature in features where running.contains(feature.id) { feature.stop() }
        running.removeAll()
        context = nil
    }

    func paletteCommands() -> [PaletteCommand] {
        features.filter { isEnabled($0.id) }.flatMap { $0.paletteCommands() }
    }

    var paletteProviders: [any PaletteQueryProvider] {
        features.filter { isEnabled($0.id) }.compactMap(\.paletteProvider)
    }

    private func reconcile(_ feature: any AppFeature) {
        guard let context else { return }
        let shouldRun = isEnabled(feature.id)
        let isRunning = running.contains(feature.id)
        if shouldRun, !isRunning {
            running.insert(feature.id)
            feature.start(context: context)
        } else if !shouldRun, isRunning {
            running.remove(feature.id)
            feature.stop()
        }
    }
}
