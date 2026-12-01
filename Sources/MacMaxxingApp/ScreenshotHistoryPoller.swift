import Foundation
import MacMaxxingCore

/// Directory metadata can block on iCloud, removable disks, or large folders.
/// Keep only one scan in flight and discard results from a stopped session.
@MainActor
final class ScreenshotHistoryPoller {
    private let read: @Sendable () -> ScreenshotHistorySnapshot
    private var timer: Timer?
    private var generation = UUID()
    private var isReading = false
    private var isInitial = true
    private var onSnapshot: ((ScreenshotHistorySnapshot, Bool) -> Void)?

    init(read: @escaping @Sendable () -> ScreenshotHistorySnapshot = { ScreenshotHistoryReader.read() }) {
        self.read = read
    }

    func start(onSnapshot: @escaping (ScreenshotHistorySnapshot, Bool) -> Void) {
        stop()
        self.onSnapshot = onSnapshot
        isInitial = true
        poll()
        timer = Timer.scheduledTimer(withTimeInterval: 0.75, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer?.tolerance = 0.15
    }

    func stop() {
        generation = UUID()
        timer?.invalidate()
        timer = nil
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
