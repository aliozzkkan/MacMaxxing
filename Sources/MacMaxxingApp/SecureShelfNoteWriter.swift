import CryptoKit
import Foundation

/// Accepted edits are serialized and coalesced before disk work. A lock hides
/// the UI immediately; accepted notes finish only into authenticated ciphertext.
/// Failed writes retain bounded ciphertext so retry never needs a new key.
final class SecureShelfNoteWriter: @unchecked Sendable {
    struct Limits: Sendable {
        var maximumNotes = 32
        var maximumReservedBytes = 64 * 1_024 * 1_024
        var retryDelay: TimeInterval = 30
    }
    private enum Payload {
        case plaintext(SecureShelfStorage.Record, SymmetricKey)
        case sealed(SecureShelfEntry, Data)
        var entry: SecureShelfEntry { switch self { case .plaintext(let record, _): record.entry; case .sealed(let entry, _): entry } }
        var isPlaintext: Bool { if case .plaintext = self { return true }; return false }
    }
    private struct Job {
        let revision: UInt64
        let cost: Int
        var payload: Payload
        var sealFailed = false
        let completion: @Sendable (UInt64, Result<Void, Error>) -> Void
        var id: UUID { payload.entry.id }
    }
    private let storage: SecureShelfStorage
    private let limits: Limits
    private let queue = DispatchQueue(label: "MacMaxxing.secure-note-writer", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: [UUID: Job] = [:]
    private var order: [UUID] = []
    private var latest: [UUID: UInt64] = [:]
    private var active: Job?
    private var reservedBytes = 0
    private var revision: UInt64 = 0
    private var scheduled = false
    private var retryAt: TimeInterval = 0
    private var retryGeneration: UInt64 = 0
    private let beforeSeal: (@Sendable () -> Void)?
    private let sealOverride: (@Sendable (SecureShelfStorage.Record, SymmetricKey) throws -> Data)?
    private let stageOverride: (@Sendable (Data, SecureShelfEntry) throws -> SecureShelfStorage.StagedRecord)?

    init(storage: SecureShelfStorage, limits: Limits = .init(), beforeSeal: (@Sendable () -> Void)? = nil,
         seal: (@Sendable (SecureShelfStorage.Record, SymmetricKey) throws -> Data)? = nil,
         stage: (@Sendable (Data, SecureShelfEntry) throws -> SecureShelfStorage.StagedRecord)? = nil) {
        self.storage = storage
        var checked = limits
        checked.maximumNotes = max(1, limits.maximumNotes)
        checked.maximumReservedBytes = max(2_048, limits.maximumReservedBytes)
        checked.retryDelay = max(0.05, limits.retryDelay)
        self.limits = checked
        self.beforeSeal = beforeSeal
        sealOverride = seal
        stageOverride = stage
    }

    @discardableResult func submit(_ record: SecureShelfStorage.Record, key: SymmetricKey,
                                   completion: @escaping @Sendable (UInt64, Result<Void, Error>) -> Void) -> UInt64? {
        guard record.entry.kind == .note, record.content.count <= 1_024 * 1_024,
              record.content.count == record.entry.byteCount else { return nil }
        let cost = record.content.count * 2 + 2_048
        lock.lock(); defer { lock.unlock() }
        let previous = pending[record.entry.id]
        guard pending.count + (active == nil ? 0 : 1) - (previous == nil ? 0 : 1) < limits.maximumNotes,
              cost <= limits.maximumReservedBytes - reservedBytes + (previous?.cost ?? 0) else { return nil }
        revision &+= 1
        let job = Job(revision: revision, cost: cost, payload: .plaintext(record, key), completion: completion)
        reservedBytes += cost - (previous?.cost ?? 0)
        if previous == nil { order.append(record.entry.id) }
        pending[record.entry.id] = job
        latest[record.entry.id] = revision
        scheduleLocked()
        return revision
    }

    var hasPending: Bool { lock.lock(); defer { lock.unlock() }; return active != nil || !pending.isEmpty }
    var pendingUsage: (notes: Int, bytes: Int) {
        lock.lock(); defer { lock.unlock() }
        return (pending.count + (active == nil ? 0 : 1), reservedBytes)
    }
    var plaintextPendingCount: Int {
        lock.lock(); defer { lock.unlock() }
        return pending.values.filter { $0.payload.isPlaintext }.count + (active?.payload.isPlaintext == true ? 1 : 0)
    }

    func flush() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async { [self] in continuation.resume(returning: drain(forceWrites: true)) }
        }
    }

    /// Explicit note creation and existing callers keep their synchronous API.
    /// They supersede an older queued edit only after this replacement succeeds.
    func saveSynchronously(_ record: SecureShelfStorage.Record, key: SymmetricKey) throws {
        lock.lock(); defer { lock.unlock() }
        try storage.save(record, key: key)
        discardLocked(id: record.entry.id)
    }
    func remove(id: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        try storage.remove(id: id)
        discardLocked(id: id)
    }
    private func discardLocked(id: UUID) {
        if let old = pending.removeValue(forKey: id) { reservedBytes -= old.cost }
        order.removeAll { $0 == id }
        latest.removeValue(forKey: id)
    }
    private func scheduleLocked() {
        guard !scheduled else { return }
        scheduled = true
        queue.async { [self] in drain(forceWrites: false) }
    }

    @discardableResult private func drain(forceWrites: Bool) -> Bool {
        while true {
            lock.lock()
            let canWrite = forceWrites || ProcessInfo.processInfo.systemUptime >= retryAt
            let index = order.firstIndex { id in
                canWrite || (pending[id]?.payload.isPlaintext == true && pending[id]?.sealFailed == false)
            }
            guard let index else {
                scheduled = false
                let saved = pending.isEmpty
                lock.unlock()
                return saved
            }
            let id = order.remove(at: index)
            guard var job = pending.removeValue(forKey: id) else { lock.unlock(); continue }
            active = job
            lock.unlock()
            do {
                if case .plaintext(let record, let key) = job.payload {
                    beforeSeal?()
                    let encrypted = try autoreleasepool { try sealOverride?(record, key) ?? storage.seal(record, key: key) }
                    job.payload = .sealed(record.entry, encrypted)
                    lock.lock(); active = job; lock.unlock()
                }
                if !canWrite {
                    finish(job, result: nil, retain: true)
                    continue
                }
                guard case .sealed(let entry, let encrypted) = job.payload else { throw SecureShelfError.invalidData }
                let staged = try stageOverride?(encrypted, entry) ?? storage.stageSealed(encrypted, entry: entry)
                defer { storage.discard(staged) }
                lock.lock()
                let current = latest[id] == job.revision
                do { if current { try storage.commit(staged) } }
                catch { lock.unlock(); throw error }
                lock.unlock()
                finish(job, result: current ? .success(()) : nil, retain: false)
            } catch {
                if job.payload.isPlaintext { job.sealFailed = true }
                finish(job, result: .failure(error), retain: true)
                lock.lock()
                retryAt = ProcessInfo.processInfo.systemUptime + limits.retryDelay
                retryGeneration &+= 1
                let ticket = retryGeneration
                lock.unlock()
                queue.asyncAfter(deadline: .now() + limits.retryDelay) { [weak self] in self?.retry(ticket) }
                // Encrypt other accepted plaintext now, even while disk access
                // is unavailable. A forced flush returns failure without spin.
                if forceWrites { sealRemainingAfterFailure(); return false }
            }
        }
    }
    private func finish(_ job: Job, result: Result<Void, Error>?, retain: Bool) {
        lock.lock()
        let current = latest[job.id] == job.revision
        active = nil
        if retain, current {
            pending[job.id] = job
            order.append(job.id)
        } else {
            reservedBytes -= job.cost
            if current { latest.removeValue(forKey: job.id) }
        }
        lock.unlock()
        if current, let result { job.completion(job.revision, result) }
    }
    private func sealRemainingAfterFailure() {
        // drain(false) respects backoff and only processes plaintext jobs.
        _ = drain(forceWrites: false)
    }
    private func retry(_ ticket: UInt64) {
        lock.lock()
        guard ticket == retryGeneration, !scheduled, !pending.isEmpty else { lock.unlock(); return }
        scheduleLocked()
        lock.unlock()
    }
}
