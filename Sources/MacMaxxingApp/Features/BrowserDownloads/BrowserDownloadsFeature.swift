import AppKit
import MacMaxxingCore
import SwiftUI

/// Watches the Downloads folder for in-progress browser downloads and shows them in the notch.
/// Idle cost is one kernel file-system source; the 1 s refresh timer only runs while a download is active.
@MainActor
final class BrowserDownloadsFeature: AppFeature {
    nonisolated static let featureID = "browser-downloads"

    let id = BrowserDownloadsFeature.featureID
    var title: String { L10n.tr("İndirme takibi") }
    var summary: String { L10n.tr("Safari, Chrome, Firefox ve diğer tarayıcıların indirmelerini ilerleme halkasıyla çentikte gösterir.") }
    let symbol = "arrow.down.circle"
    let category = FeatureCategory.files
    let defaultEnabled = false

    private var center: LiveActivityCenter?
    private var source: DispatchSourceFileSystemObject?
    private var debounce: Task<Void, Never>?
    private var ticker: Task<Void, Never>?
    private var tracker = BrowserDownloadTracker()
    private var finished: [(finished: BrowserDownloadFinished, expiresAt: Date)] = []
    private var posted = Set<String>()
    private var generation = 0
    private var directory: URL?

    func start(context: FeatureContext) {
        center = context.liveActivities
        generation += 1
        guard let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        directory = url
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.scheduleScan() }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        scan(baseline: true)
    }

    func stop() {
        generation += 1
        source?.cancel()
        source = nil
        debounce?.cancel()
        debounce = nil
        ticker?.cancel()
        ticker = nil
        for id in posted { center?.end(id: id) }
        posted = []
        tracker.reset()
        finished = []
        center = nil
        directory = nil
    }

    func settingsContent() -> AnyView? {
        AnyView(Text(L10n.tr("İlk açılışta macOS, İndirilenler klasörüne erişim için izin sorabilir. Yalnızca dosya adları ve boyutları okunur; indirme adresleri okunmaz ve hiçbir veri cihazdan çıkmaz."))
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true))
    }

    private func scheduleScan() {
        debounce?.cancel()
        debounce = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.scan(baseline: false)
        }
    }

    private func scan(baseline: Bool) {
        guard let directory else { return }
        let token = generation
        Task.detached(priority: .utility) { [weak self] in
            let result = BrowserDownloadScanner.scan(directory: directory)
            await MainActor.run { [weak self] in
                guard let self, self.generation == token else { return }
                self.apply(result, baseline: baseline)
            }
        }
    }

    private func apply(_ scan: BrowserDownloadScan, baseline: Bool) {
        let now = Date()
        var result = tracker.update(with: scan)
        if baseline { result.finished = [] }
        for item in result.finished {
            finished.append((item, now.addingTimeInterval(BrowserDownloadActivities.terminalLifetime)))
        }
        finished.removeAll { $0.expiresAt <= now }
        let activities = BrowserDownloadActivities.activities(active: result.active, finished: finished, now: now)
        let ids = Set(activities.map(\.id))
        for id in posted.subtracting(ids) { center?.end(id: id) }
        for activity in activities { center?.post(activity) }
        posted = ids
        updateTicker(needed: !result.active.isEmpty)
    }

    private func updateTicker(needed: Bool) {
        if needed {
            guard ticker == nil else { return }
            ticker = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleepWhileActive(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    self?.scan(baseline: false)
                }
            }
        } else {
            ticker?.cancel()
            ticker = nil
        }
    }
}
