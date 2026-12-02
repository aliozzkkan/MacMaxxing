import AppKit
import Combine
import CryptoKit
import Foundation
import MacMaxxingCore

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
