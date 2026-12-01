import AppKit
import MacMaxxingCore
import SwiftUI

/// Spotlight lookup by display name: the home folder first, other mounted volumes in a second query. One query at a time; a new keystroke cancels the old one.
@MainActor
final class SpotlightFileSearch {
    static let budget: TimeInterval = 0.25
    private static let candidateCap = 400
    private var current: NSMetadataQuery?

    /// How long a lookup on other volumes may take; external disks answer in seconds, not milliseconds.
    static let otherVolumesBudget: TimeInterval = 6
    /// A slow lookup stops early once hits have arrived and no new one came for this long.
    static let otherVolumesSettle: TimeInterval = 0.6

    /// Every other mounted, visible volume (external and secondary disks), so projects kept outside
    /// the startup disk are found too. They are searched in a second, slower query: one query over
    /// home and an external disk together holds the home results back until the disk answers.
    static func otherVolumeScopes(home: String, volumes: [URL]? = nil) -> [String] {
        let mounted = volumes ?? FileManager.default.mountedVolumeURLs(
            includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        return mounted.map(\.path).filter { $0 != "/" && !home.hasPrefix($0 + "/") && $0 != home }.sorted()
    }

    func cancel() {
        current?.stop()
        current = nil
    }

    func search(term: String, home: String = NSHomeDirectory(), scopes: [String]? = nil,
                budget: TimeInterval = SpotlightFileSearch.budget,
                settleAfter: TimeInterval? = nil) async -> [FileMetadataItem] {
        cancel()
        let scopes = scopes ?? [home]
        guard !scopes.isEmpty else { return [] }
        let query = NSMetadataQuery()
        query.predicate = NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemDisplayNameKey, term)
        query.searchScopes = scopes
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemLastUsedDateKey, ascending: false)]
        current = query
        guard query.start() else { current = nil; return [] }
        let deadline = Date().addingTimeInterval(budget)
        var lastCount = 0
        var lastChange = Date()
        while query.isGathering, Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 20_000_000)
            guard let settleAfter else { continue }
            if query.resultCount != lastCount {
                lastCount = query.resultCount
                lastChange = Date()
            } else if lastCount > 0, Date().timeIntervalSince(lastChange) >= settleAfter {
                break
            }
        }
        query.disableUpdates()
        query.stop()
        // A newer keystroke replaced this query while it was gathering.
        guard current === query, !Task.isCancelled else { return [] }
        current = nil
        var items: [FileMetadataItem] = []
        for index in 0..<min(query.resultCount, Self.candidateCap) {
            guard let hit = query.result(at: index) as? NSMetadataItem,
                  let path = hit.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            items.append(FileMetadataItem(
                path: path,
                displayName: hit.value(forAttribute: NSMetadataItemDisplayNameKey) as? String
                    ?? (path as NSString).lastPathComponent,
                lastUsed: hit.value(forAttribute: NSMetadataItemLastUsedDateKey) as? Date,
                modified: hit.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date))
        }
        return items
    }
}

/// Command palette file search: `'name`, `f name`, or any query of three or more characters.
@MainActor
final class PaletteFilesFeature: AppFeature, PaletteQueryProvider {
    static let includeHiddenKey = "includeHidden"

    let id = "palette-files"
    var title: String { L10n.tr("Dosya arama") }
    var summary: String { L10n.tr("Komut paletinde dosya ve klasörleri adına göre bulur; Finder'da gösterir veya rafa ekler.") }
    let symbol = "doc.text.magnifyingglass"
    let category = FeatureCategory.productivity
    let defaultEnabled = true

    private var store: FeatureDefaults
    private var addToShelf: ([URL]) -> Void = { _ in }
    private let spotlight = SpotlightFileSearch()

    init(defaults: UserDefaults = .standard) {
        store = FeatureDefaults(featureID: "palette-files", defaults: defaults)
    }

    var paletteProvider: (any PaletteQueryProvider)? { self }

    func start(context: FeatureContext) {
        store = FeatureDefaults(featureID: id, defaults: context.defaults)
        addToShelf = context.addFilesToShelf
    }

    func stop() { spotlight.cancel() }

    var includesHiddenFiles: Bool { store.bool(Self.includeHiddenKey, default: false) }

    func setIncludesHiddenFiles(_ value: Bool) { store.set(value, for: Self.includeHiddenKey) }

    func results(for query: String) async -> [PaletteCommand] {
        guard let term = FileSearchRanker.term(from: query) else { return [] }
        let hits = await spotlight.search(term: term)
        guard !Task.isCancelled else { return [] }
        let ranked = FileSearchRanker.rank(hits, term: term, includeHidden: includesHiddenFiles)
        return ranked.map(command(for:))
    }

    /// Files on other mounted volumes, asked after the home results are already on screen.
    func followUpResults(for query: String) async -> [PaletteCommand] {
        guard let term = FileSearchRanker.term(from: query) else { return [] }
        let scopes = SpotlightFileSearch.otherVolumeScopes(home: NSHomeDirectory())
        guard !scopes.isEmpty else { return [] }
        let hits = await spotlight.search(term: term, scopes: scopes, budget: SpotlightFileSearch.otherVolumesBudget,
                                          settleAfter: SpotlightFileSearch.otherVolumesSettle)
        guard !Task.isCancelled else { return [] }
        let ranked = FileSearchRanker.rank(hits, term: term, includeHidden: includesHiddenFiles)
        return ranked.map(command(for:))
    }

    func command(for item: FileMetadataItem) -> PaletteCommand {
        let url = URL(fileURLWithPath: item.path)
        let parent = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        let icon = NSWorkspace.shared.icon(forFile: item.path)
        icon.size = NSSize(width: 32, height: 32)
        let add = addToShelf
        return PaletteCommand(
            id: "file-" + item.path, title: item.displayName, subtitle: parent, symbol: "doc",
            section: L10n.tr("Dosyalar"), icon: icon,
            secondaryAction: { NSWorkspace.shared.activateFileViewerSelecting([url]) },
            secondaryHint: L10n.tr("Finder'da göster"),
            contextActions: [
                PaletteContextAction(id: "shelf", title: L10n.tr("Rafa ekle"), symbol: "tray.and.arrow.down") { add([url]) },
                PaletteContextAction(id: "reveal", title: L10n.tr("Finder'da göster"), symbol: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            ],
            action: { NSWorkspace.shared.open(url) })
    }

    func settingsContent() -> AnyView? {
        AnyView(PaletteFilesSettingsView(feature: self))
    }
}

private struct PaletteFilesSettingsView: View {
    let feature: PaletteFilesFeature
    @State private var includeHidden = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("Tetikleyici: 3 veya daha fazla karakter yazın ya da ' veya f ile başlayın (örnek 'fatura). ↩ açar, ⌘↩ Finder'da gösterir."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            Toggle(L10n.tr("Gizli dosyaları dahil et"), isOn: $includeHidden)
                .toggleStyle(.switch).controlSize(.small)
                .onChange(of: includeHidden) { _, value in
                    feature.setIncludesHiddenFiles(value)
                }
        }
        .onAppear { includeHidden = feature.includesHiddenFiles }
    }
}
