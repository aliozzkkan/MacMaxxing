import Foundation

/// Refresh cadence (plan decision 8): the index 10 s after start and then every 6 hours, the revocation list
/// 10 s after start and then every hour; on app activation each list refreshes when its last check is over an hour old.
@MainActor
final class WidgetCatalogScheduler {
    static let firstCheckDelay: TimeInterval = 10
    static let indexInterval: TimeInterval = 6 * 60 * 60
    static let revocationInterval: TimeInterval = 60 * 60
    static let activationThreshold: TimeInterval = 60 * 60

    private let client: any WidgetCatalogRefreshing
    private let clock: @Sendable () -> Date
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private var indexTask: Task<Void, Never>?
    private var revocationTask: Task<Void, Never>?
    private var lastIndexCheck: Date?
    private var lastRevocationCheck: Date?
    private(set) var activationTask: Task<Void, Never>?

    init(
        client: any WidgetCatalogRefreshing,
        clock: @escaping @Sendable () -> Date = Date.init,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }
    ) {
        self.client = client
        self.clock = clock
        self.sleep = sleep
    }

    func start() {
        guard indexTask == nil else { return }
        indexTask = Task { [weak self] in
            guard let self else { return }
            await self.runLoop(interval: Self.indexInterval, refresh: { await self.checkIndex() })
        }
        revocationTask = Task { [weak self] in
            guard let self else { return }
            await self.runLoop(interval: Self.revocationInterval, refresh: { await self.checkRevocations() })
        }
    }

    func stop() {
        indexTask?.cancel()
        revocationTask?.cancel()
        activationTask?.cancel()
        indexTask = nil
        revocationTask = nil
        activationTask = nil
    }

    func applicationDidBecomeActive() {
        // Until the first scheduled check has run there is nothing to compare against.
        guard indexTask != nil else { return }
        let current = clock()
        let indexDue = lastIndexCheck.map { current.timeIntervalSince($0) > Self.activationThreshold } ?? false
        let revocationsDue = lastRevocationCheck.map { current.timeIntervalSince($0) > Self.activationThreshold } ?? false
        guard indexDue || revocationsDue else { return }
        activationTask = Task { [weak self] in
            guard let self else { return }
            if indexDue { await self.checkIndex() }
            if revocationsDue { await self.checkRevocations() }
        }
    }

    private func runLoop(interval: TimeInterval, refresh: @MainActor () async -> Void) async {
        do {
            try await sleep(Self.firstCheckDelay)
            while !Task.isCancelled {
                await refresh()
                try await sleep(interval)
            }
        } catch {
            return
        }
    }

    private func checkIndex() async {
        lastIndexCheck = clock()
        _ = await client.refreshIndex()
    }

    private func checkRevocations() async {
        lastRevocationCheck = clock()
        _ = await client.refreshRevocations()
    }
}
