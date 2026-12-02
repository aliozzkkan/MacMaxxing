import AppKit
import Combine
import CryptoKit
import LocalAuthentication
import MacMaxxingCore
import UniformTypeIdentifiers

@MainActor
final class SecureShelfStore: ObservableObject {
    static let shared = SecureShelfStore()
    @Published private(set) var isUnlocked = false
    @Published private(set) var isBusy = false
    @Published private(set) var entries: [SecureShelfEntry] = []
    @Published private(set) var unreadableRecords: [SecureShelfStorage.ReadIssue] = []
    @Published var message: String?
    @Published private(set) var sessionID = UUID()
    private var key: SymmetricKey?
    private var context: LAContext?
    private var timer: Timer?
    private var subscriptions = Set<AnyCancellable>()
    private let storage: SecureShelfStorage
    private let io: SecureShelfIO
    private let noteWriter: SecureShelfNoteWriter
    private var noteDrafts: [UUID: Data] = [:]
    private var noteVersions: [UUID: UInt64] = [:]
    private var failedNoteIDs: Set<UUID> = []
    private var lastNoteSaveError: String?
    private var cachedNote: (id: UUID, content: Data)?
    private var noteReadEpochs: [UUID: UInt64] = [:]
    private var noteReadEpoch: UInt64 = 0
    private let exportRecovery: SecureShelfExportRecovery
    private var exports: [UUID: SecureShelfExportStage] = [:]
    private var lastActivity = Date()
    private var clipboardChange: Int?
    private var clipboardToken: Data?
    private let pasteboard: NSPasteboard
    private let readListing: @Sendable (SymmetricKey) async throws -> SecureShelfStorage.Listing
    private let readContent: @Sendable (UUID, SymmetricKey) async throws -> Data
    private var changedDuringReload: Set<UUID>?
    @Published private var dropAdmissionIssue: String?
    static let privatePasteboardType = NSPasteboard.PasteboardType("com.local.MacMaxxing.secure-shelf")

    init(directory: URL? = nil, observeSystem: Bool = true, pasteboard: NSPasteboard = .general,
         readListing: (@Sendable (SymmetricKey) async throws -> SecureShelfStorage.Listing)? = nil,
         readContent: (@Sendable (UUID, SymmetricKey) async throws -> Data)? = nil,
         noteWriter: SecureShelfNoteWriter? = nil) {
        self.pasteboard = pasteboard
        let disk = SecureShelfStorage(directory: directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacMaxxing/SecureShelf", isDirectory: true))
        storage = disk
        let worker = SecureShelfIO(storage: disk)
        io = worker
        self.noteWriter = noteWriter ?? SecureShelfNoteWriter(storage: disk)
        self.readListing = readListing ?? { key in try await worker.listing(key: key) }
        self.readContent = readContent ?? { id, key in try await worker.content(id: id, key: key) }
        exportRecovery = SecureShelfExportRecovery(directory: disk.directory.appendingPathComponent("ExportRecovery", isDirectory: true))
        guard observeSystem else { return }
        Task { [weak self, io, exportRecovery] in
            let report = await io.recoverExports(exportRecovery)
            if report.unresolved > 0, self?.message == nil {
                self?.message = L10n.tr("Yarım kalan dışa aktarma temizlenemedi. Hedef klasörü yeniden bağlayıp Güvenli Raf'ı açın.")
            }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.publisher(for: name).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            }.store(in: &subscriptions)
        }
        DistributedNotificationCenter.default().publisher(for: NSNotification.Name("com.apple.screenIsLocked"))
            .receive(on: DispatchQueue.main).sink { [weak self] _ in
                MainActor.assumeIsolated { self?.lock() }
            }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.lock() }
        }.store(in: &subscriptions)
    }

    func unlock() async {
        guard !isUnlocked, !isBusy else { return }
        isBusy = true
        message = nil
        let ticket = sessionID
        let auth = LAContext()
        auth.localizedReason = L10n.tr("Güvenli Raf'taki dosya ve notları açın.")
        context = auth
        defer {
            if ticket == sessionID {
                isBusy = false
                if !isUnlocked { auth.invalidate(); context = nil }
            }
        }
        do {
            // Accepted edits from a previous locked session must be durably
            // settled before a fresh listing can expose an older note.
            guard await flushPendingNotes() else { throw CocoaError(.fileWriteUnknown) }
            guard ticket == sessionID, !Task.isCancelled else { return }
            guard try await auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: auth.localizedReason) else {
                throw SecureShelfError.locked
            }
            guard ticket == sessionID else { return }
            let recovery = exportRecovery
            let canCreate = try await io.mayCreateKey()
            guard ticket == sessionID else { return }
            let unlockedKey = try SecureShelfKeychain.key(context: auth, mayCreate: canCreate)
            let report = await io.recoverExports(recovery)
            guard ticket == sessionID, !Task.isCancelled else { return }
            try await io.prepare(key: unlockedKey)
            guard ticket == sessionID, !Task.isCancelled else { return }
            let loaded = try await readListing(unlockedKey)
            guard ticket == sessionID, !Task.isCancelled else { return }
            key = unlockedKey
            entries = loaded.entries
            unreadableRecords = loaded.issues
            if report.unresolved > 0 {
                message = L10n.tr("Yarım kalan dışa aktarma temizlenemedi. Hedef klasörü yeniden bağlayıp Güvenli Raf'ı açın.")
            }
            isUnlocked = true
            touch()
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checkAutoLock() }
            }
            timer?.tolerance = 1
            if !unreadableRecords.isEmpty { showUnreadableRecords() }
        } catch {
            guard ticket == sessionID else { return }
            auth.invalidate()
            context = nil
            message = error.localizedDescription
        }
    }

    var displayMessage: String? {
        let recovery = unreadableRecords.isEmpty ? nil
            : L10n.tr("Okunamayan şifreli dosyalar yerinde korunuyor.")
        let parts = [recovery, message, dropAdmissionIssue].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// Edits made during the awaited scan win over that older scan's snapshot.
    func retryUnreadableRecords() async {
        guard isUnlocked, let key, !isBusy else { return }
        let ticket = sessionID
        isBusy = true
        changedDuringReload = []
        message = nil
        touch()
        defer {
            if ticket == sessionID { isBusy = false; changedDuringReload = nil; touch(); drainDrops(); drainProviders() }
        }
        do {
            if hasPendingNotes {
                guard await flushPendingNotes() else { throw CocoaError(.fileWriteUnknown) }
                guard isUnlocked, ticket == sessionID else { return }
            }
            let loaded = try await readListing(key)
            try Task.checkCancellation()
            guard isUnlocked, ticket == sessionID else { return }
            let changed = changedDuringReload ?? []
            let preserved = entries.filter { changed.contains($0.id) }
            entries = (loaded.entries.filter { !changed.contains($0.id) } + preserved)
                .sorted { $0.createdAt > $1.createdAt }
            cachedNote = nil
            unreadableRecords = loaded.issues.filter { issue in
                issue.id.map { !changed.contains($0) } ?? true
            }
        } catch {
            if ticket == sessionID, !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func showUnreadableRecords() {
        let ticket = sessionID
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("Bazı şifreli öğeler okunamadı")
        alert.informativeText = L10n.tr("Okunamayan şifreli dosyalar silinmedi. Klasör erişimini kontrol edin veya dosyaları sağlam yedekten geri yükleyip yeniden deneyin.")
        alert.addButton(withTitle: L10n.tr("Yeniden dene"))
        alert.addButton(withTitle: L10n.tr("Finder'da Göster"))
        alert.addButton(withTitle: L10n.tr("Tamam"))
        let response = alert.runModal()
        guard isUnlocked, ticket == sessionID else { return }
        if response == .alertFirstButtonReturn {
            Task { [weak self] in await self?.retryUnreadableRecords() }
        } else if response == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting(unreadableRecords.map(\.file))
        }
    }

    func lock() {
        sessionID = UUID() // Invalidates pending authentication/import/preview callbacks.
        context?.invalidate()
        context = nil
        key = nil
        noteDrafts.removeAll()
        noteVersions.removeAll()
        failedNoteIDs.removeAll()
        lastNoteSaveError = nil
        cachedNote = nil
        noteReadEpochs.removeAll()
        entries = []
        unreadableRecords = []
        changedDuringReload = nil
        pendingImports = []
        pendingProviders = []
        loadingProviderToken = nil
        loadingProviderProgress?.cancel()
        loadingProviderProgress = nil
        pendingImageBytes = 0
        dropAdmissionIssue = nil
        drainingTask?.cancel()
        drainingTask = nil
        drainingSession = nil
        exports.values.forEach { $0.cancel() }
        exports = [:]
        isUnlocked = false
        isBusy = false
        message = nil
        timer?.invalidate()
        timer = nil
        let ownsClipboard = clipboardToken.map { pasteboard.data(forType: Self.privatePasteboardType) == $0 } ?? false
        if ownsClipboard || clipboardChange.map({ pasteboard.changeCount == $0 }) == true {
            pasteboard.clearContents()
        }
        clipboardChange = nil
        clipboardToken = nil
    }
    func touch() { lastActivity = Date() }
    func checkAutoLock(now: Date = Date()) {
        if isUnlocked && now.timeIntervalSince(lastActivity) >= 120 { lock() }
    }

    func addFiles(_ urls: [URL]) async {
        guard let key, isUnlocked, !isBusy else { message = SecureShelfError.locked.localizedDescription; return }
        isBusy = true
        message = nil
        touch()
        let ticket = sessionID
        defer { if ticket == sessionID { isBusy = false; touch(); drainDrops(); drainProviders() } }
        for url in urls {
            guard ticket == sessionID else { return }
            do {
                let staged = try await io.stageFile(url, key: key)
                defer { storage.discard(staged) }
                try Task.checkCancellation()
                guard ticket == sessionID, isUnlocked else { return }
                try storage.commit(staged)
                entries.insert(staged.entry, at: 0)
                changedDuringReload?.insert(staged.entry.id)
            } catch {
                if ticket == sessionID { message = error.localizedDescription }
            }
        }
    }

    @discardableResult
    func saveNote(id: UUID? = nil, text: String) -> UUID? {
        guard let key, isUnlocked else { message = SecureShelfError.locked.localizedDescription; return nil }
        if let id, !entries.contains(where: { $0.id == id && $0.kind == .note }) {
            message = SecureShelfError.invalidData.localizedDescription
            return nil
        }
        guard text.utf8.prefix(1_024 * 1_024 + 1).count <= 1_024 * 1_024 else { message = SecureShelfError.tooLarge.localizedDescription; return nil }
        let data = Data(text.utf8)
        touch()
        do {
            let previous = entries.first { $0.id == id }
            let title = String(text.drop(while: \.isNewline).prefix(120).prefix { !$0.isNewline })
            let entry = SecureShelfEntry(id: id ?? UUID(), name: title.isEmpty ? L10n.tr("Yeni not") : title,
                                        kind: .note, byteCount: data.count, createdAt: previous?.createdAt ?? Date())
            try noteWriter.saveSynchronously(.init(entry: entry, content: data), key: key)
            noteDrafts.removeValue(forKey: entry.id)
            noteVersions.removeValue(forKey: entry.id)
            failedNoteIDs.remove(entry.id)
            cachedNote = (entry.id, data)
            advanceNoteReadEpoch(entry.id)
            if let index = entries.firstIndex(where: { $0.id == entry.id }) { entries[index] = entry }
            else { entries.insert(entry, at: 0) }
            changedDuringReload?.insert(entry.id)
            message = nil
            return entry.id
        } catch { message = error.localizedDescription; return nil }
    }

    /// UI typing submits an immutable latest draft; encryption and writes run
    /// on a bounded serial worker. Copy/selection continue to read that draft.
    @discardableResult
    func saveNoteDeferred(id: UUID, text: String) -> Bool {
        guard isUnlocked, let key else { message = SecureShelfError.locked.localizedDescription; return false }
        guard let index = entries.firstIndex(where: { $0.id == id && $0.kind == .note }) else {
            message = SecureShelfError.invalidData.localizedDescription
            return false
        }
        guard text.utf8.prefix(1_024 * 1_024 + 1).count <= 1_024 * 1_024 else {
            message = SecureShelfError.tooLarge.localizedDescription
            return false
        }
        let data = Data(text.utf8)
        var entry = entries[index]
        let title = String(text.drop(while: \.isNewline).prefix(120).prefix { !$0.isNewline })
        entry.name = title.isEmpty ? L10n.tr("Yeni not") : title
        entry.byteCount = data.count
        let ticket = sessionID
        guard let revision = noteWriter.submit(.init(entry: entry, content: data), key: key, completion: { [weak self] revision, result in
            Task { @MainActor [weak self] in
                guard let self, self.isUnlocked, self.sessionID == ticket, self.noteVersions[id] == revision else { return }
                switch result {
                case .success:
                    self.noteDrafts.removeValue(forKey: id)
                    self.noteVersions.removeValue(forKey: id)
                    self.failedNoteIDs.remove(id)
                    if self.failedNoteIDs.isEmpty, let previousError = self.lastNoteSaveError, self.message == previousError {
                        self.message = nil
                        self.lastNoteSaveError = nil
                    }
                case .failure(let error):
                    self.failedNoteIDs.insert(id)
                    self.lastNoteSaveError = error.localizedDescription
                    self.message = error.localizedDescription
                }
            }
        }) else {
            message = L10n.tr("Not henüz kaydedilemedi. Bekleyen kayıtlar tamamlandıktan sonra yeniden deneyin.")
            return false
        }
        noteDrafts[id] = data
        noteVersions[id] = revision
        cachedNote = (id, data)
        advanceNoteReadEpoch(id)
        entries[index] = entry
        changedDuringReload?.insert(id)
        touch()
        return true
    }

    var hasPendingNotes: Bool { noteWriter.hasPending }
    @discardableResult func flushPendingNotes() async -> Bool { await noteWriter.flush() }
    func cachedNoteContent(for id: UUID) -> Data? {
        noteDrafts[id] ?? (cachedNote?.id == id ? cachedNote?.content : nil)
    }
    private func advanceNoteReadEpoch(_ id: UUID) {
        noteReadEpoch &+= 1
        noteReadEpochs[id] = noteReadEpoch
    }

    func content(for id: UUID) throws -> Data {
        guard isUnlocked, let key else { throw SecureShelfError.locked }
        touch()
        if let draft = noteDrafts[id] { return draft }
        if let cached = cachedNoteContent(for: id) { return cached }
        let record = try storage.read(id: id, key: key)
        if record.entry.kind == .note { cachedNote = (id, record.content) }
        return record.content
    }
    func loadContent(for id: UUID) async throws -> Data {
        guard isUnlocked, let key else { throw SecureShelfError.locked }
        touch()
        let ticket = sessionID
        while true {
            if let cached = cachedNoteContent(for: id) { return cached }
            let epoch = noteReadEpochs[id] ?? 0
            let content = try await readContent(id, key)
            try Task.checkCancellation()
            guard isUnlocked, ticket == sessionID else { throw SecureShelfError.locked }
            guard let entry = entries.first(where: { $0.id == id }) else { throw SecureShelfError.invalidData }
            // The accepted edit may already have reached disk and left the
            // draft map while this older read was suspended. Read again or
            // return its current cache; never publish that older snapshot.
            guard epoch == (noteReadEpochs[id] ?? 0) else { continue }
            if entry.kind == .note { cachedNote = (id, content) }
            return content
        }
    }
    func loadPreview(for id: UUID) async throws -> SecureShelfLoadedPreview {
        guard isUnlocked, let key else { throw SecureShelfError.locked }
        touch()
        let ticket = sessionID
        let preview = try await io.preview(id: id, key: key)
        try Task.checkCancellation()
        guard isUnlocked, ticket == sessionID else { throw SecureShelfError.locked }
        return preview
    }
    func remove(id: UUID) {
        guard isUnlocked, !isBusy else { return }
        do {
            try noteWriter.remove(id: id)
            noteDrafts.removeValue(forKey: id)
            noteVersions.removeValue(forKey: id)
            failedNoteIDs.remove(id)
            if cachedNote?.id == id { cachedNote = nil }
            noteReadEpochs.removeValue(forKey: id)
            entries.removeAll { $0.id == id }
            changedDuringReload?.insert(id)
            touch()
        }
        catch { message = error.localizedDescription }
    }
    func copyNote(id: UUID) {
        do {
            let data = try content(for: id)
            guard let text = String(data: data, encoding: .utf8) else { return }
            let item = NSPasteboardItem()
            let token = Data(UUID().uuidString.utf8)
            item.setString(text, forType: .string)
            item.setData(token, forType: Self.privatePasteboardType)
            item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
            pasteboard.clearContents()
            if pasteboard.writeObjects([item]) {
                clipboardChange = pasteboard.changeCount
                clipboardToken = token
            }
        } catch { message = error.localizedDescription }
    }
    func export(id: UUID) {
        guard isUnlocked, let entry = entries.first(where: { $0.id == id }) else { return }
        touch()
        let ticket = sessionID
        let panel = NSSavePanel()
        panel.nameFieldStringValue = entry.kind == .note ? entry.name + ".txt" : entry.name
        panel.message = L10n.tr("Dışa aktarılan kopya şifrelenmez ve Güvenli Raf kilitlendiğinde korunmaz.")
        panel.begin { [weak self] response in
            guard let self, response == .OK, let url = panel.url, ticket == self.sessionID else { return }
            Task { await self.exportContent(id: id, to: url, ticket: ticket) }
        }
    }

    func exportContent(id: UUID, to url: URL, ticket: UUID) async {
        guard isUnlocked, ticket == sessionID, let key else { return }
        if entries.first(where: { $0.id == id })?.kind == .note, hasPendingNotes {
            guard await flushPendingNotes(), isUnlocked, ticket == sessionID else {
                if isUnlocked, ticket == sessionID { message = CocoaError(.fileWriteUnknown).localizedDescription }
                return
            }
        }
        let exportID = UUID()
        let stage = SecureShelfExportStage(destination: url, recovery: exportRecovery)
        exports[exportID] = stage
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            stage.cancel()
            exports.removeValue(forKey: exportID)
            if scoped { url.stopAccessingSecurityScopedResource() }
        }
        do {
            try await io.export(id: id, key: key, stage: stage)
            try Task.checkCancellation()
            guard isUnlocked, ticket == sessionID else { return }
            try stage.commit()
        } catch {
            if ticket == sessionID, isUnlocked { message = error.localizedDescription }
        }
    }
    func pickFiles() {
        guard isUnlocked else { return }
        let ticket = sessionID
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.begin { [weak self] response in
            guard let self, response == .OK, ticket == self.sessionID else { return }
            Task { await self.addFiles(panel.urls) }
        }
    }

    func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard isUnlocked, !isBusy else {
            message = L10n.tr("Eklemek için önce Güvenli Raf'ın kilidini açın, ardından tekrar bırakın.")
            return true // Never let a private drop bubble into the ordinary shelf.
        }
        touch()
        let ticket = sessionID
        dropAdmissionIssue = nil
        for provider in providers {
            let type: String
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { type = UTType.fileURL.identifier }
            else if provider.hasItemConformingToTypeIdentifier(UTType.utf8PlainText.identifier) { type = UTType.utf8PlainText.identifier }
            else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) { type = UTType.url.identifier }
            else if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) { type = UTType.png.identifier }
            else { continue }
            guard pendingProviders.count + pendingImports.count + (loadingProviderToken == nil ? 0 : 1)
                    + (drainingSession == nil ? 0 : 1) < Self.maximumPendingDropCount else {
                dropAdmissionIssue = L10n.tr("Güvenli Raf'a aynı anda en fazla 100 öğe eklenebilir. Kalan öğeleri yeniden bırakın.")
                break
            }
            pendingProviders.append(.init(provider: provider, type: type, session: ticket))
        }
        drainProviders()
        return true
    }

    static let maximumPendingDropCount = 100
    static let maximumPendingImageBytes = 512 * 1_024 * 1_024
    private struct DropProvider { let provider: NSItemProvider; let type: String; let session: UUID }
    private var pendingProviders: [DropProvider] = []
    private var loadingProviderToken: UUID?
    private var loadingProviderProgress: Progress?
    private var pendingImageBytes = 0
    private func drainProviders() {
        guard isUnlocked, !isBusy, loadingProviderToken == nil, !pendingProviders.isEmpty else { return }
        let next = pendingProviders.removeFirst()
        let type = next.type
        let session = next.session
        let token = UUID()
        loadingProviderToken = token
        let progress = next.provider.loadDataRepresentation(forTypeIdentifier: type) { [weak self] data, _ in
                Task { @MainActor [weak self] in
                    guard let self, self.isUnlocked, session == self.sessionID,
                          self.loadingProviderToken == token else { return }
                    self.loadingProviderToken = nil
                    self.loadingProviderProgress = nil
                    defer { self.drainProviders() }
                    if type == UTType.fileURL.identifier, let file = data.flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) {
                        // Queue batches instead of silently dropping simultaneous providers.
                        self.pendingImports.append(.file(file))
                        self.drainDrops()
                    } else if type == UTType.png.identifier, let data {
                        guard data.count <= SecureShelfStorage.maximumFileBytes else {
                            self.dropAdmissionIssue = SecureShelfError.tooLarge.localizedDescription
                            return
                        }
                        guard data.count <= Self.maximumPendingImageBytes - self.pendingImageBytes else {
                            self.dropAdmissionIssue = L10n.tr("Güvenli Raf'ta bekleyen içerik sınırına ulaşıldı. Eklenmeyen öğeleri işlemler tamamlandıktan sonra yeniden bırakın.")
                            return
                        }
                        self.pendingImageBytes += data.count
                        self.pendingImports.append(.image(data))
                        self.drainDrops()
                    } else if let data, data.count > 1_024 * 1_024 {
                        self.dropAdmissionIssue = SecureShelfError.tooLarge.localizedDescription
                    } else if let text = data.flatMap({ String(data: $0, encoding: .utf8) }) {
                        self.saveNote(text: text)
                    } else { self.message = L10n.tr("Bırakılan içerik okunamadı.") }
                }
        }
        if loadingProviderToken == token { loadingProviderProgress = progress }
    }
    private enum PendingImport { case file(URL), image(Data) }
    var pendingDropUsage: (providers: Int, imageBytes: Int) {
        (pendingProviders.count + (loadingProviderToken == nil ? 0 : 1), pendingImageBytes)
    }
    private var pendingImports: [PendingImport] = []
    private var drainingTask: Task<Void, Never>?
    private var drainingSession: UUID?
    private func drainDrops() {
        guard drainingSession == nil, !isBusy, isUnlocked, !pendingImports.isEmpty else { return }
        let ticket = sessionID
        drainingSession = ticket
        drainingTask = Task {
            defer { if drainingSession == ticket { drainingSession = nil; drainingTask = nil; drainProviders() } }
            while ticket == sessionID, !pendingImports.isEmpty, isUnlocked, !Task.isCancelled {
                switch pendingImports.removeFirst() {
                case .file(let url): await addFiles([url])
                case .image(let data):
                    await addImage(data)
                    if ticket == sessionID { pendingImageBytes -= data.count }
                }
            }
        }
    }
    private func addImage(_ data: Data) async {
        guard let key, isUnlocked, !isBusy else { return }
        guard data.count <= SecureShelfStorage.maximumFileBytes else { message = SecureShelfError.tooLarge.localizedDescription; return }
        let ticket = sessionID
        isBusy = true
        defer { if ticket == sessionID { isBusy = false; touch(); drainDrops(); drainProviders() } }
        do {
            let staged = try await io.stageImage(data, name: L10n.tr("Görsel") + ".png", key: key)
            defer { storage.discard(staged) }
            try Task.checkCancellation()
            guard isUnlocked, ticket == sessionID else { return }
            try storage.commit(staged)
            entries.insert(staged.entry, at: 0)
            changedDuringReload?.insert(staged.entry.id)
        } catch { if ticket == sessionID { message = error.localizedDescription } }
    }

    // Dependency-free sessions exercise the same encrypted storage in tests, without prompting the user.
    #if DEBUG
    func simulatePendingAuthenticationForTesting() { isBusy = true }
    func openForTesting(key: SymmetricKey) throws {
        try storage.prepare(key: key)
        let loaded = try storage.listing(key: key)
        entries = loaded.entries
        unreadableRecords = loaded.issues
        self.key = key
        isUnlocked = true
        touch()
    }
    #endif
}
