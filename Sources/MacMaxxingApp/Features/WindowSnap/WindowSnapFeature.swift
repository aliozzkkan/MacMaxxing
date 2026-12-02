import AppKit
import MacMaxxingCore
import SwiftUI

struct StoredHotkey: Codable {
    var hotkey: Hotkey?
}

/// Settings state shared between the feature and its SwiftUI controls.
@MainActor
final class WindowSnapSettingsModel: ObservableObject {
    @Published var hotkeys: [WindowSnapAction: Hotkey] = [:]
    @Published var failed: Set<WindowSnapAction> = []
    @Published var dragToEdge = true
    @Published var gap: Double = 0

    /// The live model of the running feature; the Window Layout widget writes the shared gap through it.
    static weak var current: WindowSnapSettingsModel?

    let store: FeatureDefaults
    var onHotkeysChanged: () -> Void = {}
    var onDragChanged: () -> Void = {}
    private var shortcutObserver: ShortcutChangeObserver?

    init(store: FeatureDefaults) {
        self.store = store
        WindowSnapHotkeys.migrateLegacyDefaults(store: store)
        reload()
        shortcutObserver = ShortcutChangeObserver(matching: { $0.hasPrefix("window-snap.") }) { [weak self] in
            guard let self else { return }
            self.reload()
            self.onHotkeysChanged()
        }
    }

    func reload() {
        var result: [WindowSnapAction: Hotkey] = [:]
        for action in WindowSnapAction.allCases {
            if let stored: StoredHotkey = store.value("hotkey.\(action.rawValue)") {
                if let hotkey = stored.hotkey { result[action] = hotkey }
            } else if let fallback = WindowSnapHotkeys.defaults[action] {
                result[action] = fallback
            }
        }
        hotkeys = result
        dragToEdge = store.bool("dragToEdge", default: true)
        gap = store.double("gap", default: 0)
    }

    func setHotkey(_ hotkey: Hotkey?, for action: WindowSnapAction) {
        store.setValue(StoredHotkey(hotkey: hotkey), for: "hotkey.\(action.rawValue)")
        hotkeys[action] = hotkey
        onHotkeysChanged()
    }

    func resetHotkeys() {
        for action in WindowSnapAction.allCases { store.remove("hotkey.\(action.rawValue)") }
        reload()
        onHotkeysChanged()
    }

    func setDragToEdge(_ value: Bool) {
        dragToEdge = value
        store.set(value, for: "dragToEdge")
        onDragChanged()
    }

    func setGap(_ value: Double) {
        gap = value
        store.set(value, for: "gap")
        WindowSnapService.shared.gap = CGFloat(value)
    }
}

@MainActor
final class WindowSnapFeature: AppFeature {
    let id = "window-snap"
    var title: String { L10n.tr("Pencere yaslama") }
    var summary: String { L10n.tr("Pencereleri kısayolla veya ekran kenarına sürükleyerek yarım, çeyrek ve üçte bir boyutlara yasla.") }
    let symbol = "rectangle.lefthalf.inset.filled"
    let category: FeatureCategory = .productivity
    let defaultEnabled = false
    var requirements: [FeatureRequirement] { [.accessibility] }

    private let service: WindowSnapService
    private var context: FeatureContext?
    private var model: WindowSnapSettingsModel?
    private var dragMonitor: WindowSnapDragMonitor?
    private var registeredIDs: [String] = []
    private var started = false

    init(service: WindowSnapService = .shared) { self.service = service }

    static func hotkeyID(_ action: WindowSnapAction) -> String { "window-snap.\(action.rawValue)" }

    private func ensureModel(defaults: UserDefaults) -> WindowSnapSettingsModel {
        if let model { return model }
        let created = WindowSnapSettingsModel(store: FeatureDefaults(featureID: id, defaults: defaults))
        WindowSnapSettingsModel.current = created
        created.onHotkeysChanged = { [weak self] in self?.registerHotkeys() }
        created.onDragChanged = { [weak self] in self?.refreshDragMonitor() }
        model = created
        return created
    }

    func start(context: FeatureContext) {
        stop()
        self.context = context
        let model = ensureModel(defaults: context.defaults)
        model.reload()
        service.gap = CGFloat(model.gap)
        service.beginTracking()
        started = true
        registerHotkeys()
        refreshDragMonitor()
    }

    func stop() {
        if started { service.endTracking() }
        started = false
        unregisterHotkeys()
        dragMonitor?.stop()
        dragMonitor = nil
    }

    private func registerHotkeys() {
        guard let context, let model else { return }
        unregisterHotkeys()
        var failed: Set<WindowSnapAction> = []
        for action in WindowSnapAction.allCases {
            guard let hotkey = model.hotkeys[action] else { continue }
            let hotkeyID = Self.hotkeyID(action)
            let ok = context.hotkeys.register(id: hotkeyID, hotkey: hotkey) { [weak self] in
                self?.run(action)
            }
            if ok { registeredIDs.append(hotkeyID) } else { failed.insert(action) }
        }
        model.failed = failed
    }

    private func unregisterHotkeys() {
        for hotkeyID in registeredIDs { context?.hotkeys.unregister(id: hotkeyID) }
        registeredIDs = []
    }

    private func refreshDragMonitor() {
        guard started, let model else { return }
        if model.dragToEdge {
            let monitor = dragMonitor ?? WindowSnapDragMonitor(service: service)
            dragMonitor = monitor
            monitor.start()
        } else {
            dragMonitor?.stop()
            dragMonitor = nil
        }
    }

    private func run(_ action: WindowSnapAction) {
        if service.perform(action) == .permissionRequired { service.presentPermissionExplanation() }
    }

    func paletteCommands() -> [PaletteCommand] {
        let hotkeys = model?.hotkeys ?? WindowSnapHotkeys.defaults
        return WindowSnapAction.allCases.map { action in
            PaletteCommand(id: "window-snap.\(action.rawValue)", title: action.title,
                           subtitle: hotkeys[action]?.displayString ?? L10n.tr("Pencere yaslama"),
                           symbol: action.symbol, action: { [weak self] in self?.run(action) })
        }
    }

    func settingsContent() -> AnyView? {
        let model = ensureModel(defaults: context?.defaults ?? .standard)
        return AnyView(WindowSnapSettingsView(model: model))
    }
}

private struct WindowSnapSettingsView: View {
    @ObservedObject var model: WindowSnapSettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L10n.tr("Kenara sürükleyince yasla"), isOn: Binding(
                get: { model.dragToEdge }, set: { model.setDragToEdge($0) }))
                .font(.system(size: 12, weight: .medium, design: .rounded))
            Picker(L10n.tr("Pencereler arası boşluk"), selection: Binding(
                get: { model.gap }, set: { model.setGap($0) })) {
                ForEach(WindowSnapGeometry.gapOptions, id: \.self) { value in
                    Text(value == 0 ? L10n.tr("Yok") : L10n.tr("\(Int(value)) pt")).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .font(.system(size: 12, weight: .medium, design: .rounded))

            ForEach(WindowSnapAction.allCases, id: \.self) { action in
                HStack(spacing: 8) {
                    Image(systemName: action.symbol).frame(width: 18).foregroundStyle(.secondary)
                    Text(action.title).font(.system(size: 12, weight: .medium, design: .rounded))
                    if model.failed.contains(action) {
                        Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.orange)
                            .labelStyle(.titleAndIcon)
                    }
                    Spacer(minLength: 8)
                    HotkeyRecorderField(hotkey: Binding(
                        get: { model.hotkeys[action] },
                        set: { model.setHotkey($0, for: action) }))
                }
            }
            Button(L10n.tr("Varsayılan kısayollara dön")) { model.resetHotkeys() }
                .controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }
}
