import AppKit
import MacMaxxingCore
import SwiftUI

/// Owns the tracker state and turns it into one live activity. The only timer exists while a build
/// is running or a result is on screen; otherwise the monitor is completely idle.
@MainActor
final class XcodeBuildMonitor {
    private(set) var state = XcodeBuildState()
    var settings: XcodeBuildSettings {
        didSet { if settings != oldValue { refresh() } }
    }
    private let center: LiveActivityCenter
    private let now: () -> Date
    private var ticker: Task<Void, Never>?

    init(center: LiveActivityCenter, settings: XcodeBuildSettings, now: @escaping () -> Date = Date.init) {
        self.center = center
        self.settings = settings
        self.now = now
    }

    var hasTimer: Bool { ticker != nil }

    func handle(_ event: XcodeBuildEvent) {
        state = XcodeBuildReducer.reduce(state, event)
        refresh()
    }

    func refresh() {
        if let activity = XcodeBuildActivityBuilder.activity(for: state, settings: settings, now: now()) {
            center.post(activity)
        } else {
            center.end(id: XcodeBuildActivityBuilder.activityID)
        }
        updateTicker()
    }

    func stop() {
        ticker?.cancel()
        ticker = nil
        state = XcodeBuildState()
        center.end(id: XcodeBuildActivityBuilder.activityID)
    }

    private var needsTicker: Bool { state.running != nil || state.result != nil }

    private func updateTicker() {
        if needsTicker {
            guard ticker == nil else { return }
            ticker = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleepWhileActive(for: .seconds(1))
                    guard !Task.isCancelled, let self else { return }
                    self.handle(.tick(at: self.now()))
                }
            }
        } else {
            ticker?.cancel()
            ticker = nil
        }
    }
}

@MainActor
final class XcodeBuildsFeature: AppFeature {
    nonisolated static let featureID = "xcode-builds"
    nonisolated static let xcodeBundleID = "com.apple.dt.Xcode"

    let id = XcodeBuildsFeature.featureID
    var title: String { L10n.tr("Xcode derleme takibi") }
    var summary: String { L10n.tr("Xcode derlerken geçen süreyi, bitince de sonucu çentiğin yanında gösterir.") }
    let symbol = "hammer"
    let category = FeatureCategory.developer
    let defaultEnabled = true

    private var context: FeatureContext?
    private var store: FeatureDefaults?
    private var monitor: XcodeBuildMonitor?
    private var watcher: XcodeBuildFileWatcher?
    private var observers: [NSObjectProtocol] = []
    private var generation = 0

    func start(context: FeatureContext) {
        self.context = context
        let store = FeatureDefaults(featureID: id, defaults: context.defaults)
        self.store = store
        let monitor = XcodeBuildMonitor(center: context.liveActivities, settings: XcodeBuildSettings(store: store))
        self.monitor = monitor

        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard Self.isXcode(note) else { return }
                MainActor.assumeIsolated { self?.xcodeStarted() }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard Self.isXcode(note) else { return }
                MainActor.assumeIsolated { self?.xcodeStopped() }
            }
        ]
        if !NSRunningApplication.runningApplications(withBundleIdentifier: Self.xcodeBundleID).isEmpty {
            xcodeStarted()
        }
    }

    func stop() {
        generation += 1
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        watcher?.stop()
        watcher = nil
        monitor?.stop()
        monitor = nil
        store = nil
        context = nil
    }

    func settingsContent() -> AnyView? {
        guard let store = store ?? context.map({ FeatureDefaults(featureID: id, defaults: $0.defaults) }) else { return nil }
        return AnyView(XcodeBuildsSettingsView(store: store, onChange: { [weak self] in self?.settingsChanged() }))
    }

    // MARK: Xcode lifecycle

    nonisolated private static func isXcode(_ note: Notification) -> Bool {
        (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == xcodeBundleID
    }

    private var derivedDataRoot: URL {
        XcodeBuildPaths.root(custom: monitor?.settings.customDerivedDataPath, xcodeDefault: Self.xcodeCustomLocation())
    }

    /// Xcode's own "Derived Data: Custom" location, when the user has set one.
    static func xcodeCustomLocation() -> String? {
        UserDefaults(suiteName: xcodeBundleID)?.string(forKey: "IDECustomDerivedDataLocation")
    }

    private func xcodeStarted() {
        guard let monitor else { return }
        monitor.handle(.xcodeLaunched)
        startWatching()
    }

    private func xcodeStopped() {
        generation += 1
        watcher?.stop()
        watcher = nil
        monitor?.handle(.xcodeQuit)
    }

    private func startWatching() {
        watcher?.stop()
        watcher = nil
        generation += 1
        let token = generation
        let root = derivedDataRoot
        // Existing logs are history; read them off the main thread before the first event can matter.
        Task.detached(priority: .utility) { [weak self] in
            let ids = XcodeBuildFileWatcher.existingLogIDs(root: root)
            await MainActor.run { [weak self] in
                guard let self, self.generation == token, let monitor = self.monitor else { return }
                monitor.handle(.baseline(ids))
                let watcher = XcodeBuildFileWatcher(root: root) { [weak self] events in
                    Task { @MainActor [weak self] in self?.deliver(events, token: token) }
                }
                watcher.start()
                self.watcher = watcher
            }
        }
    }

    private func deliver(_ events: [XcodeBuildFileEvent], token: Int) {
        guard generation == token, let monitor else { return }
        let date = Date()
        for event in events {
            switch event {
            case .activity(let folder): monitor.handle(.activity(folder: folder, at: date))
            case let .manifest(folder, records): monitor.handle(.manifest(folder: folder, records: records, at: date))
            }
        }
    }

    private func settingsChanged() {
        guard let store, let monitor else { return }
        let previous = monitor.settings
        let updated = XcodeBuildSettings(store: store)
        monitor.settings = updated
        if previous.customDerivedDataPath != updated.customDerivedDataPath, watcher != nil || monitor.state.xcodeRunning {
            startWatching()
        }
    }
}

private struct XcodeBuildsSettingsView: View {
    let store: FeatureDefaults
    let onChange: () -> Void
    @State private var settings: XcodeBuildSettings

    init(store: FeatureDefaults, onChange: @escaping () -> Void) {
        self.store = store
        self.onChange = onChange
        _settings = State(initialValue: XcodeBuildSettings(store: store))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L10n.tr("Süren derlemeleri göster"), isOn: $settings.showRunning)
            Toggle(L10n.tr("Sonucu göster"), isOn: $settings.showResults)
            HStack {
                Text(L10n.tr("En kısa süre")).font(.system(size: 12, weight: .medium, design: .rounded))
                Spacer()
                Picker("", selection: $settings.minimumSeconds) {
                    ForEach(XcodeBuildSettings.allowedMinimums, id: \.self) { seconds in
                        Text(seconds == 0 ? L10n.tr("Hepsi") : String(format: L10n.tr("%d sn"), seconds)).tag(seconds)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 190)
                .accessibilityLabel(L10n.tr("En kısa süre"))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.tr("DerivedData konumu")).font(.system(size: 12, weight: .medium, design: .rounded))
                HStack(spacing: 8) {
                    Text(verbatim: effectivePath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 0)
                    Button(L10n.tr("Seç…")) { choose() }
                    if settings.customDerivedDataPath != nil {
                        Button(L10n.tr("Varsayılan")) { settings.customDerivedDataPath = nil }
                    }
                }
            }
        }
        .onChange(of: settings) { _, value in
            value.save(to: store)
            onChange()
        }
    }

    private var effectivePath: String {
        XcodeBuildPaths.root(custom: settings.customDerivedDataPath, xcodeDefault: XcodeBuildsFeature.xcodeCustomLocation()).path
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("Seç")
        if AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url { settings.customDerivedDataPath = url.path }
    }
}
