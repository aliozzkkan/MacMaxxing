import AppKit
import Foundation
import MacMaxxingCore

struct InstalledAppRow: Identifiable, Equatable {
    var app: UninstallableApp
    var protection: UninstallProtectionReason?
    var size: Int64?
    var lastUsed: Date?
    var id: String { app.path }
}

@MainActor
final class AppUninstallerModel: ObservableObject {
    enum Tab: Hashable { case apps, caches }

    @Published var tab: Tab = .apps
    @Published var search = ""
    @Published private(set) var rows: [InstalledAppRow] = []
    @Published private(set) var listLoading = false
    @Published private(set) var selectedID: String?
    @Published private(set) var leftovers: [LeftoverItem] = []
    @Published private(set) var scanning = false
    @Published var includeApp = true
    @Published var selection: Set<String> = []
    @Published private(set) var appSize: Int64?
    @Published private(set) var busy = false
    @Published var summary: RemovalSummary?
    @Published var dropRejected = false

    @Published private(set) var cacheEntries: [CacheFolderEntry] = []
    @Published private(set) var cachesLoading = false
    @Published var cacheSelection: Set<String> = []
    @Published var cacheSummary: RemovalSummary?

    private let makePolicy: () -> AppUninstallPolicy
    private let recycler: TrashRecycler
    private let loadApps: @Sendable () -> [UninstallableApp]
    private let readApp: @Sendable (String) -> UninstallableApp?
    private var scanTask: Task<Void, Never>?
    private var cacheTask: Task<Void, Never>?
    /// Replaced in tests; the default shows the themed confirmation alert.
    var confirm: (String, String) -> Bool = { AppUninstallerAlerts.confirm(title: $0, message: $1) }

    init(makePolicy: @escaping () -> AppUninstallPolicy = { AppUninstallerSystem.makePolicy() },
         recycler: TrashRecycler = WorkspaceTrashRecycler(),
         loadApps: @escaping @Sendable () -> [UninstallableApp] = { AppUninstallerSystem.installedApps() },
         readApp: @escaping @Sendable (String) -> UninstallableApp? = { AppUninstallerSystem.readApp(at: $0) }) {
        self.makePolicy = makePolicy
        self.recycler = recycler
        self.loadApps = loadApps
        self.readApp = readApp
    }

    // MARK: Derived

    var selectedRow: InstalledAppRow? { rows.first { $0.id == selectedID } }

    var filteredRows: [InstalledAppRow] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return rows }
        return rows.filter { $0.app.name.localizedCaseInsensitiveContains(query) || $0.app.bundleID.localizedCaseInsensitiveContains(query) }
    }

    var groupedLeftovers: [(category: LeftoverCategory, items: [LeftoverItem])] {
        LeftoverCategory.allCases.compactMap { category in
            let items = leftovers.filter { $0.category == category }
            return items.isEmpty ? nil : (category, items)
        }
    }

    var selectedItems: [LeftoverItem] { leftovers.filter { selection.contains($0.path) } }

    var totalSelectedBytes: Int64 {
        AppUninstallerFormat.total(selectedItems, extra: includeApp ? appSize : nil)
    }

    var canRemove: Bool {
        guard let row = selectedRow, row.protection == nil, !busy, !scanning else { return false }
        return (includeApp ? 1 : 0) + selection.count > 0
    }

    var selectedCaches: [CacheFolderEntry] { cacheEntries.filter { cacheSelection.contains($0.path) } }
    var cacheTotalBytes: Int64 { selectedCaches.reduce(0) { $0 + ($1.size ?? 0) } }
    var canRemoveCaches: Bool { !busy && !cacheSelection.isEmpty }

    // MARK: Loading the app list

    func loadAppList() {
        guard !listLoading else { return }
        listLoading = true
        let loader = loadApps
        let policy = makePolicy()
        Task { [weak self] in
            let apps = await Task.detached(priority: .userInitiated) { () -> [InstalledAppRow] in
                loader().map { InstalledAppRow(app: $0, protection: policy.protectionReason(for: $0)) }
            }.value
            guard let self else { return }
            self.rows = apps
            self.listLoading = false
        }
    }

    /// Lazy per-row details (size and last used); cancelled automatically when the row scrolls away.
    func loadMeta(for id: String) async {
        guard let row = rows.first(where: { $0.id == id }), row.size == nil else { return }
        let path = row.app.path
        let meta = await Task.detached(priority: .utility) { () -> (Int64?, Date?) in
            let size = RealLeftoverFileSystem().size(of: path, isCancelled: { Task.isCancelled })
            return (size, size == nil ? nil : AppUninstallerSystem.lastUsed(at: path))
        }.value
        guard !Task.isCancelled, let index = rows.firstIndex(where: { $0.id == id }) else { return }
        rows[index].size = meta.0
        rows[index].lastUsed = meta.1
    }

    // MARK: Selecting an app

    func select(_ id: String) {
        guard let row = rows.first(where: { $0.id == id }) else { return }
        beginScan(row.app, protection: row.protection, knownSize: row.size)
    }

    /// An `.app` dropped onto the window. Returns false when it is not a readable bundle.
    @discardableResult
    func open(droppedURL url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        guard let app = readApp(path) else { dropRejected = true; return false }
        dropRejected = false
        let policy = makePolicy()
        var row = InstalledAppRow(app: app, protection: policy.protectionReason(for: app))
        if let index = rows.firstIndex(where: { $0.id == row.id }) {
            row.size = rows[index].size
            row.lastUsed = rows[index].lastUsed
            rows[index] = row
        } else {
            rows.append(row)
            rows.sort { $0.app.name.localizedCaseInsensitiveCompare($1.app.name) == .orderedAscending }
        }
        search = ""
        beginScan(app, protection: row.protection, knownSize: row.size)
        return true
    }

    private func beginScan(_ app: UninstallableApp, protection: UninstallProtectionReason?, knownSize: Int64?) {
        scanTask?.cancel()
        selectedID = app.path
        summary = nil
        leftovers = []
        selection = []
        includeApp = true
        appSize = knownSize
        guard protection == nil else { scanning = false; return }
        scanning = true
        let policy = makePolicy()
        scanTask = Task { [weak self] in
            let scanner = AppLeftoverScanner(policy: policy)
            let found = await Task.detached(priority: .userInitiated) { scanner.scan(app) }.value
            guard !Task.isCancelled, let self, self.selectedID == app.path else { return }
            self.leftovers = found
            self.selection = Set(found.filter(\.isSelectedByDefault).map(\.path))
            self.scanning = false
            await self.measure(app: app, items: found, needsAppSize: knownSize == nil, policy: policy)
        }
    }

    private func measure(app: UninstallableApp, items: [LeftoverItem], needsAppSize: Bool, policy: AppUninstallPolicy) async {
        if needsAppSize {
            let size = await Task.detached(priority: .utility) {
                policy.fileSystem.size(of: app.path, isCancelled: { Task.isCancelled })
            }.value
            guard !Task.isCancelled, selectedID == app.path else { return }
            appSize = size
        }
        for item in items {
            let size = await Task.detached(priority: .utility) {
                policy.fileSystem.size(of: item.path, isCancelled: { Task.isCancelled })
            }.value
            guard !Task.isCancelled, selectedID == app.path,
                  let index = leftovers.firstIndex(where: { $0.path == item.path }) else { return }
            leftovers[index].size = size ?? 0
        }
    }

    func toggle(_ item: LeftoverItem) {
        if selection.contains(item.path) { selection.remove(item.path) } else { selection.insert(item.path) }
    }

    // MARK: Removing

    func confirmAndRemoveApp() async {
        guard canRemove, let row = selectedRow else { return }
        let items = selectedItems
        let paths = (includeApp ? [row.app.path] : []) + items.map(\.path)
        guard confirm(L10n.tr("Çöp Sepeti'ne taşınsın mı?"),
                      RemovalConfirmationText.message(paths: paths, totalBytes: totalSelectedBytes)) else { return }
        busy = true
        let service = AppRemovalService(policy: makePolicy(), recycler: recycler, readApp: readApp)
        let outcome = await service.removeApp(row.app, includeApp: includeApp, items: items, appSize: appSize)
        busy = false
        summary = RemovalSummary.make(from: outcome)
        if outcome.moved.contains(where: { $0.path == row.app.path }) {
            rows.removeAll { $0.id == row.id }
        }
        let movedPaths = Set(outcome.moved.map(\.path))
        leftovers.removeAll { movedPaths.contains($0.path) }
        selection.subtract(movedPaths)
    }

    func dismissSummary() {
        summary = nil
        if selectedRow == nil { selectedID = nil; leftovers = []; selection = [] }
    }

    // MARK: Cache and logs tab

    func loadCaches() {
        cacheTask?.cancel()
        cachesLoading = true
        cacheSummary = nil
        let policy = makePolicy()
        let loader = loadApps
        let known = rows.map(\.app)
        cacheTask = Task { [weak self] in
            let scanner = CacheFolderScanner(policy: policy)
            let entries = await Task.detached(priority: .userInitiated) { () -> [CacheFolderEntry] in
                scanner.scan(apps: known.isEmpty ? loader() : known)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.cacheEntries = entries
            self.cacheSelection = []
            self.cachesLoading = false
            for entry in entries {
                let size = await Task.detached(priority: .utility) {
                    policy.fileSystem.size(of: entry.path, isCancelled: { Task.isCancelled })
                }.value
                guard !Task.isCancelled, let index = self.cacheEntries.firstIndex(where: { $0.path == entry.path }) else { return }
                self.cacheEntries[index].size = size ?? 0
                self.cacheEntries.sort { ($0.size ?? -1) > ($1.size ?? -1) }
            }
        }
    }

    func toggleCache(_ entry: CacheFolderEntry) {
        if cacheSelection.contains(entry.path) { cacheSelection.remove(entry.path) } else { cacheSelection.insert(entry.path) }
    }

    func isCacheOwnerRunning(_ entry: CacheFolderEntry) -> Bool {
        let running = Set(makePolicy().runningApps().compactMap(\.bundleID))
        return running.contains(entry.name) || (entry.ownerBundleID.map(running.contains) ?? false)
    }

    func confirmAndRemoveCaches() async {
        guard canRemoveCaches else { return }
        let entries = selectedCaches
        guard confirm(L10n.tr("Çöp Sepeti'ne taşınsın mı?"),
                      RemovalConfirmationText.message(paths: entries.map(\.path), totalBytes: cacheTotalBytes)
                      + "\n\n" + L10n.tr("Uygulamalar önbelleği yeniden oluşturur; ilk açılışta biraz yavaş başlayabilirler.")) else { return }
        busy = true
        let policy = makePolicy()
        let service = AppRemovalService(policy: policy, recycler: recycler)
        let outcome = await service.removeCaches(entries, scanner: CacheFolderScanner(policy: policy))
        busy = false
        cacheSummary = RemovalSummary.make(from: outcome)
        let moved = Set(outcome.moved.map(\.path))
        cacheEntries.removeAll { moved.contains($0.path) }
        cacheSelection.subtract(moved)
    }

    func cancelWork() {
        scanTask?.cancel()
        cacheTask?.cancel()
    }
}

extension AppUninstallerModel {
    /// Puts the model in a fixed state without touching the disk (render tests).
    func seed(rows: [InstalledAppRow] = [], listLoading: Bool = false, selectedID: String? = nil,
              leftovers: [LeftoverItem] = [], scanning: Bool = false, appSize: Int64? = nil,
              cacheEntries: [CacheFolderEntry] = [], cachesLoading: Bool = false) {
        self.rows = rows
        self.listLoading = listLoading
        self.selectedID = selectedID
        self.leftovers = leftovers
        self.selection = Set(leftovers.filter(\.isSelectedByDefault).map(\.path))
        self.scanning = scanning
        self.appSize = appSize
        self.cacheEntries = cacheEntries
        self.cachesLoading = cachesLoading
    }
}

@MainActor
enum AppUninstallerAlerts {
    static func confirm(title: String, message: String) -> Bool {
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: L10n.tr("Çöp Sepeti'ne taşı"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
