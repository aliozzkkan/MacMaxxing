import AppKit
import Foundation

extension Notification.Name {
    /// Bağlam kuralları, ana anahtar ya da set listesi değişti; motor yeniden yapılandırılır.
    static let contextProfilesDidChange = Notification.Name("MacMaxxingContextProfilesDidChange")
}

/// Bağlam profilleri ile "adayı gizle" kurallarını uygulamaya bağlayan tek nokta.
/// `AppDelegate` yalnızca üç kanca verir; mantık burada ve kendi dosyalarında kalır.
@MainActor
final class ProfilesRuntime {
    struct Hooks {
        /// Ayar penceresindeki bekleyen (henüz kaydedilmemiş) düzenlemeleri boşaltır.
        var flushPendingSettingsEdits: () -> Void
        /// Kayıtlı değerleri yeniden yükleyip tüm yüzeylere uygular.
        var reloadAndApplySettings: () -> Void
        /// Gizleme kuralları sonucu değişti.
        var islandHiddenChanged: () -> Void
    }

    private let hooks: Hooks
    private let hideMonitor: IslandHideMonitor
    private let engine: ContextProfileEngine
    private var observers: [NSObjectProtocol] = []

    init(hooks: Hooks, defaults: UserDefaults = AppPreferences.shared) {
        self.hooks = hooks
        hideMonitor = IslandHideMonitor(defaults: defaults)
        engine = ContextProfileEngine(defaults: defaults, source: LiveContextConditionSource())
    }

    func start() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .appearanceValuesWillChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hooks.flushPendingSettingsEdits() }
            },
            center.addObserver(forName: .appearanceValuesDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.hooks.reloadAndApplySettings() }
            },
            center.addObserver(forName: .contextProfilesDidChange, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.engine.configurationDidChange() }
            },
            center.addObserver(forName: .macMaxxingSettingsDidImport, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.engine.configurationDidChange() }
            }
        ]
        hideMonitor.onChange = { [weak self] in self?.hooks.islandHiddenChanged() }
        hideMonitor.start()
        engine.configurationDidChange()
    }

    /// Ada ve canlı aktivite bu ekranda kurallar yüzünden gizli mi?
    func isIslandHidden(on screen: NSScreen?) -> Bool {
        hideMonitor.isHidden(on: screen)
    }
}
