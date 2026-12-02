import AppKit
import MacMaxxingCore
import SwiftUI

@MainActor
final class MenuBarCenterFeature: AppFeature {
    nonisolated static let featureID = "menu-bar-center"

    /// The running instance; the status item's click handler asks it whether it wants the click.
    private(set) static weak var active: MenuBarCenterFeature?

    let id = MenuBarCenterFeature.featureID
    var title: String { L10n.tr("Menü çubuğu kontrol merkezi") }
    var summary: String { L10n.tr("Menü çubuğu simgesinden açılan cam panelde çalan müzik, Uyanık Tut, odak sayacı ve kısayollar.") }
    let symbol = "square.grid.2x2"
    let category = FeatureCategory.island
    let defaultEnabled = true

    private var context: FeatureContext?
    private var controller: MenuBarCenterController?
    private var settings: MenuBarCenterSettings?

    func start(context: FeatureContext) {
        self.context = context
        let settings = MenuBarCenterSettings(store: FeatureDefaults(featureID: id, defaults: context.defaults))
        self.settings = settings
        controller = MenuBarCenterController(context: context, tiles: { settings.tiles })
        Self.active = self
        applyHotkey()
    }

    func stop() {
        controller?.tearDown()
        controller = nil
        context?.hotkeys.unregister(id: id)
        context = nil
        settings = nil
        if Self.active === self { Self.active = nil }
    }

    /// Returns true when the click was taken by the control center and must not open the island.
    static func handleStatusItemClick(optionHeld: Bool) -> Bool {
        guard let feature = active, let settings = feature.settings, let controller = feature.controller else { return false }
        switch MenuBarClickRouter.route(setting: settings.clickAction, optionHeld: optionHeld) {
        case .controlCenter:
            controller.toggle()
            return true
        case .island:
            controller.hide()
            return false
        }
    }

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: "menu-bar-center.open", title: L10n.tr("Menü çubuğu kontrol merkezini aç"),
                        subtitle: L10n.tr("Canlı kontrol panelini göster"), symbol: symbol,
                        action: { [weak self] in self?.controller?.show() })]
    }

    func settingsContent() -> AnyView? {
        AnyView(MenuBarCenterSettingsView(
            settings: MenuBarCenterSettings(store: FeatureDefaults(featureID: id, defaults: context?.defaults ?? .standard)),
            onHotkeyChange: { [weak self] in self?.applyHotkey() }))
    }

    private func applyHotkey() {
        guard let settings, let context else { return }
        if let hotkey = settings.store.value(MenuBarCenterSettings.hotkeyKey, as: Hotkey.self) {
            context.hotkeys.register(id: id, hotkey: hotkey) { [weak self] in self?.controller?.toggle() }
        } else {
            context.hotkeys.unregister(id: id)
        }
    }
}

private struct MenuBarCenterSettingsView: View {
    let settings: MenuBarCenterSettings
    let onHotkeyChange: () -> Void
    @State private var preset: MenuBarCenterPreset
    @State private var click: MenuBarClickAction
    @State private var custom: [MenuBarTile]
    @State private var hotkey: Hotkey?

    init(settings: MenuBarCenterSettings, onHotkeyChange: @escaping () -> Void) {
        self.settings = settings
        self.onHotkeyChange = onHotkeyChange
        _preset = State(initialValue: settings.preset)
        _click = State(initialValue: settings.clickAction)
        _custom = State(initialValue: settings.customTiles)
        _hotkey = State(initialValue: settings.store.value(MenuBarCenterSettings.hotkeyKey, as: Hotkey.self))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(L10n.tr("Menü çubuğu simgesine tıklayınca")) {
                Picker("", selection: $click) {
                    ForEach(MenuBarClickAction.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(width: 210)
            }
            Text(click == .island
                 ? L10n.tr("Kontrol merkezini ⌥ basılıyken tıklayarak açabilirsin.")
                 : L10n.tr("Adayı ⌥ basılıyken tıklayarak açabilirsin."))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
            row(L10n.tr("Düzen")) {
                Picker("", selection: $preset) {
                    ForEach(MenuBarCenterPreset.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 270)
            }
            if preset == .custom { customEditor }
            row(L10n.tr("Açma kısayolu")) { HotkeyRecorderField(hotkey: $hotkey) }
        }
        .onChange(of: click) { _, value in settings.clickAction = value }
        .onChange(of: preset) { _, value in settings.preset = value }
        .onChange(of: custom) { _, value in settings.customTiles = value }
        .onReceive(ShortcutRegistry.changes) { note in
            if ShortcutRegistry.changedID(note) == MenuBarCenterFeature.featureID {
                hotkey = settings.store.value(MenuBarCenterSettings.hotkeyKey, as: Hotkey.self)
            }
        }
        .onChange(of: hotkey) { _, value in
            guard value != settings.store.value(MenuBarCenterSettings.hotkeyKey, as: Hotkey.self) else { return }
            settings.store.setValue(value, for: MenuBarCenterSettings.hotkeyKey)
            onHotkeyChange()
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack {
            Text(title).font(.system(size: 12, weight: .medium, design: .rounded))
            Spacer()
            content()
        }
    }

    private var customEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(custom.enumerated()), id: \.element) { index, tile in
                HStack(spacing: 6) {
                    Image(systemName: tile.symbol).frame(width: 18)
                    Text(tile.title).font(.system(size: 12, design: .rounded))
                    Spacer()
                    Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0).accessibilityLabel(L10n.tr("Yukarı taşı"))
                    Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == custom.count - 1).accessibilityLabel(L10n.tr("Aşağı taşı"))
                    Button { custom.remove(at: index) } label: { Image(systemName: "minus.circle") }
                        .accessibilityLabel(L10n.tr("Kaldır"))
                }
                .buttonStyle(.borderless)
            }
            let unused = MenuBarTile.allCases.filter { !custom.contains($0) }
            if !unused.isEmpty {
                Text(L10n.tr("Ekle")).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                ForEach(unused) { tile in
                    Button { custom.append(tile) } label: {
                        Label(tile.title, systemImage: "plus.circle").font(.system(size: 12, design: .rounded))
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.quaternary))
    }

    private func move(_ index: Int, by offset: Int) {
        let target = index + offset
        guard custom.indices.contains(index), custom.indices.contains(target) else { return }
        custom.swapAt(index, target)
    }
}
