import Foundation

/// Basit "değişti" sinyali: `fire()` bekleyenleri uyandırır; `wait(after:)` verilen nesilden sonra
/// bir değişiklik olduysa hemen döner. İptal edilen beklemeler de döner.
// @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
final class ChangeSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var generation = 0
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    var currentGeneration: Int { lock.withLock { generation } }

    func fire() {
        let released: [CheckedContinuation<Void, Never>] = lock.withLock {
            generation += 1
            let all = Array(waiters.values)
            waiters.removeAll()
            return all
        }
        for waiter in released { waiter.resume() }
    }

    func wait(after generation: Int) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow: Bool = lock.withLock {
                    if self.generation != generation { return true }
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

    /// Bir sonraki sinyale, ekran uyanışına ya da süre dolana kadar bekler (hangisi önce olursa);
    /// etkin değilken (uyku) önce uyanmayı bekler.
    func sleep(
        for duration: Duration,
        tolerance: Duration? = nil,
        gate: SystemActivityGate = .shared
    ) async throws {
        await gate.waitUntilActive()
        try Task<Never, Never>.checkCancellation()
        let changeGeneration = currentGeneration
        let wakeGeneration = gate.currentWakeGeneration
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await Task<Never, Never>.sleep(for: duration, tolerance: tolerance) }
            group.addTask { await self.wait(after: changeGeneration) }
            group.addTask { await gate.waitForWake(after: wakeGeneration) }
            _ = try await group.next()
            group.cancelAll()
        }
        try Task<Never, Never>.checkCancellation()
    }
}
