import Foundation
import MacMaxxingCore

/// Her canlı aktivite kaynağının ortak sözleşmesi. Kaynak yalnızca `start()` ile iş yapmaya
/// başlar; `stop()` tüm zamanlayıcı/görevleri bırakır ve ilgili aktiviteleri bitirir.
@MainActor
protocol LiveActivitySource: AnyObject {
    func start()
    func stop()
}

/// Kaynakları ayarlara göre başlatıp durduran koordinatör. Canlı aktiviteler kapalıyken
/// hiçbir kaynak yaratılmaz; yani sıfır zamanlayıcı, sıfır yoklama.
@MainActor
final class LiveActivitySources {
    struct AwakeState: Equatable {
        var isActive = false
        var endsAt: Date?
    }

    typealias DownloadState = LiveActivityDownloadsSource.State

    private let center: LiveActivityCenter
    private var sources: [LiveActivityKind: any LiveActivitySource] = [:]
    private(set) var awakeState = AwakeState()
    private(set) var downloadState = DownloadState()
    private let factories: [LiveActivityKind: @MainActor (LiveActivitySources) -> any LiveActivitySource]

    init(
        center: LiveActivityCenter = .shared,
        factories: [LiveActivityKind: @MainActor (LiveActivitySources) -> any LiveActivitySource]? = nil
    ) {
        self.center = center
        self.factories = factories ?? [
            .media: { _ in LiveActivityMediaSource(center: center) },
            .charging: { _ in LiveActivityChargingSource(center: center) },
            .devices: { _ in LiveActivityCompositeSource([
                LiveActivityDevicesSource(center: center, observer: IOBluetoothConnectionObserver()),
                LiveActivityConnectivitySource(center: center)
            ]) },
            .meetings: { _ in LiveActivityMeetingsSource(center: center) },
            .aiUsage: { _ in LiveActivityAIUsageSource(center: center) },
            .agents: { _ in LiveActivityAgentsSource(center: center) },
            .timers: { owner in LiveActivityTimersSource(
                center: center, awakeState: { owner.awakeState }, focusService: FocusTimerService.shared
            ) },
            .downloads: { owner in LiveActivityDownloadsSource(center: center, state: { owner.downloadState }) },
            .ambient: { _ in LiveActivityAmbientSource(center: center) },
            .clipboard: { _ in LiveActivityClipboardSource(center: center, ticker: .shared) },
            .privacy: { _ in LiveActivityPrivacySource(center: center) },
            .systemAlerts: { _ in LiveActivitySystemAlertsSource(center: center) },
            .resourceHogs: { _ in LiveActivityResourceSource(center: center) }
        ]
    }

    var runningKinds: Set<LiveActivityKind> { Set(sources.keys) }

    /// Ayar değişince merkezi ve kaynakları senkronlar.
    func apply(preferences: NotchExtrasPreferences) {
        center.update(preferences: preferences)
        for kind in LiveActivityKind.allCases {
            if preferences.isActive(kind) {
                guard sources[kind] == nil, let factory = factories[kind] else { continue }
                let source = factory(self)
                sources[kind] = source
                source.start()
            } else if let source = sources.removeValue(forKey: kind) {
                source.stop()
                center.endAll(kind: kind)
            }
        }
    }

    func stopAll() {
        for (kind, source) in sources {
            source.stop()
            center.endAll(kind: kind)
        }
        sources.removeAll()
    }

    /// Uyanık Tut durumu değişince AppDelegate çağırır (zamanlayıcı kaynağı bunu okur).
    func awakeChanged(isActive: Bool, endsAt: Date?) {
        let next = AwakeState(isActive: isActive, endsAt: endsAt)
        guard next != awakeState else { return }
        awakeState = next
        (sources[.timers] as? LiveActivityTimersSource)?.refresh()
    }

    /// Video İndirici durumu değişince AppDelegate çağırır (indirme kaynağı bunu okur).
    func downloadChanged(phase: VideoDownloadPhase, progress: Double, title: String?) {
        let next = DownloadState(phase: phase, progress: progress, title: title)
        guard next != downloadState else { return }
        downloadState = next
        (sources[.downloads] as? LiveActivityDownloadsSource)?.refresh()
    }
}
