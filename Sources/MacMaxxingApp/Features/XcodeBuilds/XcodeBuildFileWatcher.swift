import CoreServices
import Foundation

/// What the file watcher reports. Manifests are parsed on the watcher's queue, never on the main thread.
enum XcodeBuildFileEvent: Equatable, Sendable {
    case activity(folder: String)
    case manifest(folder: String, records: [XcodeBuildRecord])
}

/// Watches one DerivedData root with FSEvents (kernel notifications, coalesced; no polling).
/// Only the build system's working directory and the log manifest are interesting; the rest is dropped
/// on the watcher queue so the main thread is woken at most once per coalescing interval.
final class XcodeBuildFileWatcher: @unchecked Sendable {
    static let latency: TimeInterval = 1.0

    private let rootPath: String
    private let handler: @Sendable ([XcodeBuildFileEvent]) -> Void
    private let queue = DispatchQueue(label: "MacMaxxing.XcodeBuildFileWatcher", qos: .utility)
    private var stream: FSEventStreamRef?

    init(root: URL, handler: @escaping @Sendable ([XcodeBuildFileEvent]) -> Void) {
        rootPath = root.resolvingSymlinksInPath().path
        self.handler = handler
    }

    deinit { stop() }

    var isRunning: Bool { stream != nil }

    /// Returns false when the folder does not exist or the stream cannot start.
    @discardableResult
    func start() -> Bool {
        guard stream == nil, FileManager.default.fileExists(atPath: rootPath) else { return false }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                           | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(
            nil, { _, info, count, paths, _, _ in
                guard let info else { return }
                let watcher = Unmanaged<XcodeBuildFileWatcher>.fromOpaque(info).takeUnretainedValue()
                let list = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
                watcher.process(Array(list.prefix(count)))
            },
            &context, [rootPath] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            Self.latency, flags) else { return false }
        FSEventStreamSetDispatchQueue(created, queue)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        stream = created
        return true
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    private func process(_ paths: [String]) {
        var activity: [String] = []
        var manifests: [String] = []
        for path in paths {
            switch XcodeBuildPaths.classify(path: path, root: rootPath) {
            case .activity(let folder)?: if !activity.contains(folder) { activity.append(folder) }
            case .manifest(let folder)?: if !manifests.contains(folder) { manifests.append(folder) }
            case nil: break
            }
        }
        var events: [XcodeBuildFileEvent] = activity.map { .activity(folder: $0) }
        for folder in manifests {
            events.append(.manifest(folder: folder, records: Self.readManifest(root: rootPath, folder: folder)))
        }
        if !events.isEmpty { handler(events) }
    }

    static func manifestURL(root: String, folder: String) -> URL {
        URL(fileURLWithPath: root, isDirectory: true).appendingPathComponent(folder)
            .appendingPathComponent("Logs/Build/LogStoreManifest.plist")
    }

    static func readManifest(root: String, folder: String) -> [XcodeBuildRecord] {
        guard let data = try? Data(contentsOf: manifestURL(root: root, folder: folder)) else { return [] }
        return XcodeBuildManifest.parse(data)
    }

    /// Every log id that exists right now (read-only); blocking, call it off the main thread.
    static func existingLogIDs(root: URL) -> Set<String> {
        let path = root.resolvingSymlinksInPath().path
        guard let folders = try? FileManager.default.contentsOfDirectory(atPath: path) else { return [] }
        var ids = Set<String>()
        for folder in folders { ids.formUnion(readManifest(root: path, folder: folder).map(\.id)) }
        return ids
    }
}
