import AppKit

/// Ada hareketi tercihleri; `island.gesture.*` anahtarları, varsayılan hepsi açık.
struct IslandGesturePreferences {
    static let opensOnScrollKey = "island.gesture.openOnScroll"
    static let switchesTabsKey = "island.gesture.switchTabs"
    static let skipsTracksKey = "island.gesture.skipTracks"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    private func value(_ key: String) -> Bool { defaults.object(forKey: key) as? Bool ?? true }

    var opensOnScroll: Bool {
        get { value(Self.opensOnScrollKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.opensOnScrollKey) }
    }
    var switchesTabs: Bool {
        get { value(Self.switchesTabsKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.switchesTabsKey) }
    }
    var skipsTracks: Bool {
        get { value(Self.skipsTracksKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.skipsTracksKey) }
    }
    var anyEnabled: Bool { opensOnScroll || switchesTabs || skipsTracks }
}

/// Kapalı çentik ve açık ada üzerindeki kaydırma hareketlerini dinler.
/// Genel fare olay izleyicileri Erişilebilirlik izni gerektirmez.
@MainActor
final class IslandGestureMonitor {
    struct Hooks {
        var isIslandVisible: () -> Bool
        var islandWindow: () -> NSWindow?
        var topHandleFrame: (NSScreen) -> NSRect?
        var openIsland: (NSScreen) -> Void
        var closeIsland: () -> Void
        var hasMedia: () -> Bool
        var skipTrack: (_ forward: Bool) -> Void
        var selectTab: (_ forward: Bool) -> Void
    }

    private let preferences: IslandGesturePreferences
    private let hooks: Hooks
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var recognizer = IslandScrollGestureRecognizer()
    private var tracking = false

    init(preferences: IslandGesturePreferences = IslandGesturePreferences(), hooks: Hooks) {
        self.preferences = preferences
        self.hooks = hooks
    }

    var isInstalled: Bool { globalMonitor != nil || localMonitor != nil }

    /// Tercihlere göre izleyicileri kurar veya kaldırır; ekran değişince yeniden çağrılır.
    func refresh() {
        guard preferences.anyEnabled else { stop(); return }
        guard !isInstalled else { return }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let sample = Self.sample(from: event)
            let location = NSEvent.mouseLocation
            _ = MainActor.assumeIsolated { self?.handle(sample, at: location, window: nil) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            let sample = Self.sample(from: event)
            let window = event.window
            let location = window.map { $0.convertPoint(toScreen: event.locationInWindow) } ?? NSEvent.mouseLocation
            let hitView = window?.contentView?.hitTest(event.locationInWindow)
            let consumed = MainActor.assumeIsolated {
                self?.handle(sample, at: location, window: window, hitView: hitView) ?? false
            }
            return consumed ? nil : event
        }
    }

    func stop() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        recognizer.reset()
        tracking = false
    }

    private nonisolated static func sample(from event: NSEvent) -> IslandScrollSample {
        IslandScrollSample(
            deltaX: event.scrollingDeltaX,
            deltaY: event.scrollingDeltaY,
            phase: event.phase,
            momentumPhase: event.momentumPhase,
            timestamp: event.timestamp,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            isDirectionInverted: event.isDirectionInvertedFromDevice
        )
    }

    // MARK: Olay işleme

    /// Döndürülen değer: olay tüketilsin mi (yalnızca yerel izleyici için anlamlı).
    @discardableResult
    private func handle(_ sample: IslandScrollSample, at point: NSPoint, window: NSWindow?, hitView: NSView? = nil) -> Bool {
        let visible = hooks.isIslandVisible()
        let screen = NSScreen.screens.first { $0.frame.contains(point) }
        let island = hooks.islandWindow()
        let overIsland = visible && island != nil && island!.frame.contains(point)

        let context: IslandScrollGestureContext?
        if visible {
            guard overIsland, preferences.switchesTabs || preferences.opensOnScroll,
                  !Self.scrollsHorizontally(hitView)
            else { return false }
            context = IslandGestureGeometry.topZone(of: island!.frame).contains(point) ? .openTop : .openBody
        } else if let screen, preferences.opensOnScroll || preferences.skipsTracks, isOverNotch(point, on: screen) {
            context = .closedNotch
        } else {
            context = nil
        }

        // Hareket sürerken bağlam dışına çıkılırsa kaldığı yerden devam etmez.
        guard let context else {
            if tracking { recognizer.reset(); tracking = false }
            return false
        }
        tracking = true
        guard let action = recognizer.feed(sample, context: context) else { return false }
        return perform(action, screen: screen)
    }

    private func isOverNotch(_ point: NSPoint, on screen: NSScreen) -> Bool {
        // Kullanıcının gizlediği ekranın çentiği hareketlere yanıt vermez.
        guard IslandScreenResolver.isAllowed(screen) else { return false }
        var profile = IslandGestureScreenProfile(
            frame: screen.frame,
            safeAreaTop: screen.safeAreaInsets.top,
            auxiliaryLeftWidth: screen.auxiliaryTopLeftArea?.width,
            auxiliaryRightWidth: screen.auxiliaryTopRightArea?.width,
            handleFrame: hooks.topHandleFrame(screen)
        )
        // Sanal çentik: ekranın üst ortasındaki sentezlenmiş dikdörtgen isabet alanıdır.
        if let notch = IslandScreenResolver.notchMetrics(for: screen), notch.isVirtual {
            let side = (screen.frame.width - notch.width) / 2
            profile.safeAreaTop = notch.height
            profile.auxiliaryLeftWidth = side
            profile.auxiliaryRightWidth = side
        }
        return IslandGestureGeometry.hitRect(for: profile)?.contains(point) ?? false
    }

    private func perform(_ action: IslandScrollGestureAction, screen: NSScreen?) -> Bool {
        switch action {
        case .openIsland:
            guard preferences.opensOnScroll, let screen else { return false }
            hooks.openIsland(screen)
            return true
        case .closeIsland:
            guard preferences.opensOnScroll else { return false }
            hooks.closeIsland()
            return true
        case .nextTab, .previousTab:
            guard preferences.switchesTabs else { return false }
            hooks.selectTab(action == .nextTab)
            return true
        case .nextTrack, .previousTrack:
            guard preferences.skipsTracks, hooks.hasMedia() else { return false }
            hooks.skipTrack(action == .nextTrack)
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            return true
        }
    }

    /// İmlecin altındaki görünüm kendi içinde yatay kayıyorsa sekme geçişine karışma.
    private static func scrollsHorizontally(_ view: NSView?) -> Bool {
        var current = view
        while let candidate = current {
            if let scroll = candidate as? NSScrollView, let document = scroll.documentView,
               document.frame.width > scroll.contentView.bounds.width + 1 {
                return true
            }
            current = candidate.superview
        }
        return false
    }
}
