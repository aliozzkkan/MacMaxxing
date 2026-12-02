import AppKit
import MacMaxxingCore
import SwiftUI

/// Settings state shared between the feature and its SwiftUI controls.
@MainActor
final class ActionRingSettingsModel: ObservableObject {
    @Published var hotkey: Hotkey?
    @Published var hotkeyFailed = false
    @Published var slotIDs: [String]
    @Published var pinOnTap: Bool

    let store: ActionRingStore
    var commands: () -> [PaletteCommand] = { [] }
    var onHotkeyChanged: () -> Void = {}
    private var shortcutObserver: ShortcutChangeObserver?

    init(store: ActionRingStore) {
        self.store = store
        hotkey = store.hotkey
        slotIDs = store.slotIDs
        pinOnTap = store.pinOnTap
        shortcutObserver = ShortcutChangeObserver(ids: [ActionRingFeature.hotkeyID]) { [weak self] in
            guard let self else { return }
            self.hotkey = self.store.hotkey
            self.onHotkeyChanged()
        }
    }

    func reload() {
        hotkey = store.hotkey
        slotIDs = store.slotIDs
        pinOnTap = store.pinOnTap
    }

    func setHotkey(_ value: Hotkey?) {
        store.setHotkey(value)
        hotkey = value
        onHotkeyChanged()
    }

    func setPinOnTap(_ value: Bool) {
        pinOnTap = value
        store.setPinOnTap(value)
    }

    func setSlot(_ index: Int, to id: String) {
        guard slotIDs.indices.contains(index) else { return }
        slotIDs[index] = id
        store.setSlotIDs(slotIDs)
    }

    func clearSlot(_ index: Int) { setSlot(index, to: "") }

    func moveSlot(_ index: Int, by delta: Int) {
        let target = index + delta
        guard slotIDs.indices.contains(index), slotIDs.indices.contains(target) else { return }
        slotIDs.swapAt(index, target)
        store.setSlotIDs(slotIDs)
    }

    func resetSlots() {
        store.resetSlots()
        slotIDs = store.slotIDs
    }

    /// Commands the user may put into a slot: the ring's own actions first, then the app's commands.
    func pickableItems() -> [(id: String, title: String, symbol: String)] {
        var result = ActionRingBuiltin.allCases.map { (id: $0.rawValue, title: $0.title, symbol: $0.symbol) }
        result += ActionRingResolver.pickableCommands(from: commands()).map { (id: $0.id, title: $0.title, symbol: $0.symbol) }
        return result
    }

    func display(for id: String) -> (title: String, symbol: String, missing: Bool)? {
        if id.isEmpty { return nil }
        if let builtin = ActionRingBuiltin(rawValue: id) { return (builtin.title, builtin.symbol, false) }
        if let command = commands().first(where: { $0.id == id }) { return (command.title, command.symbol, false) }
        return (L10n.tr("Kullanılamıyor"), "questionmark", true)
    }
}

@MainActor
final class ActionRingFeature: AppFeature {
    static let featureID = "action-ring"
    static let hotkeyID = "action-ring"

    let id = ActionRingFeature.featureID
    var title: String { L10n.tr("Eylem halkası") }
    var summary: String { L10n.tr("Kısayola basılı tutup imleci bir eyleme doğru çekerek komutları imlecin yanında çalıştır.") }
    let symbol = "circle.hexagongrid"
    let category: FeatureCategory = .productivity
    let defaultEnabled = false

    private var context: FeatureContext?
    private var controller: ActionRingController?
    private var model: ActionRingSettingsModel?

    private func ensureModel(context: FeatureContext?) -> ActionRingSettingsModel {
        if let model { return model }
        let defaults = context?.defaults ?? .standard
        let created = ActionRingSettingsModel(store: ActionRingStore(store: FeatureDefaults(featureID: id, defaults: defaults)))
        created.onHotkeyChanged = { [weak self] in self?.registerHotkey() }
        model = created
        return created
    }

    func start(context: FeatureContext) {
        stop()
        self.context = context
        let model = ensureModel(context: context)
        model.commands = { context.allPaletteCommands() }
        model.reload()
        controller = ActionRingController(context: context)
        registerHotkey()
    }

    func stop() {
        context?.hotkeys.unregister(id: Self.hotkeyID)
        controller?.tearDown()
        controller = nil
    }

    private func registerHotkey() {
        guard let context, let controller, let model else { return }
        context.hotkeys.unregister(id: Self.hotkeyID)
        model.hotkeyFailed = false
        guard let hotkey = model.hotkey else { return }
        let ok = context.hotkeys.register(id: Self.hotkeyID, hotkey: hotkey,
                                          onPress: { [weak controller] in controller?.hotkeyPressed() },
                                          onRelease: { [weak controller] in controller?.hotkeyReleased() })
        model.hotkeyFailed = !ok
    }

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: "action-ring.show", title: L10n.tr("Eylem halkasını göster"),
                        subtitle: L10n.tr("İmlecin yanında aç"), symbol: symbol,
                        action: { [weak self] in self?.controller?.showPinned() })]
    }

    func settingsContent() -> AnyView? {
        AnyView(ActionRingSettingsView(model: ensureModel(context: context)))
    }
}

private struct ActionRingSettingsView: View {
    @ObservedObject var model: ActionRingSettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L10n.tr("Kısayol")).font(.system(size: 12, weight: .medium, design: .rounded))
                if model.hotkeyFailed {
                    Label(L10n.tr("Kısayol başka bir uygulamada kullanılıyor"), systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                HotkeyRecorderField(hotkey: Binding(get: { model.hotkey }, set: { model.setHotkey($0) }))
            }
            Toggle(L10n.tr("Kısa basınca açık kalsın"), isOn: Binding(
                get: { model.pinOnTap }, set: { model.setPinOnTap($0) }))
                .font(.system(size: 12, weight: .medium, design: .rounded))

            Text(L10n.tr("Eylemler")).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            ForEach(Array(model.slotIDs.enumerated()), id: \.offset) { index, id in
                ActionRingSlotRow(model: model, index: index, slotID: id)
            }
            Button(L10n.tr("Varsayılan eylemlere dön")) { model.resetSlots() }
                .controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }
}

private struct ActionRingSlotRow: View {
    @ObservedObject var model: ActionRingSettingsModel
    let index: Int
    let slotID: String
    @State private var picking = false

    var body: some View {
        let info = model.display(for: slotID)
        HStack(spacing: 6) {
            Text("\(index + 1)").font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary).frame(width: 14)
            Button { picking = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: info?.symbol ?? "plus").frame(width: 16)
                    Text(info?.title ?? L10n.tr("Boş")).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(info?.missing == true ? Color.orange : Color.primary)
                .padding(.vertical, 4).padding(.horizontal, 8)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .popover(isPresented: $picking, arrowEdge: .bottom) {
                ActionRingPicker(model: model) { id in
                    model.setSlot(index, to: id)
                    picking = false
                }
            }
            iconButton("chevron.up", help: L10n.tr("Yukarı taşı"), enabled: index > 0) { model.moveSlot(index, by: -1) }
            iconButton("chevron.down", help: L10n.tr("Aşağı taşı"), enabled: index < model.slotIDs.count - 1) { model.moveSlot(index, by: 1) }
            iconButton("xmark.circle.fill", help: L10n.tr("Temizle"), enabled: !slotID.isEmpty) { model.clearSlot(index) }
        }
    }

    private func iconButton(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).foregroundStyle(.secondary) }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.3)
            .help(help)
            .accessibilityLabel(help)
    }
}

private struct ActionRingPicker: View {
    @ObservedObject var model: ActionRingSettingsModel
    let choose: (String) -> Void
    @State private var query = ""

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let items = model.pickableItems().filter {
            needle.isEmpty || $0.title.localizedCaseInsensitiveContains(needle)
        }
        VStack(spacing: 6) {
            TextField(L10n.tr("Komut ara"), text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(items, id: \.id) { item in
                        Button { choose(item.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: item.symbol).frame(width: 18).foregroundStyle(.secondary)
                                Text(item.title).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .padding(.vertical, 4).padding(.horizontal, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(10)
        .frame(width: 260, height: 300)
    }
}
