import AppKit
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

/// Raf öğesi için üretilmiş önizleme. `isFileIcon` true ise Finder simgesidir (gerçek önizleme yoktur).
struct IslandShelfThumbnail: @unchecked Sendable {
    let image: NSImage
    let isFileIcon: Bool
    let isVideo: Bool
}

/// Yol + değişiklik tarihi + boyuta göre önbellek anahtarı.
struct IslandShelfThumbnailKey: Hashable, Sendable {
    let path: String
    let modificationTime: Int64  // milisaniye
    let pixelSize: Int

    init(path: String, modificationDate: Date, pixelSize: Int) {
        self.path = path
        self.modificationTime = Int64((modificationDate.timeIntervalSince1970 * 1000).rounded())
        self.pixelSize = pixelSize
    }
}

/// En az kullanılanı çıkaran, sınırlı bellek içi önbellek.
final class BoundedLRUCache<Key: Hashable, Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Key: Value] = [:]
    private var order: [Key] = []
    let capacity: Int

    init(capacity: Int) { self.capacity = max(1, capacity) }

    var count: Int { lock.lock(); defer { lock.unlock() }; return storage.count }

    func value(for key: Key) -> Value? {
        lock.lock(); defer { lock.unlock() }
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    func set(_ value: Value, for key: Key) {
        lock.lock(); defer { lock.unlock() }
        storage[key] = value
        touch(key)
        while order.count > capacity {
            storage.removeValue(forKey: order.removeFirst())
        }
    }

    func removeAll() { lock.lock(); storage.removeAll(); order.removeAll(); lock.unlock() }

    private func touch(_ key: Key) {
        if let index = order.firstIndex(of: key) { order.remove(at: index) }
        order.append(key)
    }
}

/// QuickLookThumbnailing ile raf önizlemeleri üretir; ana aktörün dışında çalışır.
enum IslandShelfThumbnailLoader {
    static let pointSize: CGFloat = 44
    static let scale: CGFloat = 2
    static let cache = BoundedLRUCache<IslandShelfThumbnailKey, IslandShelfThumbnail>(capacity: 96)

    static func modificationDate(path: String) -> Date? {
        try? URL(fileURLWithPath: path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    static func key(path: String, modificationDate: Date) -> IslandShelfThumbnailKey {
        IslandShelfThumbnailKey(path: path, modificationDate: modificationDate, pixelSize: Int(pointSize * scale))
    }

    static func isVideo(path: String) -> Bool {
        let ext = URL(fileURLWithPath: path).pathExtension
        return UTType(filenameExtension: ext)?.conforms(to: .movie) ?? false
    }

    static func cached(path: String) -> IslandShelfThumbnail? {
        guard let modified = modificationDate(path: path) else { return nil }
        return cache.value(for: key(path: path, modificationDate: modified))
    }

    /// Dosya yoksa nil; aksi halde önizleme (başarısızsa Finder simgesi).
    static func load(path: String) async -> IslandShelfThumbnail? {
        guard let modified = modificationDate(path: path) else { return nil }
        let key = key(path: path, modificationDate: modified)
        if let hit = cache.value(for: key) { return hit }
        let result = await generate(path: path)
        cache.set(result, for: key)
        return result
    }

    private static func generate(path: String) async -> IslandShelfThumbnail {
        let url = URL(fileURLWithPath: path)
        let video = isVideo(path: path)
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: pointSize, height: pointSize),
            scale: scale, representationTypes: .thumbnail
        )
        if let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            let cg = representation.cgImage
            let image = NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
            return IslandShelfThumbnail(image: image, isFileIcon: false, isVideo: video)
        }
        return IslandShelfThumbnail(image: NSWorkspace.shared.icon(forFile: path), isFileIcon: true, isVideo: video)
    }
}

private struct IslandFileDropTargetedKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// Panel üzerinde dosya sürüklenirken true olur (bırakma sahibi panel).
    var islandFileDropTargeted: Bool {
        get { self[IslandFileDropTargetedKey.self] }
        set { self[IslandFileDropTargetedKey.self] = newValue }
    }
}
