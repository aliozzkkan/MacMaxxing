import Foundation
import MacMaxxingCore

/// Yüzen oynatıcıyı ve kilit ekranı oynatıcısını tek noktadan yönetir; uygulamaya tek bağlantı sağlar.
@MainActor
final class NowPlayingSurfacesCoordinator {
    /// Medya yoklamasının bu yüzeyler için gerekip gerekmediği değişince çağrılır.
    var onPollingNeedChanged: ((Bool) -> Void)?

    private let floating: FloatingPlayerController
    private let lockScreen: LockScreenPlayerController

    init(actions: NowPlayingSurfaceActions, powerMetrics: @escaping @MainActor () -> PowerMetrics? = { nil }) {
        floating = FloatingPlayerController(actions: actions)
        lockScreen = LockScreenPlayerController(actions: actions, powerMetrics: powerMetrics)
        lockScreen.onPollingNeedChanged = { [weak self] _ in self?.publishPollingNeed() }
    }

    /// Yoklama: yüzen oynatıcı açıkken (gizliyken de parça başlayınca görünmesi için) ve kilitliyken.
    var wantsPolling: Bool { floating.isEnabled || lockScreen.wantsPolling }

    func apply(_ preferences: NotchExtrasPreferences) {
        floating.setEnabled(preferences.floatingPlayerEnabled)
        lockScreen.setWidgetKinds(preferences.lockScreenWidgets)
        lockScreen.setEnabled(preferences.lockScreenPlayerEnabled)
        AudioLevelMonitor.shared.setEnabled(preferences.audioReactiveWaveform)
        publishPollingNeed()
    }

    func update(snapshot: NowPlayingSnapshot?) {
        floating.update(snapshot: snapshot)
        lockScreen.update(snapshot: snapshot)
    }

    private func publishPollingNeed() {
        onPollingNeedChanged?(wantsPolling)
    }
}
