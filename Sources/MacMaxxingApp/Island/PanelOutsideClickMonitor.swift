import AppKit

/// "Dışarı tıklayınca kapat" tercihi; ada ve menü çubuğu kontrol merkezi aynı anahtarı okur.
struct OutsideClickPreferences {
    static let closesOnOutsideClickKey = "panel.closeOnOutsideClick"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var closesOnOutsideClick: Bool {
        get { defaults.object(forKey: Self.closesOnOutsideClickKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.closesOnOutsideClickKey) }
    }
}

/// Bir tıklamanın paneli kapatıp kapatmayacağına karar veren saf kurallar.
enum OutsideClickRules {
    /// Bu mesafeden uzun sol tuş hareketi sürüklemedir (ör. Finder'dan rafa dosya taşımak); paneli kapatmaz.
    static let dragThreshold: CGFloat = 4

    static func isDrag(from start: NSPoint, to end: NSPoint) -> Bool {
        hypot(end.x - start.x, end.y - start.y) > dragThreshold
    }

    /// Uygulamanın kendi penceresine yapılan tıklama paneli kapatsın mı?
    /// - Parameters:
    ///   - isPanelFamily: Tıklanan pencere panelin kendisi ya da onun alt penceresi (ör. açılır pencere).
    ///   - isIgnored: Kendi aç/kapa eylemi olan pencere (menü çubuğu simgesi, üst tutamak).
    ///   - isFloatingOverlay: Panelle birlikte yaşayan yüzen katman (detay kartı, medya oynatıcı).
    ///   - isSystemPanel: Renk, yazı tipi veya dosya seçme paneli; panelden açılmış olabilir.
    static func localClickCloses(isPanelFamily: Bool, isIgnored: Bool, isFloatingOverlay: Bool, isSystemPanel: Bool) -> Bool {
        !(isPanelFamily || isIgnored || isFloatingOverlay || isSystemPanel)
    }
}

/// Panel açıkken dışarıya yapılan tıklamaları izler ve paneli kapatır. Panel kapalıyken hiçbir şey çalışmaz.
@MainActor
final class PanelOutsideClickMonitor {
    struct Hooks {
        /// Kapatılacak panelin penceresi.
        var panelWindow: () -> NSWindow?
        /// Kendi aç/kapa eylemi olan, tıklaması yok sayılacak pencereler.
        var ignoredWindows: () -> [NSWindow]
        var close: () -> Void
    }

    private let preferences: OutsideClickPreferences
    private let hooks: Hooks
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var pendingGlobalDown: NSPoint?

    init(preferences: OutsideClickPreferences = OutsideClickPreferences(), hooks: Hooks) {
        self.preferences = preferences
        self.hooks = hooks
    }

    var isRunning: Bool { globalMonitor != nil || localMonitor != nil }

    func start() {
        stop()
        guard preferences.closesOnOutsideClick else { return }
        let global: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: global) { [weak self] event in
            let type = event.type
            let location = NSEvent.mouseLocation
            MainActor.assumeIsolated { self?.handleGlobal(type: type, at: location) }
        }
        let local: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: local) { [weak self] event in
            self?.handleLocal(event)
            return event
        }
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        pendingGlobalDown = nil
    }

    /// Başka bir uygulamaya yapılan tıklama. Sol tuşta bırakmayı bekler; sürükleme paneli kapatmaz.
    private func handleGlobal(type: NSEvent.EventType, at location: NSPoint) {
        switch type {
        case .leftMouseDown:
            pendingGlobalDown = location
        case .leftMouseUp:
            guard let start = pendingGlobalDown else { return }
            pendingGlobalDown = nil
            if !OutsideClickRules.isDrag(from: start, to: location) { closeIfVisible() }
        default:
            closeIfVisible()
        }
    }

    private func handleLocal(_ event: NSEvent) {
        guard let panel = hooks.panelWindow(), panel.isVisible else { return }
        guard let window = event.window else { closeIfVisible(); return }
        let closes = OutsideClickRules.localClickCloses(
            isPanelFamily: Self.belongs(window, to: panel),
            isIgnored: hooks.ignoredWindows().contains { $0 === window },
            isFloatingOverlay: window is NSPanel && window.level >= .statusBar,
            isSystemPanel: window is NSColorPanel || window is NSFontPanel || window is NSSavePanel
        )
        if closes { hooks.close() }
    }

    private func closeIfVisible() {
        guard let panel = hooks.panelWindow(), panel.isVisible else { return }
        hooks.close()
    }

    private static func belongs(_ window: NSWindow, to panel: NSWindow) -> Bool {
        var current: NSWindow? = window
        while let candidate = current {
            if candidate === panel { return true }
            current = candidate.parent ?? candidate.sheetParent
        }
        return String(describing: type(of: window)).contains("Popover")
    }
}
