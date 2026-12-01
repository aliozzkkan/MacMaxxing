import Foundation
import MacMaxxingCore

/// One serial worker owns both history sections. UI edits are commands, rather
/// than replacements of a possibly incomplete startup snapshot.
final class HistoryPersistenceCoordinator: @unchecked Sendable {
    enum Mutation: Sendable {
        case recordClipboard(PersistedClipboardEntry, capacity: Int, pins: Set<String>)
        case recordDelayedClipboard(PersistedClipboardEntry, capacity: Int, pins: Set<String>)
        case deleteClipboard(ids: Set<String>, keys: Set<String>)
        case clearClipboard
        case clipboardPolicy(retentionHours: Int, pins: Set<String>, now: Date)
        case mergeScreenshots(ScreenshotHistorySnapshot)
        case deleteScreenshot(String)
    }

    struct PreparedMutation: Sendable {
        fileprivate let mutation: Mutation
        fileprivate let bytes: Int
        fileprivate let controlBytes: Int
        fileprivate let owner: ObjectIdentifier
        fileprivate init(mutation: Mutation, bytes: Int, controlBytes: Int, owner: ObjectIdentifier) {
            self.mutation = mutation; self.bytes = bytes; self.controlBytes = controlBytes; self.owner = owner
        }
    }

    struct Update: Sendable {
        let data: PersistedHistoryData
        let revision: UInt64
        let isLoaded: Bool
        let isSaved: Bool
        let migratedClipboardKeys: [String: Set<String>]
        let rejectedClipboard: [ClipboardRejection]
        let clipboardEntryCosts: [String: Int]
    }

    struct ClipboardRejection: Sendable {
        let revision: UInt64
        let id: String
    }

    private let queue = DispatchQueue(label: "MacMaxxing.history", qos: .utility)
    private let submissionLock = NSLock()
    private var submittedRevision: UInt64 = 0
    let maximumEncodedBytes: Int
    private let maximumPendingClipboardBytes: Int
    private let maximumPendingClipboardCount: Int
    private let maximumPendingCommandCount: Int
    private let maximumPendingControlBytes: Int
    // Protected by submissionLock. Payloads are held here, never captured in
    // unbounded dispatch closures while startup or a disk write is blocked.
    private var pending: [(UInt64, Mutation, Int, Int)] = []
    private var pendingClipboardBytes = 0
    private var pendingClipboardCount = 0
    private var pendingControlBytes = 0
    private var screenshotDeletionReservations: [UUID: (path: String, bytes: Int)] = [:]
    private var reservedControlBytes = 0
    private var wakeQueued = false
    private var knownScreenshots: [ScreenshotHistoryItem] = []
    private let read: @Sendable () -> HistoryPersistenceStore.LoadResult
    private let write: @Sendable (PersistedHistoryData) -> Bool
    private let availability: @Sendable (String) -> HistoryFileAvailability
    private let retryDelay: TimeInterval
    private let saveDelay: TimeInterval
    /// Called when `submit` cannot admit a mutation, so dropped history changes leave a trace.
    private let submissionFailureHandler: @Sendable (Mutation, Error) -> Void

    // These values are accessed only on queue.
    private var data = PersistedHistoryData.empty
    private var loaded = false
    private var dirty = false
    private var processedRevision: UInt64 = 0
    private var rejectedClipboard: [ClipboardRejection] = []
    private var clipboardEntryCosts: [String: Int] = [:]
    // An old image identity may be shorter than SHA-256. At the file's exact
    // byte limit, keep its on-disk spelling while using the canonical key in
    // memory. A later replacement is admitted with its own full encoded cost.
    private var preservedStorageKeys: [String: String] = [:]
    private var observers: [@Sendable (Update) -> Void] = []
    private var migrations: [String: Set<String>] = [:]
    private var scheduled: DispatchWorkItem?
    private var failures = 0

    convenience init(store: HistoryPersistenceStore) {
        self.init(read: { store.loadResult() }, write: { store.save($0) }, maximumEncodedBytes: store.maximumEncodedBytes)
    }

    init(
        read: @escaping @Sendable () -> HistoryPersistenceStore.LoadResult,
        write: @escaping @Sendable (PersistedHistoryData) -> Bool,
        availability: @escaping @Sendable (String) -> HistoryFileAvailability = { ScreenshotHistoryReader.availability(of: $0) },
        retryDelay: TimeInterval = 1,
        saveDelay: TimeInterval = 0.1,
        maximumEncodedBytes: Int = HistoryPersistenceStore.maximumFileBytes,
        maximumPendingClipboardBytes: Int = HistoryPersistenceStore.maximumFileBytes,
        maximumPendingClipboardCount: Int = 100,
        maximumPendingCommandCount: Int = 1_024,
        maximumPendingControlBytes: Int = HistoryPersistenceStore.maximumFileBytes,
        submissionFailureHandler: @escaping @Sendable (Mutation, Error) -> Void = { mutation, error in
            // Only the case name is logged; payloads may contain clipboard content.
            let kind = String(describing: mutation).prefix { $0 != "(" }
            NSLog("MacMaxxing: geçmiş değişikliği reddedildi (%@): %@", String(kind), String(describing: error))
        }
    ) {
        self.submissionFailureHandler = submissionFailureHandler
        self.read = read
        self.write = write
        self.availability = availability
        self.retryDelay = retryDelay
        self.saveDelay = saveDelay
        self.maximumEncodedBytes = min(HistoryPersistenceStore.maximumFileBytes, max(0, maximumEncodedBytes))
        self.maximumPendingClipboardBytes = min(HistoryPersistenceStore.maximumFileBytes, max(0, maximumPendingClipboardBytes))
        self.maximumPendingClipboardCount = min(100, max(0, maximumPendingClipboardCount))
        self.maximumPendingCommandCount = min(1_024, max(1, maximumPendingCommandCount))
        self.maximumPendingControlBytes = min(HistoryPersistenceStore.maximumFileBytes, max(0, maximumPendingControlBytes))
    }

    func observe(_ observer: @escaping @Sendable (Update) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            observers.append(observer)
            processPending()
            publish()
            if !loaded { scheduleRetry() }
            else if dirty { scheduleSave() }
        }
    }

    @discardableResult
    func submit(_ mutation: Mutation) -> UInt64? {
        do { return try trySubmit(mutation) }
        catch { submissionFailureHandler(mutation, error); return nil }
    }

    /// Queue admission is provisional until the old history is readable. If
    /// restored pins leave no room, Update reports the rejected identity.
    @discardableResult
    func trySubmit(_ mutation: Mutation) throws -> UInt64 {
        try trySubmit(prepareMutation(mutation))
    }

    /// Large immutable content can be measured on its capture worker. The
    /// closed result belongs to this coordinator; admission itself stays atomic.
    func prepareMutation(_ mutation: Mutation) throws -> PreparedMutation {
        let bytes: Int
        switch mutation {
        case .recordClipboard(let entry, _, _), .recordDelayedClipboard(let entry, _, _):
            do {
                bytes = try HistoryEncodingBudget.encodedSize(
                    of: .init(clipboardEntries: [entry], screenshots: []), maximumBytes: maximumEncodedBytes)
            } catch { throw HistoryAdmissionFailure.historyLimit }
        default: bytes = 0
        }
        let controlBytes = try controlSize(of: mutation)
        return .init(mutation: mutation, bytes: bytes, controlBytes: controlBytes, owner: ObjectIdentifier(self))
    }

    @discardableResult
    func trySubmit(_ prepared: PreparedMutation) throws -> UInt64 {
        guard prepared.owner == ObjectIdentifier(self) else { throw HistoryAdmissionFailure.pendingOperations }
        let mutation = prepared.mutation, bytes = prepared.bytes, controlBytes = prepared.controlBytes
        submissionLock.lock()
        defer { submissionLock.unlock() }
        // A clear replaces earlier clipboard intentions only after its own
        // admission succeeds. Screenshot commands retain their original order.
        let isClear: Bool
        if case .clearClipboard = mutation { isClear = true } else { isClear = false }
        let isNoOp: Bool
        if case .clipboardPolicy(let hours, _, _) = mutation, hours <= 0 { isNoOp = true }
        else { isNoOp = false }
        let remaining = isClear ? pending.filter { _, command, _, _ in
            switch command {
            case .mergeScreenshots, .deleteScreenshot: true
            default: false
            }
        } : []
        let remainingCount = isClear ? remaining.count : pending.count
        let remainingControlBytes = isClear ? remaining.reduce(0) { $0 + $1.3 } : pendingControlBytes
        if !isNoOp {
            guard remainingCount + screenshotDeletionReservations.count < maximumPendingCommandCount,
                  controlBytes <= maximumPendingControlBytes - remainingControlBytes - reservedControlBytes else {
                throw HistoryAdmissionFailure.pendingOperations
            }
        }
        if bytes > 0 {
            guard pendingClipboardCount < maximumPendingClipboardCount,
                  bytes <= maximumPendingClipboardBytes - pendingClipboardBytes else {
                throw HistoryAdmissionFailure.pendingLimit
            }
        }
        if isClear {
            pending = remaining
            pendingClipboardBytes = 0
            pendingClipboardCount = 0
            pendingControlBytes = remainingControlBytes
        }
        return enqueueLocked(mutation, bytes: bytes, controlBytes: controlBytes)
    }

    /// Reserve before the filesystem operation: a full queue must never lose a
    /// successful deletion just because the folder becomes unavailable later.
    func reserveScreenshotDeletion(path: String) throws -> UUID {
        let bytes = try controlSize(of: .deleteScreenshot(path))
        return try submissionLock.withLock {
            guard pending.count + screenshotDeletionReservations.count < maximumPendingCommandCount,
                  bytes <= maximumPendingControlBytes - pendingControlBytes - reservedControlBytes else {
                throw HistoryAdmissionFailure.pendingOperations
            }
            let ticket = UUID()
            screenshotDeletionReservations[ticket] = (path, bytes)
            reservedControlBytes += bytes
            return ticket
        }
    }

    func cancelScreenshotDeletion(_ ticket: UUID) {
        submissionLock.withLock {
            if let value = screenshotDeletionReservations.removeValue(forKey: ticket) { reservedControlBytes -= value.bytes }
        }
    }

    func commitScreenshotDeletion(_ ticket: UUID) -> UInt64? {
        submissionLock.withLock {
            guard let value = screenshotDeletionReservations.removeValue(forKey: ticket) else { return nil }
            reservedControlBytes -= value.bytes
            return enqueueLocked(.deleteScreenshot(value.path), bytes: 0, controlBytes: value.bytes)
        }
    }

    private func enqueueLocked(_ mutation: Mutation, bytes: Int, controlBytes: Int) -> UInt64 {
        submittedRevision &+= 1
        let revision = submittedRevision
        if case .clipboardPolicy(let hours, _, _) = mutation, hours <= 0 {
            // This policy has no disk effect. Pin order is a UI preference and
            // each record carries the pins used by the capacity policy.
        } else {
            pending.append((revision, mutation, bytes, controlBytes))
            pendingControlBytes += controlBytes
            if bytes > 0 { pendingClipboardBytes += bytes; pendingClipboardCount += 1 }
        }
        if !wakeQueued {
            wakeQueued = true
            queue.async { [weak self] in
                guard let self else { return }
                submissionLock.withLock { wakeQueued = false }
                processPending()
                publish()
                if !loaded { scheduleRetry() }
                else if dirty { scheduleSave() }
            }
        }
        return revision
    }

    var screenshotBudgetSnapshot: [ScreenshotHistoryItem] {
        submissionLock.withLock { knownScreenshots }
    }

    var pendingClipboardBudget: (count: Int, bytes: Int) {
        submissionLock.withLock { (pendingClipboardCount, pendingClipboardBytes) }
    }

    var pendingCommandBudget: (count: Int, controlBytes: Int) {
        submissionLock.withLock { (pending.count + screenshotDeletionReservations.count, pendingControlBytes + reservedControlBytes) }
    }

    private func controlSize(of mutation: Mutation) throws -> Int {
        var total = 64
        func reserve(_ bytes: Int) throws {
            let (next, overflow) = total.addingReportingOverflow(bytes)
            guard !overflow, next <= maximumPendingControlBytes else { throw HistoryAdmissionFailure.pendingOperations }
            total = next
        }
        func add(_ value: String) throws { try reserve(value.utf8.count) }
        switch mutation {
        case .recordClipboard(_, _, let pins), .recordDelayedClipboard(_, _, let pins):
            for pin in pins { try add(pin) }
        case .deleteClipboard(let ids, let keys):
            for value in ids { try add(value) }
            for value in keys { try add(value) }
        case .clipboardPolicy(let hours, let pins, _):
            if hours <= 0 { return 0 }
            for pin in pins { try add(pin) }
        case .mergeScreenshots(let snapshot):
            for item in snapshot.items {
                try add(item.id); try add(item.path); try add(item.name)
                try reserve(64)
            }
            if case .unavailable(let path, _) = snapshot.scanStatus { try add(path) }
        case .deleteScreenshot(let path): try add(path)
        case .clearClipboard: break
        }
        return total
    }

    /// A failed flush keeps the commands/snapshot queued for automatic retry.
    /// Awaiting this never blocks the main actor with disk IO.
    func flush() async -> Update {
        await withCheckedContinuation { reply in
            submissionLock.lock()
            queue.async { [self] in
                scheduled?.cancel()
                scheduled = nil
                processPending()
                persist()
                publish()
                reply.resume(returning: update)
            }
            submissionLock.unlock()
        }
    }

    func isCurrent(_ revision: UInt64) -> Bool {
        submissionLock.withLock {
            submittedRevision == revision && screenshotDeletionReservations.isEmpty
        }
    }

    /// Drain edits submitted during an awaited write, but return failures to the
    /// caller instead of spinning while a startup file remains inaccessible.
    func flushLatest() async -> Update {
        while true {
            let result = await flush()
            if !result.isSaved || isCurrent(result.revision) { return result }
        }
    }

    private var update: Update {
        // isSaved describes this revision. Edits admitted during a slow write
        // have a newer revision; flushLatest drains them using isCurrent.
        let visibleData = PersistedHistoryData(clipboardEntries: data.clipboardEntries.map {
            .init(item: $0.displayItem, payload: $0.payload)
        }, screenshots: data.screenshots)
        let hasPendingDeletion = submissionLock.withLock { !screenshotDeletionReservations.isEmpty }
        return Update(data: visibleData, revision: processedRevision, isLoaded: loaded,
               isSaved: loaded && !dirty && !hasPendingDeletion, migratedClipboardKeys: migrations, rejectedClipboard: rejectedClipboard,
               clipboardEntryCosts: clipboardEntryCosts)
    }

    private func publish() { let value = update; for observer in observers { observer(value) } }

    private func processPending() {
        if !loaded {
            let result = read()
            guard result.isAvailable else { return }
            data = result.data
            let original = data
            let restored = data.clipboardEntries.map { entry -> PersistedClipboardEntry in
                let item = entry.normalizedStorageItem
                if entry.item.deduplicationKey != item.deduplicationKey {
                    migrations[entry.item.deduplicationKey, default: []].insert(item.deduplicationKey)
                    preservedStorageKeys[item.id] = entry.item.deduplicationKey
                }
                return PersistedClipboardEntry(item: item, payload: entry.payload)
            }
            let state = ClipboardHistoryState(items: restored.map(\.item))
            let byID = Dictionary(restored.map { ($0.item.id, $0) }, uniquingKeysWith: {
                $1.item.copiedAt > $0.item.copiedAt ? $1 : $0
            })
            data.clipboardEntries = state.items.compactMap { byID[$0.id] }
            var screenshots = ScreenshotHistoryState(items: data.screenshots)
            screenshots.removeMissingFiles(availability: availability)
            data.screenshots = screenshots.snapshot().items
            if (try? HistoryEncodingBudget.encodedSize(of: data, maximumBytes: maximumEncodedBytes)) != nil {
                preservedStorageKeys.removeAll()
            }
            dirty = storageData != original
            for entry in data.clipboardEntries {
                clipboardEntryCosts[entry.item.id] = try? HistoryEncodingBudget.entryEncodedSize(storageEntry(entry))
            }
            loaded = true
            failures = 0
        }
        let (batch, revision) = submissionLock.withLock {
            let batch = pending
            pending.removeAll(keepingCapacity: true)
            pendingClipboardBytes = 0
            pendingClipboardCount = 0
            pendingControlBytes = 0
            return (batch, submittedRevision)
        }
        if !batch.isEmpty { rejectedClipboard.removeAll(keepingCapacity: true) }
        for (revision, mutation, _, _) in batch {
            let original = data
            apply(mutation, revision: revision)
            dirty = dirty || data != original
        }
        processedRevision = revision
        let ids = Set(data.clipboardEntries.map(\.item.id))
        preservedStorageKeys = preservedStorageKeys.filter { ids.contains($0.key) }
        clipboardEntryCosts = clipboardEntryCosts.filter { ids.contains($0.key) }
        for entry in data.clipboardEntries where clipboardEntryCosts[entry.item.id] == nil {
            clipboardEntryCosts[entry.item.id] = try? HistoryEncodingBudget.entryEncodedSize(storageEntry(entry))
        }
        submissionLock.withLock { knownScreenshots = data.screenshots }
    }

    private func migrated(_ keys: Set<String>) -> Set<String> {
        Set(keys.flatMap { migrations[$0] ?? [$0] })
    }

    private func apply(_ mutation: Mutation, revision: UInt64) {
        switch mutation {
        case .recordClipboard(let entry, let capacity, let pins):
            recordClipboard(entry, capacity: capacity, pins: pins, orderedByCopyTime: false, revision: revision)
        case .recordDelayedClipboard(let entry, let capacity, let pins):
            recordClipboard(entry, capacity: capacity, pins: pins, orderedByCopyTime: true, revision: revision)
        case .deleteClipboard(let ids, let keys):
            let keys = migrated(keys)
            data.clipboardEntries.removeAll { ids.contains($0.item.id) || keys.contains($0.item.deduplicationKey) }
        case .clearClipboard:
            data.clipboardEntries.removeAll()
        case .clipboardPolicy(let hours, let pins, let now):
            guard hours > 0 else { return }
            let pins = migrated(pins)
            let cutoff = now.addingTimeInterval(-Double(hours) * 3_600)
            data.clipboardEntries.removeAll { $0.item.copiedAt < cutoff && !pins.contains($0.item.deduplicationKey) }
        case .mergeScreenshots(let snapshot):
            var state = ScreenshotHistoryState(items: data.screenshots)
            state.merge(snapshot)
            state.removeMissingFiles(availability: availability)
            // The clipboard already occupies part of this shared file. Drop
            // only old screenshot metadata; original image files stay intact.
            var items = state.snapshot().items
            while !items.isEmpty, (try? HistoryAdmissionPolicy.encodedSize(
                of: .init(clipboardEntries: data.clipboardEntries, screenshots: items),
                knownCosts: clipboardEntryCosts,
                maximumBytes: maximumEncodedBytes)) == nil {
                items.removeLast()
            }
            data.screenshots = items
        case .deleteScreenshot(let path):
            data.screenshots.removeAll { $0.path == path }
        }
    }

    private func recordClipboard(_ entry: PersistedClipboardEntry, capacity: Int, pins: Set<String>, orderedByCopyTime: Bool, revision: UInt64) {
        if orderedByCopyTime, data.clipboardEntries.contains(where: {
            $0.item.deduplicationKey == entry.item.deduplicationKey && $0.item.copiedAt > entry.item.copiedAt
        }) { return }
        // Preserve the UI identity so a delete queued before startup still wins.
        let retained = data.clipboardEntries.filter {
            $0.item.id != entry.item.id && $0.item.deduplicationKey != entry.item.deduplicationKey
        }
        var state = ClipboardHistoryState(items: retained.map(\.item))
        _ = state.record(kind: entry.item.kind, title: entry.item.title, detail: entry.item.detail,
                         searchText: entry.item.searchText, deduplicationKey: entry.item.deduplicationKey,
                         copiedAt: entry.item.copiedAt, capacity: capacity,
                         preservingKeys: migrated(pins), orderedByCopyTime: orderedByCopyTime, idProvider: { entry.item.id })
        var byID = Dictionary(retained.map { ($0.item.id, $0) }, uniquingKeysWith: { _, new in new })
        byID[entry.item.id] = entry
        let candidate = state.items.compactMap { byID[$0.id] }
        guard candidate.contains(where: { $0.item.id == entry.item.id }) else { return }
        do {
            var costs = clipboardEntryCosts
            costs[entry.item.id] = try HistoryEncodingBudget.entryEncodedSize(entry)
            data.clipboardEntries = try HistoryAdmissionPolicy.fittingClipboard(
                candidate, screenshots: data.screenshots, incoming: entry, pins: migrated(pins),
                orderedByCopyTime: orderedByCopyTime, maximumBytes: maximumEncodedBytes, knownCosts: costs)
            preservedStorageKeys.removeValue(forKey: entry.item.id)
            clipboardEntryCosts = costs
        } catch {
            rejectedClipboard.append(.init(revision: revision, id: entry.item.id))
        }
    }

    private func scheduleSave() {
        guard scheduled == nil else { return }
        schedule(after: saveDelay)
    }

    private func scheduleRetry() {
        guard scheduled == nil else { return }
        let delay = min(30, retryDelay * pow(2, Double(min(failures, 5))))
        failures += 1
        schedule(after: delay)
    }

    private func schedule(after delay: TimeInterval) {
        let job = DispatchWorkItem { [weak self] in
            guard let self else { return }
            scheduled = nil
            processPending()
            persist()
            publish()
        }
        scheduled = job
        queue.asyncAfter(deadline: .now() + delay, execute: job)
    }

    private func persist() {
        guard loaded else { scheduleRetry(); return }
        guard dirty else { return }
        if write(storageData) { dirty = false; failures = 0 }
        else { scheduleRetry() }
    }

    private var storageData: PersistedHistoryData {
        PersistedHistoryData(clipboardEntries: data.clipboardEntries.map(storageEntry), screenshots: data.screenshots)
    }

    private func storageEntry(_ entry: PersistedClipboardEntry) -> PersistedClipboardEntry {
        guard let key = preservedStorageKeys[entry.item.id] else { return entry }
        let item = entry.item
        return .init(item: .init(id: item.id, kind: item.kind, title: item.title, detail: item.detail,
                                searchText: item.searchText, copiedAt: item.copiedAt, deduplicationKey: key), payload: entry.payload)
    }
}
