import CoreServices
import Foundation

/// Watches a folder tree with FSEvents and reports a burst of changes as a single callback
/// once `debounce` has passed without further events.
final class WidgetFolderWatcher: @unchecked Sendable {
    private let url: URL
    private let debounce: TimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "MacMaxxing.widget-folder-watcher")
    private let lock = NSLock()
    private var stream: FSEventStreamRef?
    private var pending: DispatchWorkItem?

    init(url: URL, debounce: Duration = .milliseconds(300), onChange: @escaping @Sendable () -> Void) {
        self.url = url
        let parts = debounce.components
        self.debounce = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        self.onChange = onChange
    }

    func start() {
        lock.lock()
        defer { lock.unlock() }
        guard stream == nil else { return }
        // The stream retains the watcher until `stop()` invalidates it.
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<WidgetFolderWatcher>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                guard let info else { return }
                Unmanaged<WidgetFolderWatcher>.fromOpaque(info).release()
            },
            copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<WidgetFolderWatcher>.fromOpaque(info).takeUnretainedValue().noteChange()
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(
            nil, callback, &context, [url.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, flags
        ) else { return }
        FSEventStreamSetDispatchQueue(created, queue)
        FSEventStreamStart(created)
        stream = created
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        pending?.cancel()
        pending = nil
        guard let current = stream else { return }
        FSEventStreamStop(current)
        FSEventStreamInvalidate(current)
        FSEventStreamRelease(current)
        stream = nil
    }

    private func noteChange() {
        lock.lock()
        defer { lock.unlock() }
        guard stream != nil else { return }
        pending?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.fire() }
        pending = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    private func fire() {
        lock.lock()
        let active = stream != nil
        pending = nil
        lock.unlock()
        if active { onChange() }
    }
}
