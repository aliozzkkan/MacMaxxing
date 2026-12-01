import Foundation

/// Host-wide nudges to running package scripts.
extension PackageWidgetHost {
    /// Tells every running script the data it shows should be refreshed now (`widget.onVisible`),
    /// as after the panel opens. The refresh command uses it so widgets reread right after the
    /// host refreshed its own sources. Steps run in each instance's own order.
    func notifyAllInstancesVisible() {
        for (id, instance) in instances {
            guard let runtime = instance.runtime else { continue }
            enqueue(id) { await runtime.notifyVisible() }
        }
    }
}
