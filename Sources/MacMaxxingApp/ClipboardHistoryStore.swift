import AppKit
import Combine
import CryptoKit
import Foundation
import MacMaxxingCore

@MainActor
final class ClipboardHistoryStore {
    enum Payload: Sendable {
        case text(String)
        case files([URL])
        case image(Data)
    }

    struct Capture: Sendable {
        let kind: ClipboardHistoryItemKind
        let title: String
        let detail: String?
        let searchText: String?
        let deduplicationKey: String
        let payload: Payload
    }

    private struct ImageJob {
        let id = UUID()
        let request: ClipboardImageCaptureRequest
        let copiedAt: Date
        let generation: UUID
        let sequence: UInt64
        let concealed: Bool
    }
    private enum CaptureFailure: LocalizedError {
        case pendingLimit
        var errorDescription: String? {
            L10n.tr("Bekleyen pano görselleri sınırına ulaşıldı. Önceki görseller işlendiğinde yeniden kopyalayabilirsiniz.")
        }
    }

    private let imageWorker: ClipboardImageCaptureWorker
    private let maximumQueuedImageBytes: Int
    private var imageJobs: [ImageJob] = []
    private var activeImageJob: ImageJob?
    private var imageTask: Task<Void, Never>?
    private var queuedImageBytes = 0
    private var imageGeneration = UUID()
    private var imageSequence: UInt64 = 0
    private var deletedImageKeys: [String: UInt64] = [:]
    private struct ContentJob {
        let source: ClipboardContentCaptureWorker.Source
        let bytes: Int
        let copiedAt: Date
        let generation: UUID
        let sequence: UInt64
        /// nil leaves the item's concealment as it is (promotion of an existing item).
        let concealed: Bool?
    }
    private let contentWorker: ClipboardContentCaptureWorker
    private var contentJobs: [ContentJob] = []
    private var contentTask: Task<Void, Never>?
    private var activeContentJob: ContentJob?
    private var queuedContentBytes = 0
    private var contentGeneration = UUID()
    private var contentSequence: UInt64 = 0
    private var contentStateRevision: UInt64 = 0
    private var deletedContentKeys: [String: UInt64] = [:]
    private var contentHandledOnPoll = false
    private var lastCaptureIssue: String?
    var onCaptureIssue: ((Error) -> Void)?

    private var activatedApps: Set<String> = []
    private var activationSubscription: AnyCancellable?
    private let frontmostAppID: () -> String?
    private let pasteboard: NSPasteboard
    private let persistenceCoordinator: HistoryPersistenceCoordinator
    private var state = ClipboardHistoryState()
    private var latestRequestedRevision: UInt64 = 0
    private var lastReportedRejection: UInt64 = 0
    private var lastClearRevision: UInt64 = 0
    var onChange: (() -> Void)?
    private var payloads: [String: Payload] = [:]
    private var encodedEntryCosts: [String: Int] = [:]
    private var lastChangeCount: Int
    private var lastClipboardChangeAt = Date()
    private var captureSuspendedUntil = Date.distantPast
    /// What capture does until the `clipboard.history` capability configures it.
    nonisolated static let defaultPreferences = WidgetPreferences(
        refreshIntervalSeconds: 2,
        maximumRows: 20,
        booleanOptions: [
            "captureText": true, "captureFiles": true, "captureImages": true, "ignoreConcealed": true, "showSearch": true
        ]
    )
    private var preferences = ClipboardHistoryStore.defaultPreferences
    private let pinDefaults: UserDefaults
    private var pinnedKeys: Set<String>
    /// User labels per item, keyed by the item's deduplication key (like the pins).
    private var tagsByKey: [String: [String]]
    /// Pins and tags are persisted under `ClipboardKeyHash` values, never under the raw key (which
    /// embeds copied text). Hashes whose item has not been restored from the history file yet wait
    /// here and resolve to raw keys when the history loads.
    private var unresolvedPinHashes: Set<String>
    /// Hashes of items that were captured from a concealed/transient pasteboard (possible only with
    /// "ignore concealed" off). Mirrored as raw keys in `ClipboardConcealment` for the MCP server.
    private var concealedHashes: Set<String>
    private var currentCaptureConcealed = false
    private var unresolvedTagsByHash: [String: [String]]
    /// A retention policy was held back because pins were still unresolved (it would have treated
    /// pinned items as unpinned and deleted them).
    private var policyDeferred = false

    init(
        pasteboard: NSPasteboard = .general,
        persistenceStore: HistoryPersistenceStore = HistoryPersistenceStore(),
        persistenceCoordinator: HistoryPersistenceCoordinator? = nil,
        pinDefaults: UserDefaults = AppPreferences.shared,
        imageWorker: ClipboardImageCaptureWorker = ClipboardImageCaptureWorker(),
        contentWorker: ClipboardContentCaptureWorker = ClipboardContentCaptureWorker(),
        maximumQueuedImageBytes: Int = 512 * 1_024 * 1_024,
        frontmostAppID: @escaping () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    ) {
        self.pinDefaults = pinDefaults
        self.imageWorker = imageWorker
        self.contentWorker = contentWorker
        self.maximumQueuedImageBytes = min(512 * 1_024 * 1_024, max(0, maximumQueuedImageBytes))
        let storedPins = pinDefaults.stringArray(forKey: Self.pinsDefaultsKey) ?? []
        self.pinnedKeys = Set(storedPins.filter { !ClipboardKeyHash.isHashed($0) })
        self.unresolvedPinHashes = Set(storedPins.filter { ClipboardKeyHash.isHashed($0) })
        self.concealedHashes = Set(pinDefaults.stringArray(forKey: Self.concealedDefaultsKey) ?? [])
        let storedTags = Self.loadTags(pinDefaults)
        self.tagsByKey = storedTags.raw
        self.unresolvedTagsByHash = storedTags.hashed
        self.frontmostAppID = frontmostAppID
        self.pasteboard = pasteboard
        self.persistenceCoordinator = persistenceCoordinator ?? HistoryPersistenceCoordinator(store: persistenceStore)
        self.lastChangeCount = pasteboard.changeCount
        // One-time migration of raw keys stored by older versions: rewrite them as hashes.
        if storedPins.contains(where: { !ClipboardKeyHash.isHashed($0) }) { persistPins() }
        if storedTags.needsRewrite { persistTags() }
        self.persistenceCoordinator.observe { [weak self] update in
            Task { @MainActor [weak self] in self?.accept(update) }
        }
    }

    private static let pinsDefaultsKey = "clipboardPinnedKeys.v1"
    private static let concealedDefaultsKey = "clipboardConcealedKeys.v1"

    private func persistConcealed() {
        if concealedHashes.isEmpty { pinDefaults.removeObject(forKey: Self.concealedDefaultsKey) }
        else { pinDefaults.set(concealedHashes.sorted(), forKey: Self.concealedDefaultsKey) }
    }

    /// Records whether the item stored under `key` came from a concealed/transient pasteboard.
    private func noteConcealment(_ key: String, _ concealed: Bool) {
        let hash = ClipboardKeyHash.hashed(key)
        ClipboardConcealment.shared.set(key, concealed: concealed)
        let changed = concealed ? concealedHashes.insert(hash).inserted : concealedHashes.remove(hash) != nil
        if changed { persistConcealed() }
    }

    /// Restores the concealment marks of the loaded items and forgets those of gone items.
    private func resolveConcealment(items: [ClipboardHistoryItem], migrations: [String: Set<String>]) {
        guard !concealedHashes.isEmpty || !ClipboardConcealment.shared.isEmpty else { return }
        let itemKeys = Set(items.map(\.deduplicationKey))
        var live = Set(itemKeys.filter { concealedHashes.contains(ClipboardKeyHash.hashed($0)) })
        for (old, targets) in migrations where concealedHashes.contains(ClipboardKeyHash.hashed(old)) {
            live.formUnion(targets.intersection(itemKeys))
        }
        ClipboardConcealment.shared.replace(with: live)
        let kept = Set(live.map(ClipboardKeyHash.hashed))
        if kept != concealedHashes { concealedHashes = kept; persistConcealed() }
    }

    private func persistPins() {
        let stored = Set(pinnedKeys.map(ClipboardKeyHash.hashed)).union(unresolvedPinHashes)
        pinDefaults.set(stored.sorted(), forKey: Self.pinsDefaultsKey)
    }

    private func submitRetentionPolicy() {
        guard unresolvedPinHashes.isEmpty else { policyDeferred = true; return }
        submit(.clipboardPolicy(retentionHours: preferences.integer(ProductivityPreferences.clipboardRetention, default: 0),
                                pins: pinnedKeys, now: Date()))
    }

    /// Turns stored pin/tag hashes back into raw keys using the restored items (and the old-to-new
    /// key migrations of re-keyed images). Hashes without an item are dropped.
    private func resolveStoredHashes(items: [ClipboardHistoryItem], migrations: [String: Set<String>]) {
        guard !unresolvedPinHashes.isEmpty || !unresolvedTagsByHash.isEmpty || policyDeferred else { return }
        let itemKeys = Set(items.map(\.deduplicationKey))
        var byHash: [String: Set<String>] = [:]
        for key in itemKeys { byHash[ClipboardKeyHash.hashed(key), default: []].insert(key) }
        for (old, targets) in migrations {
            byHash[ClipboardKeyHash.hashed(old), default: []].formUnion(targets.intersection(itemKeys))
        }
        for hash in unresolvedPinHashes { pinnedKeys.formUnion(byHash[hash] ?? []) }
        for (hash, tags) in unresolvedTagsByHash {
            for key in byHash[hash] ?? [] { tagsByKey[key] = ClipboardTagPolicy.normalize((tagsByKey[key] ?? []) + tags) }
        }
        unresolvedPinHashes = []
        unresolvedTagsByHash = [:]
        persistPins()
        persistTags()
        if policyDeferred {
            policyDeferred = false
            submitRetentionPolicy()
        }
    }

    @discardableResult
    func flush() async -> Bool {
        await drainImageCaptures()
        let update = await persistenceCoordinator.flush()
        accept(update)
        return update.isSaved
    }

    func drainImageCaptures() async {
        while imageTask != nil || contentTask != nil {
            if let task = imageTask { await task.value }
            if let task = contentTask { await task.value }
        }
    }

    var hasPendingCaptures: Bool {
        imageTask != nil || contentTask != nil || activeImageJob != nil || activeContentJob != nil
            || !imageJobs.isEmpty || !contentJobs.isEmpty
    }

    private func accept(_ update: HistoryPersistenceCoordinator.Update) {
        // A late restore may reject a provisional copy when old pinned entries
        // consume the byte budget. Report it even if a newer UI edit is queued.
        for rejection in update.rejectedClipboard where rejection.revision > lastReportedRejection {
            lastReportedRejection = rejection.revision
            if rejection.revision > lastClearRevision { reportCaptureIssue(HistoryAdmissionFailure.historyLimit) }
        }
        guard update.isLoaded, update.revision >= latestRequestedRevision else { return }
        latestRequestedRevision = update.revision
        let old = snapshot()
        let oldPins = pinnedKeys
        pinnedKeys = Set(pinnedKeys.flatMap { update.migratedClipboardKeys[$0] ?? [$0] })
        if pinnedKeys != oldPins { persistPins() }
        migrateTags(update.migratedClipboardKeys)
        resolveStoredHashes(items: update.data.clipboardEntries.map(\.item), migrations: update.migratedClipboardKeys)
        resolveConcealment(items: update.data.clipboardEntries.map(\.item), migrations: update.migratedClipboardKeys)
        let restored = update.data.clipboardEntries.compactMap { entry -> (ClipboardHistoryItem, Payload)? in
            guard let payload = Payload(entry.payload) else { return nil }
            return (entry.item, payload)
        }
        state = ClipboardHistoryState(items: restored.map { $0.0 })
        payloads = Dictionary(restored.map { ($0.0.id, $0.1) }, uniquingKeysWith: { _, new in new })
        encodedEntryCosts = update.clipboardEntryCosts
        pruneTags()
        if snapshot() != old { contentStateRevision &+= 1; onChange?() }
    }

    @discardableResult
    private func submit(_ mutation: HistoryPersistenceCoordinator.Mutation) -> Bool {
        do {
            let revision = try persistenceCoordinator.trySubmit(mutation)
            latestRequestedRevision = revision
            if case .clearClipboard = mutation { lastClearRevision = revision }
            return true
        } catch {
            reportCaptureIssue(error)
            return false
        }
    }

    func poll() -> Bool {
        let expired = removeExpiredItems()
        if let id = frontmostAppID() { activatedApps.insert(id) }
        defer { activatedApps = Set(frontmostAppID().map { [$0] } ?? []) }
        guard pasteboard.changeCount != lastChangeCount else {
            let minutes = preferences.integer(ProductivityPreferences.clipboardAutoClearMinutes, default: 0)
            guard minutes > 0, Date().timeIntervalSince(lastClipboardChangeAt) >= Double(minutes * 60),
                  !(pasteboard.pasteboardItems ?? []).isEmpty else { return expired }
            pasteboard.clearContents()
            lastChangeCount = pasteboard.changeCount
            lastClipboardChangeAt = Date()
            return true
        }

        lastChangeCount = pasteboard.changeCount
        lastClipboardChangeAt = Date()
        if Date() < captureSuspendedUntil { return expired }
        let excluded = ProductivityPreferences.appIDs(preferences.text(ProductivityPreferences.ignoredClipboardApps, default: ""))
        guard excluded.isDisjoint(with: activatedApps),
              !shouldIgnoreCurrentPasteboard() else {
            return expired
        }
        contentHandledOnPoll = false
        currentCaptureConcealed = pasteboardIsConcealed()
        if let capture = captureCurrentPasteboard() {
            let recorded = record(capture)
            if recorded { noteConcealment(capture.deduplicationKey, currentCaptureConcealed) }
            return recorded || expired
        }
        if contentHandledOnPoll { return expired }
        enqueueImageCapture()
        return expired
    }

    func updatePreferences(_ preferences: WidgetPreferences) {
        let updated = WidgetPreferences.sanitized(preferences)
        contentStateRevision &+= 1
        if updated.boolean("ignoreConcealed", default: true) != self.preferences.boolean("ignoreConcealed", default: true)
            || updated.text(ProductivityPreferences.ignoredClipboardApps, default: "") != self.preferences.text(ProductivityPreferences.ignoredClipboardApps, default: "") {
            invalidateContentCaptures()
        } else {
            let disabled: (ContentJob) -> Bool = { job in
                switch job.source {
                case .text: !updated.boolean("captureText", default: true)
                case .files: !updated.boolean("captureFiles", default: true)
                case .captured: false
                }
            }
            if let activeContentJob, disabled(activeContentJob) { contentTask?.cancel() }
            queuedContentBytes -= contentJobs.filter(disabled).reduce(0) { $0 + $1.bytes }
            contentJobs.removeAll(where: disabled)
        }
        if (!updated.boolean("captureImages", default: true))
            || updated.boolean("ignoreConcealed", default: true) != self.preferences.boolean("ignoreConcealed", default: true)
            || updated.text(ProductivityPreferences.ignoredClipboardApps, default: "") != self.preferences.text(ProductivityPreferences.ignoredClipboardApps, default: "") {
            invalidateImageCaptures()
        }
        self.preferences = updated
        _ = removeExpiredItems()
        submitRetentionPolicy()
        let excluded = ProductivityPreferences.appIDs(self.preferences.text(ProductivityPreferences.ignoredClipboardApps, default: ""))
        if excluded.isEmpty {
            activationSubscription = nil
            activatedApps = []
        } else if activationSubscription == nil {
            activatedApps = Set(frontmostAppID().map { [$0] } ?? [])
            activationSubscription = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
                .sink { [weak self] event in
                    guard let id = (event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier else { return }
                    Task { @MainActor in self?.noteAppActivation(id) }
                }
        }
    }

    func noteAppActivation(_ id: String) { activatedApps.insert(id) }

    func suspendCapture(for seconds: TimeInterval) {
        captureSuspendedUntil = Date().addingTimeInterval(seconds)
    }

    @discardableResult
    private func removeExpiredItems(now: Date = Date()) -> Bool {
        let hours = max(0, preferences.integer(ProductivityPreferences.clipboardRetention, default: 0))
        guard hours > 0 else { return false }
        let cutoff = now.addingTimeInterval(-Double(hours) * 3600)
        let expired = state.snapshot().items.filter { $0.copiedAt < cutoff && !pinnedKeys.contains($0.deduplicationKey) }
        guard !expired.isEmpty else { return false }
        guard submit(.deleteClipboard(ids: Set(expired.map(\.id)), keys: Set(expired.map(\.deduplicationKey)))) else { return false }
        for item in expired {
            state.delete(id: item.id)
            payloads.removeValue(forKey: item.id)
            encodedEntryCosts.removeValue(forKey: item.id)
        }
        pruneTags()
        contentStateRevision &+= 1
        return true
    }

    func copyFirstItem() -> Bool {
        guard let first = state.snapshot().items.first else {
            return false
        }

        return copyItem(id: first.id)
    }

    func copyItem(id: String) -> Bool {
        guard state.snapshot().items.contains(where: { $0.id == id }),
              let payload = payloads[id] else {
            return false
        }

        pasteboard.clearContents()
        switch payload {
        case .text(let text):
            pasteboard.setString(text, forType: .string)
        case .files(let urls):
            pasteboard.writeObjects(urls as [NSURL])
        case .image(let data):
            pasteboard.setData(data, forType: .tiff)
        }

        lastChangeCount = pasteboard.changeCount
        lastClipboardChangeAt = Date()
        return true
    }

    func promoteItem(id: String, copiedAt: Date) -> Bool {
        guard let item = state.snapshot().items.first(where: { $0.id == id }),
              let payload = payloads[id] else {
            return false
        }

        let capture = Capture(kind: item.kind, title: item.title, detail: item.detail,
                              searchText: item.searchText, deduplicationKey: item.deduplicationKey, payload: payload)
        let bytes: Int
        switch payload {
        case .text(let text): bytes = text.utf8.count
        case .files(let urls): bytes = urls.reduce(0) { $0 + $1.absoluteString.utf8.count }
        case .image: bytes = 0
        }
        if bytes > 65_536 {
            return enqueueContentCapture(.captured(capture), bytes: bytes, copiedAt: copiedAt)
        }
        return record(capture, copiedAt: copiedAt)
    }

    /// The image bytes of an image entry (the `clipboard.history` capability turns them into a handle).
    func imageData(id: String) -> Data? {
        if case .image(let data)? = payloads[id] { return data }
        return nil
    }

    /// The full text of a text entry.
    func plainText(id: String) -> String? {
        if case .text(let text)? = payloads[id] { return text }
        return nil
    }

    func snapshot() -> ClipboardHistorySnapshot {
        let all = state.snapshot().items
        return ClipboardHistorySnapshot(items: all.filter { pinnedKeys.contains($0.deduplicationKey) }
            + all.filter { !pinnedKeys.contains($0.deduplicationKey) })
    }

    // MARK: Etiketler

    /// Stored tags split into raw-keyed ones (written by older versions; `needsRewrite`) and
    /// hash-keyed ones that still wait for their item.
    private static func loadTags(_ defaults: UserDefaults) -> (raw: [String: [String]], hashed: [String: [String]], needsRewrite: Bool) {
        guard let stored = defaults.dictionary(forKey: ClipboardTagPolicy.defaultsKey) as? [String: [String]] else { return ([:], [:], false) }
        var raw: [String: [String]] = [:]
        var hashed: [String: [String]] = [:]
        for (key, tags) in stored {
            let cleaned = ClipboardTagPolicy.normalize(tags)
            guard !cleaned.isEmpty else { continue }
            if ClipboardKeyHash.isHashed(key) { hashed[key] = cleaned } else { raw[key] = cleaned }
        }
        return (raw, hashed, !raw.isEmpty)
    }

    private func persistTags() {
        var stored = unresolvedTagsByHash
        for (key, tags) in tagsByKey { stored[ClipboardKeyHash.hashed(key)] = tags }
        if stored.isEmpty { pinDefaults.removeObject(forKey: ClipboardTagPolicy.defaultsKey) }
        else { pinDefaults.set(stored, forKey: ClipboardTagPolicy.defaultsKey) }
    }

    /// The labels of one item (empty when it has none or is gone).
    func tags(for id: String) -> [String] {
        guard let item = state.snapshot().items.first(where: { $0.id == id }) else { return [] }
        return tagsByKey[item.deduplicationKey] ?? []
    }

    /// Replaces an item's labels with the normalized `tags` (≤ 24 characters, ≤ 5, unique ignoring
    /// case); an empty list removes them. Unknown ids are ignored.
    func setTags(_ tags: [String], for id: String) {
        guard let item = state.snapshot().items.first(where: { $0.id == id }) else { return }
        let cleaned = ClipboardTagPolicy.normalize(tags)
        let key = item.deduplicationKey
        if cleaned.isEmpty { tagsByKey.removeValue(forKey: key) } else { tagsByKey[key] = cleaned }
        persistTags()
        contentStateRevision &+= 1
        onChange?()
    }

    /// Every label that belongs to an item still in the history, alphabetically.
    var allTags: [String] {
        let keys = Set(state.snapshot().items.map(\.deduplicationKey))
        return ClipboardTagPolicy.distinct(tagsByKey.filter { keys.contains($0.key) }.map(\.value))
    }

    /// Drops labels whose item left the history (deleted, expired, evicted or cleared).
    private func pruneTags() {
        guard !tagsByKey.isEmpty else { return }
        let keys = Set(state.snapshot().items.map(\.deduplicationKey))
        let kept = tagsByKey.filter { keys.contains($0.key) }
        guard kept.count != tagsByKey.count else { return }
        tagsByKey = kept
        persistTags()
    }

    /// A restored history may re-key items (images): the labels follow.
    private func migrateTags(_ migrations: [String: Set<String>]) {
        guard !tagsByKey.isEmpty, !migrations.isEmpty else { return }
        var moved: [String: [String]] = [:]
        for (key, tags) in tagsByKey {
            for target in migrations[key] ?? [key] {
                moved[target] = ClipboardTagPolicy.normalize((moved[target] ?? []) + tags)
            }
        }
        guard moved != tagsByKey else { return }
        tagsByKey = moved
        persistTags()
    }

    func isPinned(id: String) -> Bool {
        state.snapshot().items.first { $0.id == id }.map { pinnedKeys.contains($0.deduplicationKey) } ?? false
    }

    func togglePin(id: String) {
        guard let item = state.snapshot().items.first(where: { $0.id == id }) else { return }
        if pinnedKeys.contains(item.deduplicationKey) { pinnedKeys.remove(item.deduplicationKey) }
        else {
            guard pinnedKeys.count < 20 else { NSSound.beep(); return }
            pinnedKeys.insert(item.deduplicationKey)
        }
        persistPins()
        contentStateRevision &+= 1
        submitRetentionPolicy()
    }

    func deleteItem(id: String) {
        let keys = Set(state.snapshot().items.filter { $0.id == id }.map(\.deduplicationKey))
        guard submit(.deleteClipboard(ids: [id], keys: keys)) else { return }
        if activeContentJob != nil, let item = state.items.first(where: { $0.id == id }) {
            contentSequence &+= 1
            deletedContentKeys[item.deduplicationKey] = contentSequence
        }
        if let item = state.snapshot().items.first(where: { $0.id == id && $0.kind == .image }) {
            imageSequence &+= 1
            if activeImageJob != nil { deletedImageKeys[item.deduplicationKey] = imageSequence }
        }
        if let item = state.snapshot().items.first(where: { $0.id == id }) {
            pinnedKeys.remove(item.deduplicationKey)
            persistPins()
        }
        state.delete(id: id)
        payloads.removeValue(forKey: id)
        encodedEntryCosts.removeValue(forKey: id)
        pruneTags()
        contentStateRevision &+= 1
    }

    func clear() {
        guard submit(.clearClipboard) else { return }
        invalidateImageCaptures()
        invalidateContentCaptures()
        state.clear()
        pinnedKeys.removeAll()
        unresolvedPinHashes = []
        unresolvedTagsByHash = [:]
        concealedHashes = []
        persistConcealed()
        ClipboardConcealment.shared.replace(with: [])
        pinDefaults.removeObject(forKey: Self.pinsDefaultsKey)
        tagsByKey.removeAll()
        persistTags()
        payloads.removeAll()
        encodedEntryCosts.removeAll()
        contentStateRevision &+= 1
    }

    @discardableResult
    private func record(_ capture: Capture, copiedAt: Date = Date(), orderedByCopyTime: Bool = false) -> Bool {
        var candidate = state
        let item = candidate.record(
            kind: capture.kind,
            title: capture.title,
            detail: capture.detail,
            searchText: capture.searchText,
            deduplicationKey: capture.deduplicationKey,
            copiedAt: copiedAt,
            capacity: preferences.maximumRows,
            preservingKeys: pinnedKeys,
            orderedByCopyTime: orderedByCopyTime
        )
        guard candidate.items.contains(where: { $0.id == item.id }),
              let persistedPayload = PersistedClipboardPayload(capture.payload) else { return false }
        let entry = PersistedClipboardEntry(item: item, payload: persistedPayload)
        var nextPayloads = payloads
        nextPayloads[item.id] = capture.payload
        let entries = candidate.items.compactMap { metadata -> PersistedClipboardEntry? in
            guard let payload = nextPayloads[metadata.id], let persisted = PersistedClipboardPayload(payload) else { return nil }
            return .init(item: metadata, payload: persisted)
        }
        do {
            var costs = encodedEntryCosts
            // Existing immutable payload costs arrive from the disk worker.
            // Only the changed entry needs a new calculation on admission.
            costs[item.id] = try HistoryEncodingBudget.entryEncodedSize(entry)
            let retained = try HistoryAdmissionPolicy.fittingClipboard(
                entries, screenshots: persistenceCoordinator.screenshotBudgetSnapshot,
                incoming: entry, pins: pinnedKeys, orderedByCopyTime: orderedByCopyTime,
                maximumBytes: persistenceCoordinator.maximumEncodedBytes, knownCosts: costs)
            let revision = try persistenceCoordinator.trySubmit(orderedByCopyTime
                ? .recordDelayedClipboard(entry, capacity: preferences.maximumRows, pins: pinnedKeys)
                : .recordClipboard(entry, capacity: preferences.maximumRows, pins: pinnedKeys))
            latestRequestedRevision = revision
            let ids = Set(retained.map(\.item.id))
            for metadata in candidate.items where !ids.contains(metadata.id) { candidate.delete(id: metadata.id) }
            state = candidate
            payloads = nextPayloads.filter { ids.contains($0.key) }
            encodedEntryCosts = costs.filter { ids.contains($0.key) }
            contentStateRevision &+= 1
            lastCaptureIssue = nil
            return true
        } catch {
            reportCaptureIssue(error)
            return false
        }
    }

    private func captureCurrentPasteboard() -> Capture? {
        let revision = pasteboard.changeCount
        if preferences.boolean("captureFiles", default: true), let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL], !urls.isEmpty, pasteboard.changeCount == revision {
            let bytes = urls.reduce(0) { $0 + $1.absoluteString.utf8.count }
            if urls.count > 32 || bytes > 65_536 {
                contentHandledOnPoll = true
                enqueueContentCapture(.files(urls), bytes: bytes, concealed: currentCaptureConcealed)
                return nil
            }
            return fileCapture(urls)
        }

        if preferences.boolean("captureText", default: true), let text = pasteboard.string(forType: .string),
           !text.isEmpty, pasteboard.changeCount == revision {
            let bytes = text.utf8.count
            if bytes > 65_536 {
                contentHandledOnPoll = true
                enqueueContentCapture(.text(text), bytes: bytes, concealed: currentCaptureConcealed)
                return nil
            }
            return textCapture(text)
        }

        return nil
    }

    @discardableResult
    private func enqueueContentCapture(_ source: ClipboardContentCaptureWorker.Source, bytes: Int, copiedAt: Date? = nil, concealed: Bool? = nil) -> Bool {
        guard bytes <= maximumQueuedImageBytes - queuedImageBytes - queuedContentBytes,
              imageJobs.count + contentJobs.count + (activeImageJob == nil ? 0 : 1) + (activeContentJob == nil ? 0 : 1) < 100 else {
            reportCaptureIssue(HistoryAdmissionFailure.pendingLimit); return false
        }
        contentSequence &+= 1
        contentJobs.append(.init(source: source, bytes: bytes, copiedAt: copiedAt ?? lastClipboardChangeAt,
                                 generation: contentGeneration, sequence: contentSequence,
                                 concealed: concealed))
        queuedContentBytes += bytes
        startNextContentCapture()
        return true
    }

    private func startNextContentCapture() {
        guard contentTask == nil, !contentJobs.isEmpty else { return }
        let job = contentJobs.removeFirst()
        activeContentJob = job
        let worker = contentWorker
        contentTask = Task { [weak self] in
            guard let self else { return }
            defer {
                contentTask = nil; activeContentJob = nil; queuedContentBytes -= job.bytes
                if let oldest = contentJobs.first?.sequence { deletedContentKeys = deletedContentKeys.filter { $0.value > oldest } }
                else { deletedContentKeys.removeAll() }
                startNextContentCapture()
            }
            do {
                let capture = try await worker.metadata(job.source)
                while job.generation == contentGeneration, !Task.isCancelled {
                    let revision = contentStateRevision
                    let hours = preferences.integer(ProductivityPreferences.clipboardRetention, default: 0)
                    let expired = hours > 0 && job.copiedAt < Date().addingTimeInterval(-Double(hours) * 3_600)
                        && !pinnedKeys.contains(capture.deduplicationKey)
                    guard !expired, (deletedContentKeys[capture.deduplicationKey] ?? 0) <= job.sequence else { return }
                    let plan: ClipboardContentCaptureWorker.Plan?
                    do {
                        plan = try await worker.plan(capture, state: state, payloads: payloads,
                            copiedAt: job.copiedAt, capacity: preferences.maximumRows, pins: pinnedKeys,
                            costs: encodedEntryCosts, coordinator: persistenceCoordinator)
                    } catch {
                        if revision != contentStateRevision, !(error is CancellationError) { continue }
                        throw error
                    }
                    guard job.generation == contentGeneration, !Task.isCancelled else { return }
                    if revision != contentStateRevision { continue }
                    guard let plan else { return }
                    let accepted = try persistenceCoordinator.trySubmit(plan.mutation)
                    latestRequestedRevision = accepted
                    state = plan.state; payloads = plan.payloads; encodedEntryCosts = plan.costs
                    if let concealed = job.concealed { noteConcealment(capture.deduplicationKey, concealed) }
                    contentStateRevision &+= 1
                    lastCaptureIssue = nil
                    onChange?()
                    return
                }
            } catch where job.generation == contentGeneration && !(error is CancellationError) {
                reportCaptureIssue(error)
            } catch {}
        }
    }

    private func invalidateContentCaptures() {
        contentGeneration = UUID()
        contentTask?.cancel()
        queuedContentBytes -= contentJobs.reduce(0) { $0 + $1.bytes }
        contentJobs.removeAll()
        deletedContentKeys.removeAll()
    }

    private func enqueueImageCapture() {
        guard preferences.boolean("captureImages", default: true),
              let type = pasteboard.availableType(from: NSImage.imageTypes.map { NSPasteboard.PasteboardType($0) }) else { return }
        guard imageJobs.count + contentJobs.count + (activeImageJob == nil ? 0 : 1) + (activeContentJob == nil ? 0 : 1) < 100,
              queuedImageBytes + queuedContentBytes < maximumQueuedImageBytes else { reportCaptureIssue(CaptureFailure.pendingLimit); return }
        let revision = pasteboard.changeCount
        let copiedAt = lastClipboardChangeAt
        // Snapshot only encoded data. Image decoding, TIFF conversion and SHA
        // never run on the UI actor. The public pasteboard API returns a whole
        // representation; check its budget immediately after that fetch.
        guard let bytes = pasteboard.data(forType: type), !bytes.isEmpty,
              pasteboard.changeCount == revision, !shouldIgnoreCurrentPasteboard() else { return }
        guard bytes.count <= ScreenshotImageLoader.maximumFileBytes else { reportCaptureIssue(CocoaError(.fileReadTooLarge)); return }
        guard bytes.count <= maximumQueuedImageBytes - queuedImageBytes - queuedContentBytes else { reportCaptureIssue(CaptureFailure.pendingLimit); return }
        imageSequence &+= 1
        imageJobs.append(ImageJob(request: .init(data: bytes), copiedAt: copiedAt,
                                  generation: imageGeneration, sequence: imageSequence,
                                  concealed: pasteboardIsConcealed()))
        queuedImageBytes += bytes.count
        startNextImageCapture()
    }

    private func startNextImageCapture() {
        guard imageTask == nil, !imageJobs.isEmpty else { return }
        let job = imageJobs.removeFirst()
        activeImageJob = job
        let worker = imageWorker
        imageTask = Task { [weak self] in
            let result: Result<CapturedClipboardImage?, Error>
            do { result = .success(try await worker.capture(job.request)) }
            catch { result = .failure(error) }
            self?.finishImageCapture(job, result: result)
        }
    }

    private func finishImageCapture(_ job: ImageJob, result: Result<CapturedClipboardImage?, Error>) {
        guard activeImageJob?.id == job.id else { return }
        defer {
            imageTask = nil
            activeImageJob = nil
            queuedImageBytes -= job.request.data.count
            if let oldest = imageJobs.first?.sequence { deletedImageKeys = deletedImageKeys.filter { $0.value > oldest } }
            else { deletedImageKeys.removeAll() }
            startNextImageCapture()
        }
        if job.generation == imageGeneration {
            switch result {
            case .success(let image?):
                let hours = preferences.integer(ProductivityPreferences.clipboardRetention, default: 0)
                let expired = hours > 0 && job.copiedAt < Date().addingTimeInterval(-Double(hours) * 3_600)
                    && !pinnedKeys.contains(image.deduplicationKey)
                let newerDuplicate = state.items.contains { $0.deduplicationKey == image.deduplicationKey && $0.copiedAt > job.copiedAt }
                if !expired, !newerDuplicate, (deletedImageKeys[image.deduplicationKey] ?? 0) <= job.sequence {
                    let captured = imageCapture(image)
                    if record(captured, copiedAt: job.copiedAt, orderedByCopyTime: true) {
                        noteConcealment(captured.deduplicationKey, job.concealed)
                    }
                    onChange?()
                }
            case .failure(let error) where !(error is CancellationError): reportCaptureIssue(error)
            default: break
            }
        }
    }

    private func invalidateImageCaptures() {
        imageGeneration = UUID()
        imageTask?.cancel()
        queuedImageBytes -= imageJobs.reduce(0) { $0 + $1.request.data.count }
        imageJobs.removeAll()
        deletedImageKeys.removeAll()
        lastCaptureIssue = nil
        // The running worker owns its bytes until it observes cancellation.
        // Keep its task until then so new captures cannot overlap it.
    }

    private func reportCaptureIssue(_ error: Error) {
        let issue = error as NSError
        let key = issue.domain + ":" + String(issue.code)
        guard lastCaptureIssue != key else { return }
        lastCaptureIssue = key
        onCaptureIssue?(error)
    }

    private func shouldIgnoreCurrentPasteboard() -> Bool {
        // Vault content must never enter ordinary history, even if the user
        // permits capturing concealed content from other applications.
        if pasteboard.types?.contains(SecureShelfStore.privatePasteboardType) == true { return true }
        guard preferences.boolean("ignoreConcealed", default: true) else { return false }
        return pasteboardIsConcealed()
    }

    /// True when the current pasteboard carries a marker of concealed, transient or auto-generated
    /// content (password managers and similar), whatever the "ignore concealed" preference says.
    private func pasteboardIsConcealed() -> Bool {
        let concealedTypes = [
            "org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType",
            "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
            "com.typeit4me.clipping", "de.petermaurer.TransientPasteboardType",
            "com.isaacwaller.PasteboardConcealedType"
        ]
        return (pasteboard.types ?? []).contains { concealedTypes.contains($0.rawValue) }
    }

    private func textCapture(_ text: String) -> Capture {
        Capture(
            kind: .text,
            title: preview(text, fallback: L10n.tr("Metin")),
            detail: L10n.tr("\(text.count) karakter"),
            searchText: text,
            deduplicationKey: "text:\(text)",
            payload: .text(text)
        )
    }

    private func fileCapture(_ urls: [URL]) -> Capture {
        let title = urls.count > 1
            ? L10n.tr("\(urls[0].lastPathComponent) ve \(count: urls.count - 1) dosya daha")
            : urls[0].lastPathComponent
        return Capture(
            kind: .file,
            title: title,
            detail: urls[0].path,
            searchText: urls.map(\.path).joined(separator: " "),
            deduplicationKey: "files:\(urls.map(\.path).joined(separator: "\u{1f}"))",
            payload: .files(urls)
        )
    }

    private func imageCapture(_ image: CapturedClipboardImage) -> Capture {
        let width = image.width
        let height = image.height
        let detail = width > 0 && height > 0 ? "\(width)x\(height)" : L10n.tr("Panodan görsel")
        return Capture(
            kind: .image,
            title: L10n.tr("Görsel"),
            detail: detail,
            searchText: nil,
            deduplicationKey: image.deduplicationKey,
            payload: .image(image.data)
        )
    }

    private func preview(_ text: String, fallback: String) -> String {
        let collapsed = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else {
            return fallback
        }

        if collapsed.count <= 64 {
            return collapsed
        }

        return "\(collapsed.prefix(61))..."
    }
}

extension PersistedClipboardEntry {
    /// Derived search text is a display concern. Restoring it must not double
    /// an old text payload in the persisted JSON document.
    var displayItem: ClipboardHistoryItem {
        itemWithSearchText(item.searchText ?? restoredSearchText, key: item.deduplicationKey)
    }

    var normalizedStorageItem: ClipboardHistoryItem {
        itemWithSearchText(item.searchText, key: normalizedKey)
    }

    var searchableItem: ClipboardHistoryItem {
        itemWithSearchText(item.searchText ?? restoredSearchText, key: normalizedKey)
    }

    private var normalizedKey: String {
        payload.kind == .image ? payload.imageData.map(ClipboardImageIdentity.key(for:)) ?? item.deduplicationKey : item.deduplicationKey
    }

    private var restoredSearchText: String? {
        switch payload.kind {
        case .text:
            return payload.text
        case .files:
            return payload.filePaths?.joined(separator: " ")
        case .image:
            return nil
        }
    }

    private func itemWithSearchText(_ searchText: String?, key: String) -> ClipboardHistoryItem {
        ClipboardHistoryItem(
            id: item.id,
            kind: item.kind,
            title: item.title,
            detail: item.detail,
            searchText: searchText,
            copiedAt: item.copiedAt,
            deduplicationKey: key
        )
    }
}

enum ClipboardImageIdentity {
    static func key(for data: Data) -> String {
        "image:sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

extension ClipboardHistoryStore.Payload {
    init?(_ persisted: PersistedClipboardPayload) {
        switch persisted.kind {
        case .text:
            guard let text = persisted.text else {
                return nil
            }
            self = .text(text)
        case .files:
            guard let filePaths = persisted.filePaths else {
                return nil
            }
            self = .files(filePaths.map { URL(fileURLWithPath: $0) })
        case .image:
            guard let imageData = persisted.imageData else {
                return nil
            }
            self = .image(imageData)
        }
    }
}

extension PersistedClipboardPayload {
    init?(_ payload: ClipboardHistoryStore.Payload) {
        switch payload {
        case .text(let text):
            self = .text(text)
        case .files(let urls):
            self = .files(urls.map { $0.path })
        case .image(let data):
            self = .image(data)
        }
    }
}


/// The form in which clipboard pins and tags are stored in UserDefaults. A text item's
/// deduplication key embeds the copied text, so the raw key must never be persisted there.
enum ClipboardKeyHash {
    static let prefix = "h:"

    static func hashed(_ key: String) -> String {
        prefix + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func isHashed(_ stored: String) -> Bool { stored.hasPrefix(prefix) }
}

/// Which history items were captured from a concealed/transient pasteboard. A thread-safe, in-memory
/// view (raw dedup keys) of the store's persisted hashes so the MCP server, which reads history
/// through `FeatureContext`, can hide those items even when "ignore concealed" is off.
final class ClipboardConcealment: @unchecked Sendable {
    static let shared = ClipboardConcealment()

    private let lock = NSLock()
    private var keys: Set<String> = []

    func set(_ key: String, concealed: Bool) {
        lock.withLock { if concealed { keys.insert(key) } else { keys.remove(key) } }
    }

    func replace(with newKeys: Set<String>) { lock.withLock { keys = newKeys } }
    func isConcealed(_ key: String) -> Bool { lock.withLock { keys.contains(key) } }
    var isEmpty: Bool { lock.withLock { keys.isEmpty } }
}
