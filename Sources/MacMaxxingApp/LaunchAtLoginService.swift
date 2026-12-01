import Foundation
import ServiceManagement

/// ServiceManagement can synchronously wait for smd over XPC for seconds.
/// Never call it from a view getter or the main queue. The serial worker also
/// preserves the order of rapid on/off requests.
@MainActor
final class LaunchAtLoginService {
    private(set) var isEnabled: Bool
    var onStatusChanged: ((Bool) -> Void)?
    var onError: ((Error) -> Void)?

    private let worker = DispatchQueue(label: "MacMaxxing.launch-at-login", qos: .utility)
    private let read: @Sendable () -> Bool
    private let write: @Sendable (Bool) throws -> Void
    private var generation = 0
    private var isRefreshing = false
    private var isWriting = false
    private var lastRefresh: Date?

    /// `.requiresApproval` means registered but waiting for the user in System Settings: the choice stands.
    nonisolated static func preferenceEnabled(for status: SMAppService.Status) -> Bool {
        status == .enabled || status == .requiresApproval
    }

    init(
        initialValue: Bool,
        read: @escaping @Sendable () -> Bool = { LaunchAtLoginService.preferenceEnabled(for: SMAppService.mainApp.status) },
        write: @escaping @Sendable (Bool) throws -> Void = { enabled in
            let service = SMAppService.mainApp
            if enabled {
                if !LaunchAtLoginService.preferenceEnabled(for: service.status) { try service.register() }
            } else if LaunchAtLoginService.preferenceEnabled(for: service.status) {
                try service.unregister()
            }
        }
    ) {
        isEnabled = initialValue
        self.read = read
        self.write = write
    }

    func refresh(force: Bool = false) {
        guard !isRefreshing, !isWriting,
              force || lastRefresh.map({ Date().timeIntervalSince($0) >= 5 }) != false else { return }
        isRefreshing = true
        let request = generation
        let read = read
        worker.async { [weak self] in
            let enabled = read()
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRefreshing = false
                guard self.generation == request else { return }
                self.lastRefresh = Date()
                self.isEnabled = enabled
                self.onStatusChanged?(enabled)
            }
        }
    }

    func setEnabled(_ enabled: Bool, force: Bool = false) {
        guard force || enabled != isEnabled else { return }
        generation += 1
        let request = generation
        isEnabled = enabled
        isWriting = true
        let read = read
        let write = write
        worker.async { [weak self] in
            var failure: Error?
            do { try write(enabled) } catch { failure = error }
            let confirmed = read()
            let error = failure
            Task { @MainActor [weak self] in
                guard let self, self.generation == request else { return }
                self.isWriting = false
                self.lastRefresh = Date()
                self.isEnabled = confirmed
                self.onStatusChanged?(confirmed)
                if let error { self.onError?(error) }
            }
        }
    }
}
