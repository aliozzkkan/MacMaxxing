import Foundation
import MacMaxxingCore

@MainActor
final class FileShelfStore {
    private struct PersistedItem: Codable, Equatable {
        let name: String
        let path: String
        let kind: FileShelfItemKind?
    }

    private enum Keys {
        static let items = "fileShelfItems"
    }

    private let persistence: PreferenceCollectionStore<PersistedItem>
    private(set) var items: [FileShelfItem]

    init(defaults: UserDefaults = AppPreferences.shared, recoveryDirectory: URL? = nil,
         reportRecovery: ((URL?, String?) -> Void)? = nil) {
        let report: ((PreferenceCollectionStore<PersistedItem>.Issue) -> Void)? = reportRecovery.map { callback in
            { issue in
                switch issue {
                case .damaged(let url, let error): callback(url, error)
                case .saveFailed(let error): callback(nil, error)
                }
            }
        }
        self.persistence = PreferenceCollectionStore(key: Keys.items, title: L10n.tr("Dosya Rafı"),
            defaults: defaults, recoveryDirectory: recoveryDirectory, report: report)
        self.items = Self.loadItems(persistence.load())
    }

    func add(urls: [URL]) {
        for url in urls {
            let item = FileShelfItem(name: url.lastPathComponent, path: url.path)
            if !items.contains(item) {
                items.append(item)
            }
        }
        items = Array(items.suffix(FileShelfSnapshot.maximumItemCount))
        persist()
    }

    func add(text: String) {
        let value = String(text.prefix(10_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let isLink = URLComponents(string: value).map { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil } ?? false
        let name = isLink ? (URL(string: value)?.host ?? value) : String(value.prefix(70)).replacingOccurrences(of: "\n", with: " ")
        let item = FileShelfItem(name: name, path: value, kind: isLink ? .link : .text)
        items.removeAll { $0.kind == item.kind && $0.path == item.path }
        items.append(item)
        items = Array(items.suffix(FileShelfSnapshot.maximumItemCount))
        persist()
    }

    func item(path: String) -> FileShelfItem? { items.first { $0.path == path } }

    /// Replaces the entry stored under `path` at the same position (rename). A different entry that
    /// already uses the new identity is dropped so the shelf never lists the same item twice.
    @discardableResult
    func replace(path: String, with replacement: FileShelfItem) -> Bool {
        guard let index = items.firstIndex(where: { $0.path == path }) else { return false }
        items[index] = replacement
        var seen = Set<String>()
        items = items.enumerated().filter { offset, entry in
            let key = "\(entry.kind.rawValue)|\(entry.path)"
            if offset == index { seen.insert(key); return true }
            return !(key == "\(replacement.kind.rawValue)|\(replacement.path)") && seen.insert(key).inserted
        }.map(\.element)
        persist()
        return true
    }

    func clear() {
        guard persistence.clear() else { return }
        items.removeAll()
    }

    @discardableResult
    func remove(path: String) -> Bool {
        let previousCount = items.count
        items.removeAll { $0.path == path }
        guard items.count != previousCount else { return false }
        persist()
        return true
    }

    func snapshot() -> FileShelfSnapshot {
        return FileShelfSnapshot(items: items)
    }

    private func persist() {
        let persistedItems = items.map { PersistedItem(name: $0.name, path: $0.path, kind: $0.kind) }
        persistence.save(persistedItems)
    }

    private static func loadItems(_ persistedItems: [PersistedItem]) -> [FileShelfItem] {
        var items: [FileShelfItem] = []
        for persistedItem in persistedItems {
            let item = FileShelfItem(name: persistedItem.name, path: persistedItem.path, kind: persistedItem.kind ?? .file)
            if !items.contains(item) {
                items.append(item)
            }
        }
        return Array(items.suffix(FileShelfSnapshot.maximumItemCount))
    }
}
