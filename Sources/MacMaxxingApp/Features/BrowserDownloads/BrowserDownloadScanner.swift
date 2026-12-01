import Foundation

enum BrowserDownloadKind: Equatable, Sendable {
    case safari, chromium, firefox, opera
}

/// A download that is still in progress. `key` is the temporary file name (never a full path).
struct BrowserDownloadEntry: Equatable, Sendable {
    var key: String
    var finalName: String
    var kind: BrowserDownloadKind
    var bytes: Int64
    var total: Int64?
    var modified: Date

    /// 0...1 when the total size is known; nil otherwise.
    var progress: Double? {
        guard let total, total > 0 else { return nil }
        return min(max(Double(bytes) / Double(total), 0), 1)
    }
}

struct BrowserDownloadScan: Equatable, Sendable {
    var entries: [BrowserDownloadEntry] = []
    /// Every visible file name in the folder; used to tell "finished" from "cancelled".
    var names: Set<String> = []
}

/// Reads a Downloads folder listing and recognises in-progress browser downloads.
/// Only file names, sizes and (for Safari) the two progress numbers are read; URLs are never touched.
enum BrowserDownloadScanner {
    static let maxAge: TimeInterval = 24 * 60 * 60
    static let displayLength = 28

    /// Maps a temporary file name to its browser family and the final file name.
    static func classify(fileName: String) -> (kind: BrowserDownloadKind, finalName: String)? {
        guard !fileName.hasPrefix(".") else { return nil }
        let suffixes: [(String, BrowserDownloadKind)] = [
            (".download", .safari), (".crdownload", .chromium), (".part", .firefox), (".opdownload", .opera)
        ]
        let lower = fileName.lowercased()
        for (suffix, kind) in suffixes where lower.hasSuffix(suffix) {
            let finalName = String(fileName.dropLast(suffix.count))
            guard !finalName.isEmpty else { return nil }
            return (kind, finalName)
        }
        return nil
    }

    /// Safari keeps the numbers in `Info.plist` inside the `.download` bundle.
    static func parseSafariInfo(_ data: Data) -> (bytes: Int64, total: Int64)? {
        guard let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = object as? [String: Any] else { return nil }
        let bytes = (dict["DownloadEntryProgressBytesSoFar"] as? NSNumber)?.int64Value
        let total = (dict["DownloadEntryProgressTotalToLoad"] as? NSNumber)?.int64Value
        guard bytes != nil || total != nil else { return nil }
        return (max(bytes ?? 0, 0), max(total ?? 0, 0))
    }

    /// Middle ellipsis so both the start and the extension stay visible.
    static func displayName(_ name: String, maxLength: Int = displayLength) -> String {
        guard name.count > maxLength, maxLength > 3 else { return name }
        let keep = maxLength - 1
        let head = (keep + 1) / 2
        let tail = keep - head
        return String(name.prefix(head)) + "…" + String(name.suffix(tail))
    }

    /// True when the final file exists, also as the browsers' "name (2).ext" variant.
    static func finalFileExists(_ finalName: String, in names: Set<String>) -> Bool {
        if names.contains(finalName) { return true }
        let ns = finalName as NSString
        let ext = ns.pathExtension
        let base = ext.isEmpty ? finalName : ns.deletingPathExtension
        let suffix = ext.isEmpty ? ")" : ").\(ext)"
        let prefix = base + " ("
        for name in names where name.hasPrefix(prefix) && name.hasSuffix(suffix) {
            let middle = name.dropFirst(prefix.count).dropLast(suffix.count)
            if !middle.isEmpty, middle.allSatisfy(\.isNumber) { return true }
        }
        return false
    }

    /// Blocking; call it off the main thread.
    static func scan(directory: URL, now: Date = Date(), maxAge: TimeInterval = maxAge,
                     fileManager: FileManager = .default) -> BrowserDownloadScan {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return BrowserDownloadScan() }
        var result = BrowserDownloadScan()
        for url in urls {
            let name = url.lastPathComponent
            result.names.insert(name)
            guard let info = classify(fileName: name) else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let modified = values?.contentModificationDate ?? now
            guard now.timeIntervalSince(modified) <= maxAge else { continue }
            var bytes = Int64(values?.fileSize ?? 0)
            var total: Int64?
            if info.kind == .safari {
                let plist = url.appendingPathComponent("Info.plist")
                guard let data = try? Data(contentsOf: plist, options: .mappedIfSafe),
                      let parsed = parseSafariInfo(data) else { continue }
                bytes = parsed.bytes
                total = parsed.total > 0 ? parsed.total : nil
            }
            result.entries.append(BrowserDownloadEntry(
                key: name, finalName: info.finalName, kind: info.kind, bytes: bytes, total: total, modified: modified))
        }
        result.entries.sort { $0.key < $1.key }
        return result
    }
}

struct BrowserDownloadFinished: Equatable {
    var key: String
    var finalName: String
}

/// Remembers what was in progress and decides what finished. A temp file that vanishes counts as
/// finished only when the final file shows up; otherwise it was cancelled and ends silently.
struct BrowserDownloadTracker {
    private(set) var known: [String: BrowserDownloadEntry] = [:]

    struct Result: Equatable {
        var active: [BrowserDownloadEntry]
        var finished: [BrowserDownloadFinished]
        var cancelled: [String]
    }

    mutating func update(with scan: BrowserDownloadScan) -> Result {
        let currentKeys = Set(scan.entries.map(\.key))
        var finished: [BrowserDownloadFinished] = []
        var cancelled: [String] = []
        for (key, entry) in known.sorted(by: { $0.key < $1.key }) where !currentKeys.contains(key) {
            if BrowserDownloadScanner.finalFileExists(entry.finalName, in: scan.names) {
                finished.append(BrowserDownloadFinished(key: key, finalName: entry.finalName))
            } else {
                cancelled.append(key)
            }
        }
        known = Dictionary(uniqueKeysWithValues: scan.entries.map { ($0.key, $0) })
        return Result(active: scan.entries, finished: finished, cancelled: cancelled)
    }

    mutating func reset() { known = [:] }
}
