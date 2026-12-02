import AppKit
import MacMaxxingCore
import SwiftUI

@MainActor
final class FloatingShelfFeature: AppFeature {
    nonisolated static let featureID = "floating-shelf"
    static let hotkeyKey = "hotkey"
    static let sensitivityKey = "sensitivity"

    let id = FloatingShelfFeature.featureID
    var title: String { L10n.tr("Yüzen raf") }
    var summary: String { L10n.tr("Dosya sürüklerken fareyi sallayınca imlecin altında küçük bir raf açılır.") }
    let symbol = "tray.and.arrow.down"
    let category = FeatureCategory.files
    let defaultEnabled = true

    private var context: FeatureContext?
    private var controller: FloatingShelfController?
    private var monitor: FloatingShelfMonitor?
    private var store: FeatureDefaults?

    func start(context: FeatureContext) {
        self.context = context
        let store = FeatureDefaults(featureID: id, defaults: context.defaults)
        self.store = store
        let controller = FloatingShelfController(
            addFiles: { context.addFilesToShelf($0) },
            addText: { context.addTextToShelf($0) })
        self.controller = controller
        let monitor = FloatingShelfMonitor(requiredReversals: Self.sensitivity(in: store).reversals)
        monitor.onShake = { [weak controller] point in controller?.show(at: point) }
        monitor.onDragEnd = { [weak controller] in controller?.dragEnded() }
        monitor.start()
        self.monitor = monitor
        applyHotkey()
    }

    func stop() {
        monitor?.stop()
        monitor = nil
        controller?.tearDown()
        controller = nil
        context?.hotkeys.unregister(id: id)
        context = nil
        store = nil
    }

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: "floating-shelf.open", title: L10n.tr("Yüzen rafı aç"),
                        subtitle: L10n.tr("Rafı imlecin yanında göster"), symbol: symbol,
                        action: { [weak self] in self?.controller?.showAtPointer() })]
    }

    func settingsContent() -> AnyView? {
        AnyView(FloatingShelfSettingsView(
            store: FeatureDefaults(featureID: id, defaults: context?.defaults ?? .standard),
            onSensitivityChange: { [weak self] in self?.applySensitivity() },
            onHotkeyChange: { [weak self] in self?.applyHotkey() }))
    }

    static func sensitivity(in store: FeatureDefaults) -> DragShakeSensitivity {
        store.string(sensitivityKey).flatMap(DragShakeSensitivity.init(rawValue:)) ?? .medium
    }

    private func applySensitivity() {
        guard let store, let monitor else { return }
        monitor.requiredReversals = Self.sensitivity(in: store).reversals
    }

    private func applyHotkey() {
        guard let store, let context else { return }
        if let hotkey = store.value(Self.hotkeyKey, as: Hotkey.self) {
            context.hotkeys.register(id: id, hotkey: hotkey) { [weak self] in self?.controller?.showAtPointer() }
        } else {
            context.hotkeys.unregister(id: id)
        }
    }
}

private struct FloatingShelfSettingsView: View {
    let store: FeatureDefaults
    let onSensitivityChange: () -> Void
    let onHotkeyChange: () -> Void
    @State private var sensitivity: DragShakeSensitivity
    @State private var hotkey: Hotkey?

    init(store: FeatureDefaults, onSensitivityChange: @escaping () -> Void, onHotkeyChange: @escaping () -> Void) {
        self.store = store
        self.onSensitivityChange = onSensitivityChange
        self.onHotkeyChange = onHotkeyChange
        _sensitivity = State(initialValue: FloatingShelfFeature.sensitivity(in: store))
        _hotkey = State(initialValue: store.value(FloatingShelfFeature.hotkeyKey, as: Hotkey.self))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("Sallama hassasiyeti")).font(.system(size: 12, weight: .medium, design: .rounded))
                Spacer()
                Picker("", selection: $sensitivity) {
                    ForEach(DragShakeSensitivity.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
                .accessibilityLabel(L10n.tr("Sallama hassasiyeti"))
            }
            HStack {
                Text(L10n.tr("Rafı açma kısayolu")).font(.system(size: 12, weight: .medium, design: .rounded))
                Spacer()
                HotkeyRecorderField(hotkey: $hotkey)
            }
        }
        .onChange(of: sensitivity) { _, value in
            store.set(value.rawValue, for: FloatingShelfFeature.sensitivityKey)
            onSensitivityChange()
        }
        .onReceive(ShortcutRegistry.changes) { note in
            if ShortcutRegistry.changedID(note) == FloatingShelfFeature.featureID {
                hotkey = store.value(FloatingShelfFeature.hotkeyKey, as: Hotkey.self)
            }
        }
        .onChange(of: hotkey) { _, value in
            guard value != store.value(FloatingShelfFeature.hotkeyKey, as: Hotkey.self) else { return }
            store.setValue(value, for: FloatingShelfFeature.hotkeyKey)
            onHotkeyChange()
        }
    }
}
