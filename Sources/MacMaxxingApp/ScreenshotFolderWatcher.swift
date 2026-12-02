import Foundation

/// Ekran görüntüsü klasörünü `DispatchSource` ile izleyen tek paylaşılan izleyici. Geçmiş yoklayıcısı
/// (Raf) ve `screenshots.history` yeteneği aynı izleyiciyi kullanır; klasör değişince `signal`
/// tetiklenir. Klasör açılamazsa (izin yok vb.) 5 sn'lik yedek yoklama süresi geçerlidir; izleme
/// çalışıyorsa yedek süre 30 sn'dir.
// @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
final class ScreenshotFolderWatcher: @unchecked Sendable {
    static let shared = ScreenshotFolderWatcher()
    static let fallbackInterval: Duration = .seconds(5)
    static let watchedFallbackInterval: Duration = .seconds(30)
    static let debounce: DispatchTimeInterval = .milliseconds(250)

    let signal = ChangeSignal()

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "macmaxxing.screenshot-folder-watcher", qos: .utility)
    private let resolveDirectory: @Sendable () -> URL
    private var leases = 0
    private var source: DispatchSourceFileSystemObject?
    private var watchedPath: String?
    private var scopedAccess: URL?
    private var pendingFire: DispatchWorkItem?

    init(resolveDirectory: @escaping @Sendable () -> URL = { ScreenshotHistoryReader.screenshotDirectory() }) {
        self.resolveDirectory = resolveDirectory
    }

    var isWatching: Bool { lock.withLock { source != nil } }

    /// Bu süre kadar bir bekleme (değişiklik, uyanış ya da yedek süre ile erken biter).
    var fallbackInterval: Duration { isWatching ? Self.watchedFallbackInterval : Self.fallbackInterval }

    // @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
    final class Lease: @unchecked Sendable {
        private var release: (() -> Void)?
        init(release: @escaping () -> Void) { self.release = release }
        func end() { release?(); release = nil }
        deinit { end() }
    }

    /// İzlemeyi başlatır; son kiralama bırakılınca durur.
    func retain() -> Lease {
        let shouldStart: Bool = lock.withLock {
            leases += 1
            return leases == 1
        }
        if shouldStart { rearm() }
        return Lease { [weak self] in self?.releaseLease() }
    }

    /// Klasör ayarı değişmiş olabilir; izleme hedefini yeniden hesaplar.
    func rearm() {
        let directory = resolveDirectory()
        lock.withLock {
            guard leases > 0 else { return }
            if watchedPath == directory.standardizedFileURL.path, source != nil { return }
            teardownLocked()
            let scoped = ScreenshotFolderAccess.beginAccess(to: directory)
            let fd = open(directory.path, O_EVTONLY)
            guard fd >= 0 else {
                scoped?.stopAccessingSecurityScopedResource()
                watchedPath = nil
                return
            }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend],
                queue: queue
            )
            source.setEventHandler { [weak self] in self?.scheduleFire() }
            source.setCancelHandler { close(fd) }
            source.resume()
            self.source = source
            scopedAccess = scoped
            watchedPath = directory.standardizedFileURL.path
        }
    }

    private func releaseLease() {
        lock.withLock {
            leases = max(0, leases - 1)
            if leases == 0 { teardownLocked() }
        }
    }

    private func teardownLocked() {
        source?.cancel()
        source = nil
        watchedPath = nil
        pendingFire?.cancel()
        pendingFire = nil
        scopedAccess?.stopAccessingSecurityScopedResource()
        scopedAccess = nil
    }

    private func scheduleFire() {
        lock.withLock {
            pendingFire?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.signal.fire() }
            pendingFire = item
            queue.asyncAfter(deadline: .now() + Self.debounce, execute: item)
        }
    }

    /// Değişiklik, uyanış ya da yedek süre dolana kadar bekler. Uyandıktan sonra hedef klasörü
    /// yeniden kontrol eder (kullanıcı ekran görüntüsü konumunu değiştirmiş olabilir).
    func sleepUntilChange() async throws {
        try await signal.sleep(for: fallbackInterval, tolerance: .seconds(1))
        rearm()
    }
}
