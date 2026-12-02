import AppKit
import Carbon
import MacMaxxingCore
import SwiftUI

@MainActor
final class QuickTerminalFeature: AppFeature {
    nonisolated static let featureID = "quick-terminal"
    static let hotkeyKey = "hotkey"
    static let hotkeyClearedKey = "hotkeyCleared"
    /// ⌃⌥T
    static let defaultHotkey = Hotkey(keyCode: UInt32(kVK_ANSI_T), modifiers: UInt32(controlKey | optionKey))

    let id = QuickTerminalFeature.featureID
    var title: String { L10n.tr("Hızlı terminal") }
    var summary: String { L10n.tr("Kısayolla menü çubuğunun altından açılan cam panelde komut çalıştırır.") }
    let symbol = "terminal"
    let category = FeatureCategory.developer
    let defaultEnabled = false

    private var context: FeatureContext?
    private var controller: QuickTerminalController?
    private var session: QuickTerminalSession?

    static func hotkey(in store: FeatureDefaults) -> Hotkey? {
        if store.bool(hotkeyClearedKey) { return nil }
        return store.value(hotkeyKey, as: Hotkey.self) ?? defaultHotkey
    }

    func start(context: FeatureContext) {
        self.context = context
        let store = FeatureDefaults(featureID: id, defaults: context.defaults)
        let session = QuickTerminalSession(store: store)
        self.session = session
        controller = QuickTerminalController(
            session: session,
            appearance: { SettingsStore().load().dashboardAppearance },
            addToShelf: { context.addTextToShelf($0) })
        applyHotkey()
    }

    func stop() {
        context?.hotkeys.unregister(id: id)
        controller?.tearDown()
        controller = nil
        session?.shutdown()
        session = nil
        context = nil
    }

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: "quick-terminal.toggle", title: L10n.tr("Hızlı terminali aç"),
                        subtitle: L10n.tr("Menü çubuğunun altında komut çalıştır"), symbol: symbol,
                        action: { [weak self] in self?.controller?.show() })]
    }

    func settingsContent() -> AnyView? {
        let store = FeatureDefaults(featureID: id, defaults: context?.defaults ?? .standard)
        return AnyView(QuickTerminalSettingsView(
            store: store,
            onHotkeyChange: { [weak self] in self?.applyHotkey() },
            onCommandsChange: { [weak self] in self?.session?.reload() },
            onClearHistory: { [weak self] in self?.session?.clearHistory() }))
    }

    private func applyHotkey() {
        guard let context else { return }
        let store = FeatureDefaults(featureID: id, defaults: context.defaults)
        if let hotkey = Self.hotkey(in: store) {
            context.hotkeys.register(id: id, hotkey: hotkey) { [weak self] in self?.controller?.toggle() }
        } else {
            context.hotkeys.unregister(id: id)
        }
    }
}

private struct QuickTerminalSettingsView: View {
    let store: FeatureDefaults
    let onHotkeyChange: () -> Void
    let onCommandsChange: () -> Void
    let onClearHistory: () -> Void
    @State private var hotkey: Hotkey?
    @State private var commands: [QuickCommand]

    init(store: FeatureDefaults, onHotkeyChange: @escaping () -> Void, onCommandsChange: @escaping () -> Void,
         onClearHistory: @escaping () -> Void) {
        self.store = store
        self.onHotkeyChange = onHotkeyChange
        self.onCommandsChange = onCommandsChange
        self.onClearHistory = onClearHistory
        _hotkey = State(initialValue: QuickTerminalFeature.hotkey(in: store))
        _commands = State(initialValue: store.value(QuickTerminalSession.quickCommandsKey, as: [QuickCommand].self) ?? [])
    }

    /// First problem of any row, by position.
    private var problems: [UUID: QuickCommandRules.Problem] {
        var result: [UUID: QuickCommandRules.Problem] = [:]
        for command in commands {
            let others = commands.filter { $0.id != command.id }
            if case .failure(let problem) = QuickCommandRules.validate(command, existing: others) { result[command.id] = problem }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("Açma kısayolu")).font(.system(size: 12, weight: .medium, design: .rounded))
                Spacer()
                HotkeyRecorderField(hotkey: $hotkey)
            }
            Divider()
            HStack {
                Text(L10n.tr("Hızlı komutlar")).font(.system(size: 12, weight: .semibold, design: .rounded))
                Spacer()
                Text(verbatim: "\(commands.count)/\(QuickCommandRules.maxCommands)")
                    .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
            }
            ForEach($commands) { $command in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        TextField(L10n.tr("Ad"), text: $command.name).frame(width: 110)
                        TextField(L10n.tr("Komut"), text: $command.command)
                            .font(.system(size: 12, design: .monospaced))
                        Button {
                            commands.removeAll { $0.id == command.id }
                        } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help(L10n.tr("Hızlı komutu kaldır"))
                        .accessibilityLabel(L10n.tr("Hızlı komutu kaldır"))
                    }
                    TextField(L10n.tr("Klasör (isteğe bağlı)"), text: Binding(
                        get: { command.directory ?? "" }, set: { command.directory = $0.isEmpty ? nil : $0 }))
                        .font(.system(size: 11, design: .monospaced))
                    if let problem = problems[command.id] {
                        Text(verbatim: problem.message).font(.system(size: 11)).foregroundStyle(.red)
                    }
                }
                .textFieldStyle(.roundedBorder)
            }
            HStack {
                Button(L10n.tr("Komut ekle")) {
                    commands.append(QuickCommand(name: L10n.tr("Yeni komut"), command: "", directory: nil))
                }
                .disabled(commands.count >= QuickCommandRules.maxCommands)
                Spacer()
                Button(L10n.tr("Geçmişi temizle"), action: onClearHistory)
            }
        }
        .onReceive(ShortcutRegistry.changes) { note in
            if ShortcutRegistry.changedID(note) == QuickTerminalFeature.featureID {
                hotkey = QuickTerminalFeature.hotkey(in: store)
            }
        }
        .onChange(of: hotkey) { _, value in
            guard value != QuickTerminalFeature.hotkey(in: store) else { return }
            store.setValue(value, for: QuickTerminalFeature.hotkeyKey)
            store.set(value == nil, for: QuickTerminalFeature.hotkeyClearedKey)
            onHotkeyChange()
        }
        .onChange(of: commands) { _, _ in
            // Only a fully valid list is stored; invalid rows keep their message until fixed.
            guard problems.isEmpty else { return }
            let cleaned = commands.compactMap { command -> QuickCommand? in
                if case .success(let value) = QuickCommandRules.validate(command, existing: commands.filter { $0.id != command.id }) { return value }
                return nil
            }
            store.setValue(cleaned, for: QuickTerminalSession.quickCommandsKey)
            onCommandsChange()
        }
    }
}
