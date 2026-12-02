import AppKit
import Foundation

/// Ekran uykuda, sistem uykuda ya da kullanıcı oturumu etkin değilken arka plan yoklayıcılarının
/// durması için tek merkez. Yoklayıcı döngüleri `await gate.waitUntilActive()` ile bekler; uyanınca
/// aynı çağrı döner ve döngü hemen bir yenileme yapar. Zamanlayıcı tabanlı yoklayıcılar `isActive`
/// değerine bakar ya da `addObserver` ile uyanışta bildirim alır.
// @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
final class SystemActivityGate: @unchecked Sendable {
    enum Reason: Hashable, Sendable {
        case displaySleep
        case systemSleep
        case sessionInactive
    }

    static let shared = SystemActivityGate()

    private let lock = NSLock()
    private var reasons: Set<Reason> = []
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var wakeWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var wakeGeneration = 0
    private var observers: [UUID: @Sendable (Bool) -> Void] = [:]
    private var tokens: [NSObjectProtocol] = []
    private weak var notificationCenter: NotificationCenter?

    /// - Parameter notificationCenter: `nil` verilirse çalışma alanı bildirim merkezine bağlanılır.
    ///   Testlerde sahte bir merkez verilir; `observe` çağrılmadan hiçbir şey dinlenmez.
    init(notificationCenter: NotificationCenter? = nil, observesWorkspace: Bool = true) {
        guard observesWorkspace else { return }
        observe(notificationCenter ?? NSWorkspace.shared.notificationCenter)
    }

    deinit {
        let center = notificationCenter
        for token in tokens { center?.removeObserver(token) }
    }

    var isActive: Bool {
        lock.withLock { reasons.isEmpty }
    }

    func set(_ reason: Reason, inactive: Bool) {
        let transition: (changed: Bool, active: Bool, waiters: [CheckedContinuation<Void, Never>], observers: [@Sendable (Bool) -> Void]) = lock.withLock {
            let wasActive = reasons.isEmpty
            if inactive { reasons.insert(reason) } else { reasons.remove(reason) }
            let nowActive = reasons.isEmpty
            guard wasActive != nowActive else { return (false, nowActive, [], []) }
            var released: [CheckedContinuation<Void, Never>] = []
            if nowActive {
                wakeGeneration += 1
                released = Array(waiters.values) + Array(wakeWaiters.values)
                waiters.removeAll()
                wakeWaiters.removeAll()
            }
            return (true, nowActive, released, Array(observers.values))
        }
        guard transition.changed else { return }
        for waiter in transition.waiters { waiter.resume() }
        for observer in transition.observers { observer(transition.active) }
    }

    /// Etkin olana kadar bekler; zaten etkinse hemen döner. İptal edilirse de döner.
    func waitUntilActive() async {
        if isActive { return }
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow: Bool = lock.withLock {
                    if reasons.isEmpty { return true }
                    waiters[id] = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            let continuation = lock.withLock { waiters.removeValue(forKey: id) }
            continuation?.resume()
        }
    }

    /// Bir sonraki uyanışa kadar bekler; `generation` verilen değerden farklıysa (arada uyanış olduysa)
    /// hemen döner. İptal edilirse de döner.
    func waitForWake(after generation: Int) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow: Bool = lock.withLock {
                    if wakeGeneration != generation { return true }
                    wakeWaiters[id] = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            let continuation = lock.withLock { wakeWaiters.removeValue(forKey: id) }
            continuation?.resume()
        }
    }

    var currentWakeGeneration: Int { lock.withLock { wakeGeneration } }

    /// Geçişlerde (`true`: uyandı/etkin, `false`: uykuya/etkisiz) çağrılır. Dönen belirteç tutulmalı.
    @discardableResult
    func addObserver(_ handler: @escaping @Sendable (Bool) -> Void) -> Observation {
        let id = UUID()
        lock.withLock { observers[id] = handler }
        return Observation { [weak self] in
            self?.lock.withLock { _ = self?.observers.removeValue(forKey: id) }
        }
    }

    // @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
    final class Observation: @unchecked Sendable {
        private var cancelAction: (() -> Void)?
        init(cancel: @escaping () -> Void) { cancelAction = cancel }
        func cancel() { cancelAction?(); cancelAction = nil }
        deinit { cancel() }
    }

    private func observe(_ center: NotificationCenter) {
        notificationCenter = center
        let pairs: [(Notification.Name, Reason, Bool)] = [
            (NSWorkspace.screensDidSleepNotification, .displaySleep, true),
            (NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (NSWorkspace.willSleepNotification, .systemSleep, true),
            (NSWorkspace.didWakeNotification, .systemSleep, false),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive, true),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionInactive, false)
        ]
        for (name, reason, inactive) in pairs {
            let token = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.set(reason, inactive: inactive)
            }
            lock.withLock { tokens.append(token) }
        }
    }
}

extension Task where Success == Never, Failure == Never {
    /// Etkin değilken bekler, sonra `duration` kadar uyur. Uyku sırasında ekran/oturum uyanırsa
    /// süre dolmadan döner; böylece döngü uyanışta hemen bir yenileme yapar.
    static func sleepWhileActive(
        for duration: Duration,
        tolerance: Duration? = nil,
        gate: SystemActivityGate = .shared
    ) async throws {
        await gate.waitUntilActive()
        try Task<Never, Never>.checkCancellation()
        let generation = gate.currentWakeGeneration
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await Task<Never, Never>.sleep(for: duration, tolerance: tolerance) }
            group.addTask { await gate.waitForWake(after: generation) }
            _ = try await group.next()
            group.cancelAll()
        }
        try Task<Never, Never>.checkCancellation()
    }
}
