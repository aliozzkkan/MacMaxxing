import AppKit
import MacMaxxingCore
import SwiftUI

/// Calls back when the pointer enters the chevron.
private final class MenuBarHoverTracker: NSObject {
    var onEnter: () -> Void = {}
    @objc func mouseEntered(with event: NSEvent) { onEnter() }
}

/// The real status items: a chevron button the user clicks, and a thin separator that grows to hide
/// everything left of it. Only items MacMaxxing created are ever touched.
@MainActor
final class MenuBarSeparatorItems: MenuBarSeparatorControlling {
    private let bar = NSStatusBar.system
    private var toggleItem: NSStatusItem?
    private var separatorItem: NSStatusItem?
    private let tracker = MenuBarHoverTracker()
    private let onToggle: () -> Void

    init(onToggle: @escaping () -> Void, onHover: @escaping () -> Void) {
        self.onToggle = onToggle
        tracker.onEnter = onHover
        // Created first so the separator lands to the left of the chevron.
        let toggle = bar.statusItem(withLength: NSStatusItem.variableLength)
        toggle.autosaveName = "macmaxxing.organizer.chevron"
        if let button = toggle.button {
            button.target = self
            button.action = #selector(toggleClicked)
            button.sendAction(on: [.leftMouseUp])
            button.addTrackingArea(NSTrackingArea(rect: .zero,
                                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                                  owner: tracker, userInfo: nil))
            button.toolTip = L10n.tr("Gizli menü çubuğu simgelerini göster veya gizle")
        }
        toggleItem = toggle
        let separator = bar.statusItem(withLength: MenuBarOrganizerLengths.expanded)
        separator.autosaveName = "macmaxxing.organizer.separator"
        if let button = separator.button {
            button.image = NSImage(systemSymbolName: "line.diagonal", accessibilityDescription: nil)
            button.image?.isTemplate = true
            button.alphaValue = 0.45
            button.isEnabled = false
        }
        separatorItem = separator
        setChevron(collapsed: false)
    }

    @objc private func toggleClicked() { onToggle() }

    func setSeparatorLength(_ length: CGFloat) {
        separatorItem?.length = length
        // Nothing to draw while the item is huge.
        separatorItem?.button?.image = length > MenuBarOrganizerLengths.expanded * 4
            ? nil : NSImage(systemSymbolName: "line.diagonal", accessibilityDescription: nil)
    }

    func setChevron(collapsed: Bool) {
        let name = collapsed ? "chevron.left" : "chevron.right"
        let label = collapsed ? L10n.tr("Gizli simgeleri göster") : L10n.tr("Simgeleri gizle")
        toggleItem?.button?.image = NSImage(systemSymbolName: name, accessibilityDescription: label)
        toggleItem?.button?.setAccessibilityLabel(label)
    }

    func geometry() -> MenuBarOrganizerGeometry? {
        guard let toggleWindow = toggleItem?.button?.window else { return nil }
        let screen = toggleWindow.screen?.frame ?? NSScreen.main?.frame ?? .zero
        return MenuBarOrganizerGeometry(toggleFrame: toggleWindow.frame,
                                        separatorFrame: separatorItem?.button?.window?.frame,
                                        screenFrame: screen)
    }

    func remove() {
        if let toggleItem { bar.removeStatusItem(toggleItem) }
        if let separatorItem { bar.removeStatusItem(separatorItem) }
        toggleItem = nil
        separatorItem = nil
    }
}

@MainActor
final class MenuBarOrganizerFeature: AppFeature {
    nonisolated static let featureID = "menu-bar-organizer"
    static let autoCollapseKey = "autoCollapseSeconds"
    static let hoverKey = "expandOnHover"
    static let startHiddenKey = "startHidden"
    static let hotkeyKey = "hotkey"

    let id = MenuBarOrganizerFeature.featureID
    var title: String { L10n.tr("Menü çubuğu düzenleyici") }
    var summary: String { L10n.tr("Seçtiğin menü çubuğu simgelerini bir oka tıklayarak gizler ve gösterir.") }
    let symbol = "chevron.left.2"
    let category = FeatureCategory.island
    let defaultEnabled = false

    private var context: FeatureContext?
    private var coordinator: MenuBarOrganizerCoordinator?
    private var items: MenuBarSeparatorItems?
    private var ticker: Timer?
    private var screenObserver: NSObjectProtocol?

    static func config(in store: FeatureDefaults) -> MenuBarOrganizerConfig {
        let seconds = store.integer(autoCollapseKey, default: 10)
        return MenuBarOrganizerConfig(autoCollapseSeconds: seconds > 0 ? seconds : nil,
                                      expandOnHover: store.bool(hoverKey, default: false))
    }

    func start(context: FeatureContext) {
        self.context = context
        let store = FeatureDefaults(featureID: id, defaults: context.defaults)
        let items = MenuBarSeparatorItems(
            onToggle: { [weak self] in self?.toggle() },
            onHover: { [weak self] in self?.coordinator?.hoverEntered(); self?.syncTicker() })
        self.items = items
        let coordinator = MenuBarOrganizerCoordinator(controller: items, config: Self.config(in: store))
        self.coordinator = coordinator
        coordinator.start(collapsed: store.bool(Self.startHiddenKey, default: true))
        syncTicker()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.coordinator?.verifySafety(); self?.syncTicker() }
        }
        applyHotkey()
    }

    func stop() {
        ticker?.invalidate()
        ticker = nil
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        context?.hotkeys.unregister(id: id)
        coordinator?.stop()
        coordinator = nil
        items = nil
        context = nil
    }

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: "menu-bar-organizer.toggle", title: L10n.tr("Gizli menü çubuğu simgelerini aç / kapat"),
                        subtitle: L10n.tr("Menü çubuğu düzenleyici"), symbol: symbol,
                        action: { [weak self] in self?.toggle() })]
    }

    func settingsContent() -> AnyView? {
        AnyView(MenuBarOrganizerSettingsView(
            store: FeatureDefaults(featureID: id, defaults: context?.defaults ?? .standard),
            onChange: { [weak self] in self?.reloadConfig() },
            onHotkeyChange: { [weak self] in self?.applyHotkey() }))
    }

    private func toggle() {
        coordinator?.toggle()
        syncTicker()
    }

    private func reloadConfig() {
        guard let context else { return }
        coordinator?.config = Self.config(in: FeatureDefaults(featureID: id, defaults: context.defaults))
        syncTicker()
    }

    /// The timer exists only while the bar is expanded and auto-collapse is on.
    private func syncTicker() {
        guard coordinator?.needsTicker == true else {
            ticker?.invalidate()
            ticker = nil
            return
        }
        guard ticker == nil else { return }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard SystemActivityGate.shared.isActive else { return }
            MainActor.assumeIsolated {
                self?.coordinator?.tick()
                self?.syncTicker()
            }
        }
        ticker?.tolerance = 0.2
    }

    private func applyHotkey() {
        guard let context else { return }
        let store = FeatureDefaults(featureID: id, defaults: context.defaults)
        if let hotkey = store.value(Self.hotkeyKey, as: Hotkey.self) {
            context.hotkeys.register(id: id, hotkey: hotkey) { [weak self] in self?.toggle() }
        } else {
            context.hotkeys.unregister(id: id)
        }
    }
}

private struct MenuBarOrganizerSettingsView: View {
    let store: FeatureDefaults
    let onChange: () -> Void
    let onHotkeyChange: () -> Void
    @State private var autoCollapse: Int
    @State private var hover: Bool
    @State private var startHidden: Bool
    @State private var hotkey: Hotkey?

    init(store: FeatureDefaults, onChange: @escaping () -> Void, onHotkeyChange: @escaping () -> Void) {
        self.store = store
        self.onChange = onChange
        self.onHotkeyChange = onHotkeyChange
        _autoCollapse = State(initialValue: store.integer(MenuBarOrganizerFeature.autoCollapseKey, default: 10))
        _hover = State(initialValue: store.bool(MenuBarOrganizerFeature.hoverKey, default: false))
        _startHidden = State(initialValue: store.bool(MenuBarOrganizerFeature.startHiddenKey, default: true))
        _hotkey = State(initialValue: store.value(MenuBarOrganizerFeature.hotkeyKey, as: Hotkey.self))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            diagram
            Text(L10n.tr("⌘ tuşuna basılı tutarak bir simgeyi çubuktaki ince çizginin soluna sürükle; o simge oku kapatınca gizlenir. Çizginin sağındaki simgeler hep görünür kalır."))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            row(L10n.tr("Otomatik gizle")) {
                Picker("", selection: $autoCollapse) {
                    ForEach(MenuBarOrganizerConfig.autoCollapseChoices, id: \.self) { seconds in
                        Text(seconds == 0 ? L10n.tr("Asla") : L10n.tr("\(seconds) sn")).tag(seconds)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 240)
            }
            Toggle(L10n.tr("Okun üzerine gelince göster"), isOn: $hover)
            Toggle(L10n.tr("Başlangıçta gizli"), isOn: $startHidden)
            row(L10n.tr("Aç / kapat kısayolu")) { HotkeyRecorderField(hotkey: $hotkey) }
        }
        .onChange(of: autoCollapse) { _, value in store.set(value, for: MenuBarOrganizerFeature.autoCollapseKey); onChange() }
        .onChange(of: hover) { _, value in store.set(value, for: MenuBarOrganizerFeature.hoverKey); onChange() }
        .onChange(of: startHidden) { _, value in store.set(value, for: MenuBarOrganizerFeature.startHiddenKey) }
        .onReceive(ShortcutRegistry.changes) { note in
            if ShortcutRegistry.changedID(note) == MenuBarOrganizerFeature.featureID {
                hotkey = store.value(MenuBarOrganizerFeature.hotkeyKey, as: Hotkey.self)
            }
        }
        .onChange(of: hotkey) { _, value in
            guard value != store.value(MenuBarOrganizerFeature.hotkeyKey, as: Hotkey.self) else { return }
            store.setValue(value, for: MenuBarOrganizerFeature.hotkeyKey)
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

    /// A schematic menu bar: hidden icons, the separator, the chevron and the icons that stay.
    private var diagram: some View {
        HStack(spacing: 8) {
            ForEach(["bubble.left.fill", "cloud.fill", "externaldrive.fill"], id: \.self) { name in
                Image(systemName: name).foregroundStyle(.tertiary)
            }
            Image(systemName: "line.diagonal").foregroundStyle(.secondary)
            Image(systemName: "chevron.right").foregroundStyle(.primary)
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Image(systemName: "clock")
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(Capsule().fill(.quaternary.opacity(0.5)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Soldaki simgeler gizlenir, sağdakiler görünür kalır"))
    }
}
