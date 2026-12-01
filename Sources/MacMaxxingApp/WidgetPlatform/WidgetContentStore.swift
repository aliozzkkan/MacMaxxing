import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetFoundation

/// Content a capability or the host lends a package view by handle.
enum WidgetContent {
    case image(NSImage)
    case file(URL)
    case text(String)
}

/// Who a handle belongs to. Revoking the owner invalidates every handle it registered: an
/// instance when it is removed, a capability when its data goes away (for example the secure
/// vault locking).
enum WidgetContentOwner: Hashable {
    case instance(WidgetInstanceID)
    case capability(String)
}

/// Keeps images, files and secure text on the host side; package state only carries the
/// `"h_<uuid>"` handle. Images are kept within `imageBudgetBytes` and all entries within
/// `maximumEntries`, evicting the least recently used first. Views resolve through
/// `resolver(for:capabilities:)`, which only sees the instance's own handles and those of the
/// capabilities it declares.
@MainActor
final class WidgetContentStore: WidgetContentEditing {
    static let imageBudgetBytes = 64 * 1_024 * 1_024
    static let maximumEntries = 2_000
    static let handlePrefix = "h_"

    private struct Entry {
        let content: WidgetContent
        let owner: WidgetContentOwner
        let imageBytes: Int
        var lastUse: UInt64
    }

    private let imageBudgetBytes: Int
    private let maximumEntries: Int
    private var entries: [String: Entry] = [:]
    private var imageBytes = 0
    private var useCounter: UInt64 = 0

    init(imageBudgetBytes: Int = WidgetContentStore.imageBudgetBytes, maximumEntries: Int = WidgetContentStore.maximumEntries) {
        self.imageBudgetBytes = imageBudgetBytes
        self.maximumEntries = maximumEntries
    }

    /// What one instance's views may resolve: handles it owns and handles registered by the
    /// capabilities it declares. Another package's handles resolve to nothing.
    func resolver(for instance: WidgetInstanceID, capabilities: Set<String>) -> any WidgetContentResolving {
        ScopedWidgetContentResolver(store: self, instance: instance, capabilities: capabilities)
    }

    func owner(of handle: String) -> WidgetContentOwner? {
        entries[handle]?.owner
    }

    /// Stores `content` for `owner` and returns its handle.
    func register(_ content: WidgetContent, owner: WidgetContentOwner) -> String {
        let handle = Self.handlePrefix + UUID().uuidString
        let bytes: Int
        if case .image(let image) = content { bytes = Self.estimatedBytes(of: image) } else { bytes = 0 }
        entries[handle] = Entry(content: content, owner: owner, imageBytes: bytes, lastUse: nextUse())
        imageBytes += bytes
        evictImagesOverBudget(keeping: handle)
        evictEntriesOverLimit(keeping: handle)
        return handle
    }

    /// Invalidates every handle `owner` registered.
    func revoke(owner: WidgetContentOwner) {
        for (handle, entry) in entries where entry.owner == owner {
            remove(handle, entry)
        }
    }

    func image(for handle: String) -> NSImage? {
        guard case .image(let image)? = touch(handle) else { return nil }
        return image
    }

    func fileURL(for handle: String) -> URL? {
        guard case .file(let url)? = touch(handle) else { return nil }
        return url
    }

    func text(for handle: String) -> String? {
        guard case .text(let text)? = touch(handle) else { return nil }
        return text
    }

    /// Replaces the text behind a text handle (a package's text editor part). Other kinds are refused.
    @discardableResult
    func setText(_ text: String, for handle: String) -> Bool {
        guard var entry = entries[handle], case .text = entry.content else { return false }
        entry = Entry(content: .text(text), owner: entry.owner, imageBytes: 0, lastUse: nextUse())
        entries[handle] = entry
        return true
    }

    private func touch(_ handle: String) -> WidgetContent? {
        guard var entry = entries[handle] else { return nil }
        entry.lastUse = nextUse()
        entries[handle] = entry
        return entry.content
    }

    private func nextUse() -> UInt64 {
        useCounter &+= 1
        return useCounter
    }

    private func remove(_ handle: String, _ entry: Entry) {
        entries[handle] = nil
        imageBytes -= entry.imageBytes
    }

    /// Drops least recently used images until the total fits. The image just registered is kept
    /// even when it alone exceeds the budget, so a handle is always valid right after `register`.
    private func evictImagesOverBudget(keeping kept: String) {
        guard imageBytes > imageBudgetBytes else { return }
        let candidates = entries
            .filter { $0.key != kept && $0.value.imageBytes > 0 }
            .sorted { $0.value.lastUse < $1.value.lastUse }
        for (handle, entry) in candidates {
            guard imageBytes > imageBudgetBytes else { return }
            remove(handle, entry)
        }
    }

    private func evictEntriesOverLimit(keeping kept: String) {
        let excess = entries.count - maximumEntries
        guard excess > 0 else { return }
        let oldest = entries.filter { $0.key != kept }.sorted { $0.value.lastUse < $1.value.lastUse }.prefix(excess)
        for (handle, entry) in oldest { remove(handle, entry) }
    }

    /// A copy of `image` no larger than `maxSide` points a side (a tile thumbnail never needs the
    /// full bitmap, and a full-size screenshot would eat the shared image budget).
    static func downscaled(_ image: NSImage, maxSide: CGFloat) -> NSImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide, longest > 0 else { return image }
        let scale = maxSide / longest
        let target = NSSize(width: max(1, (image.size.width * scale).rounded()), height: max(1, (image.size.height * scale).rounded()))
        // Drawn eagerly into a bitmap so the copy does not keep the full-size original alive.
        let copy = NSImage(size: target)
        copy.lockFocus()
        image.draw(in: NSRect(origin: .zero, size: target), from: .zero, operation: .copy, fraction: 1)
        copy.unlockFocus()
        return copy
    }

    /// Decoded size: every bitmap representation at 4 bytes per pixel, or the point size when
    /// the image has no pixel representation yet.
    private static func estimatedBytes(of image: NSImage) -> Int {
        let pixels = image.representations.reduce(0) { $0 + max(0, $1.pixelsWide) * max(0, $1.pixelsHigh) }
        if pixels > 0 { return pixels * 4 }
        return max(1, Int(image.size.width * image.size.height) * 4)
    }
}

/// `WidgetContentStore` as one instance sees it.
@MainActor
private final class ScopedWidgetContentResolver: WidgetContentEditing {
    private let store: WidgetContentStore
    private let instance: WidgetInstanceID
    private let capabilities: Set<String>

    init(store: WidgetContentStore, instance: WidgetInstanceID, capabilities: Set<String>) {
        self.store = store
        self.instance = instance
        self.capabilities = capabilities
    }

    private func allows(_ handle: String) -> Bool {
        switch store.owner(of: handle) {
        case .instance(let owner)?: return owner == instance
        case .capability(let name)?: return capabilities.contains(name)
        case nil: return false
        }
    }

    func image(for handle: String) -> NSImage? { allows(handle) ? store.image(for: handle) : nil }
    func fileURL(for handle: String) -> URL? { allows(handle) ? store.fileURL(for: handle) : nil }
    func text(for handle: String) -> String? { allows(handle) ? store.text(for: handle) : nil }
    func setText(_ text: String, for handle: String) -> Bool { allows(handle) && store.setText(text, for: handle) }
}
