import Foundation
import MacMaxxingCore

/// Directory metadata can block on iCloud, removable disks, or large folders.
/// Keep only one scan in flight and discard results from a stopped session.
@MainActor
final class ScreenshotHistoryPoller {
    private let read: @Sendable () -> ScreenshotHistorySnapshot
    private var timer: Timer?
    private let watcher: ScreenshotFolderWatcher?
    private var lease: ScreenshotFolderWatcher.Lease?
    private var watchTask: Task<Void, Never>?
    private var generation = UUID()
    private var isReading = false
    private var isInitial = true
    private var onSnapshot: ((ScreenshotHistorySnapshot, Bool) -> Void)?

    /// `watcher` verilirse klasör olay güdümlü izlenir (yedek yoklama izleyicinin süresiyle); verilmezse
    /// (testler) 2 sn'lik zamanlayıcı kullanılır.
    init(
        watcher: ScreenshotFolderWatcher? = nil,
        read: @escaping @Sendable () -> ScreenshotHistorySnapshot = { ScreenshotHistoryReader.read() }
    ) {
        self.watcher = watcher
        self.read = read
    }

    func start(onSnapshot: @escaping (ScreenshotHistorySnapshot, Bool) -> Void) {
        stop()
        self.onSnapshot = onSnapshot
        isInitial = true
        poll()
        if let watcher {
            lease = watcher.retain()
            watchTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await watcher.sleepUntilChange()
                    guard !Task.isCancelled else { return }
                    self?.poll()
                }
            }
        } else {
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
            timer?.tolerance = 0.5
        }
    }

    func stop() {
        generation = UUID()
        timer?.invalidate()
        timer = nil
        watchTask?.cancel()
        watchTask = nil
        lease?.end()
        lease = nil
        onSnapshot = nil
    }

    func poll() {
        guard onSnapshot != nil, !isReading else { return }
        isReading = true
        let ticket = generation
        let read = read
        Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { read() }.value
            guard let self else { return }
            self.isReading = false
            guard ticket == self.generation else { return }
            let initial = self.isInitial
            // A denied first read is not an empty baseline. After recovery the
            // existing screenshots establish the baseline without new-file popups.
            if snapshot.scanStatus.isReady { self.isInitial = false }
            self.onSnapshot?(snapshot, initial)
        }
    }
}
