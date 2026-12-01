import Foundation

/// Bir klasördeki değişiklikleri `DispatchSource` ile (olay güdümlü, yoklamasız) izler.
/// Klasör açılamazsa (ör. izin yok) sessizce `false` döner.
final class ClipboardDownloadsWatcher {
    private var source: DispatchSourceFileSystemObject?

    func start(directory: URL, handler: @escaping @Sendable () -> Void) -> Bool {
        guard source == nil else { return true }
        let fd = open(directory.path, O_EVTONLY)
        guard fd >= 0 else { return false }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        source.setEventHandler(handler: handler)
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        return true
    }

    func stop() {
        source?.cancel()
        source = nil
    }
}
