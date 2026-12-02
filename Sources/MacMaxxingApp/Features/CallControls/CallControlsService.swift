import AppKit
import Foundation
import MacMaxxingCore
import SwiftUI

/// Persisted preferences (`feature.call-controls.*`).
@MainActor
final class CallControlsSettingsModel: ObservableObject {
    static let hotkeyKey = "hotkey"

    @Published private(set) var enabledApps: Set<String>
    @Published var showActivity: Bool { didSet { store.set(showActivity, for: "showActivity"); onChanged() } }
    @Published var autoUnmute: Bool { didSet { store.set(autoUnmute, for: "autoUnmute") } }
    @Published var remindWhenMuted: Bool { didSet { store.set(remindWhenMuted, for: "remindWhenMuted"); onChanged() } }
    @Published private(set) var hotkey: Hotkey?
    @Published var hotkeyFailed = false
    var onChanged: () -> Void = {}
    var onHotkeyChanged: () -> Void = {}
    private var shortcutObserver: ShortcutChangeObserver?

    let store: FeatureDefaults

    init(store: FeatureDefaults) {
        self.store = store
        enabledApps = Set(CallCatalog.all.map(\.id).filter { store.bool("app.\($0)", default: true) })
        showActivity = store.bool("showActivity", default: true)
        autoUnmute = store.bool("autoUnmute", default: true)
        remindWhenMuted = store.bool("remindWhenMuted", default: true)
        hotkey = store.value(Self.hotkeyKey, as: StoredHotkey.self)?.hotkey
        shortcutObserver = ShortcutChangeObserver(ids: [CallControlsFeature.hotkeyID]) { [weak self] in
            guard let self else { return }
            self.hotkey = self.store.value(Self.hotkeyKey, as: StoredHotkey.self)?.hotkey
            self.onHotkeyChanged()
        }
    }

    func isEnabled(_ appID: String) -> Bool { enabledApps.contains(appID) }

    func setEnabled(_ enabled: Bool, appID: String) {
        if enabled { enabledApps.insert(appID) } else { enabledApps.remove(appID) }
        store.set(enabled, for: "app.\(appID)")
        onChanged()
    }

    func setHotkey(_ value: Hotkey?) {
        hotkey = value
        store.setValue(StoredHotkey(hotkey: value), for: Self.hotkeyKey)
        onHotkeyChanged()
    }
}

/// Ties detection, muting and the live activity together. All system access goes through injected adapters.
@MainActor
final class CallControlsService: ObservableObject {
    static let liveActivityID = "call-controls"
    static let liveActivityPriority = 45

    @Published private(set) var session: CallSession?
    @Published private(set) var cameraInUse = false
    /// Web service recognised from the browser window title (only with Accessibility).
    @Published private(set) var browserService: CallBrowserService?

    let settings: CallControlsSettingsModel
    let mic: MicMuteController
    var onToggleCard: () -> Void = {}
    /// Called when the call ends so a pinned card can close.
    var onCallEnded: () -> Void = {}

    private let audio: CallAudioMonitoring
    private let video: CallVideoMonitoring
    private let apps: CallAppMonitoring
    private let controller: CallAppControlling
    private let liveActivities: LiveActivityCenter
    private let ownMicrophoneInUse: () -> Bool
    private let windowTitle: (pid_t) -> String?
    private let clock: () -> Date
    private let schedulesTimers: Bool
    private var detector = CallDetector()
    private var timer: Task<Void, Never>?
    private var started = false

    init(settings: CallControlsSettingsModel, mic: MicMuteController, audio: CallAudioMonitoring, video: CallVideoMonitoring,
         apps: CallAppMonitoring, controller: CallAppControlling, liveActivities: LiveActivityCenter,
         ownMicrophoneInUse: @escaping () -> Bool = { false }, windowTitle: @escaping (pid_t) -> String? = { _ in nil }, clock: @escaping () -> Date = Date.init,
         schedulesTimers: Bool = true) {
        self.settings = settings
        self.mic = mic
        self.audio = audio
        self.video = video
        self.apps = apps
        self.controller = controller
        self.liveActivities = liveActivities
        self.ownMicrophoneInUse = ownMicrophoneInUse
        self.windowTitle = windowTitle
        self.clock = clock
        self.schedulesTimers = schedulesTimers
    }

    func start() {
        guard !started else { return }
        started = true
        for monitor in [audio as CallSignalMonitoring, video, apps] {
            monitor.onChange = { [weak self] in self?.refresh() }
            monitor.start()
        }
        settings.onChanged = { [weak self] in self?.refresh() }
        refresh()
    }

    func stop() {
        guard started else { return }
        started = false
        for monitor in [audio as CallSignalMonitoring, video, apps] {
            monitor.onChange = nil
            monitor.stop()
        }
        settings.onChanged = {}
        timer?.cancel()
        timer = nil
        mic.unmuteIfWeMuted()
        liveActivities.end(id: Self.liveActivityID)
        detector = CallDetector()
        session = nil
        cameraInUse = false
        browserService = nil
    }

    /// Name and shortcuts for the current session, refined by the browser tab when one is recognised.
    var displayName: String { browserService?.displayName ?? session?.displayName ?? "" }
    var shortcuts: [CallShortcut] { browserService?.shortcuts ?? session?.shortcuts ?? [] }

    // MARK: Evaluation

    func refresh() { evaluate(now: clock()) }

    func evaluate(now: Date) {
        let snapshot = apps.snapshot
        let environment = CallEnvironment(
            inputInUse: audio.isInputInUse, ownMicrophoneInUse: ownMicrophoneInUse(),
            running: snapshot.running, frontmost: snapshot.frontmost, enabledAppIDs: settings.enabledApps)
        let change = detector.update(environment, now: now)
        session = detector.session
        cameraInUse = session != nil && video.isCameraInUse
        if let session, session.isBrowser {
            browserService = CallBrowserMeetingDetector.service(forWindowTitle: windowTitle(session.pid))
        } else {
            browserService = nil
        }
        mic.refresh()
        if change == .ended {
            if settings.autoUnmute { mic.unmuteIfWeMuted() }
            onCallEnded()
        }
        updateActivity()
        scheduleTimer(now: now)
    }

    private func scheduleTimer(now: Date) {
        timer?.cancel()
        timer = nil
        guard schedulesTimers, let deadline = detector.deadline else { return }
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSince(now)) + 0.05))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    // MARK: Activity

    func activity() -> LiveActivity? {
        guard settings.showActivity, let session else { return nil }
        let muted = mic.isMuted
        let name = displayName
        let glyph = muted ? "mic.slash.fill" : (cameraInUse ? "video.fill" : "phone.fill")
        let trailing: LiveActivityTrailing = (muted && settings.remindWhenMuted)
            ? .text(L10n.tr("Sessiz")) : .elapsed(since: session.startedAt)
        return LiveActivity(
            id: Self.liveActivityID, kind: .calls, priority: Self.liveActivityPriority,
            leading: .symbol(glyph), trailing: trailing,
            tint: muted ? .orange : Color(red: 0.36, green: 0.86, blue: 0.46),
            accessibilityLabel: muted ? L10n.tr("Görüşme sürüyor, mikrofon kapalı: \(name). Kontroller için dokunun.")
                : L10n.tr("Görüşme sürüyor: \(name). Kontroller için dokunun."),
            expiresAt: nil, detailLines: [name],
            tapAction: { [weak self] in self?.onToggleCard() })
    }

    private func updateActivity() {
        if let activity = activity() { liveActivities.post(activity) } else { liveActivities.end(id: Self.liveActivityID) }
    }

    // MARK: Actions

    func toggleMute() {
        guard session != nil else { return }
        mic.toggle()
        updateActivity()
    }

    func perform(_ shortcut: CallShortcut) {
        guard let session else { return }
        controller.post(shortcut, toPid: session.pid)
    }

    func bringToFront() {
        guard let session else { return }
        controller.bringToFront(pid: session.pid)
    }
}
