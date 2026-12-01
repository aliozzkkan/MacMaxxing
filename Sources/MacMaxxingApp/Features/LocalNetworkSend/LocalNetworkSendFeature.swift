import AppKit
import MacMaxxingCore
import SwiftUI

@MainActor
final class LocalNetworkSendFeature: AppFeature {
    nonisolated static let featureID = "local-network-send"
    static let aliasKey = "alias"

    let id = LocalNetworkSendFeature.featureID
    var title: String { L10n.tr("Yerel ağda gönder") }
    var summary: String {
        L10n.tr("Raftaki dosyaları aynı ağdaki LocalSend uygulamasına sahip telefon, tablet ve bilgisayarlara gönderir.")
    }
    let symbol = "wifi"
    let category = FeatureCategory.files
    /// Uses the local network; macOS asks for permission on first use.
    let defaultEnabled = false

    private var context: FeatureContext?

    func start(context: FeatureContext) {
        self.context = context
        LocalNetworkSendCoordinator.shared.activate(store: FeatureDefaults(featureID: id, defaults: context.defaults), context: context)
    }

    func stop() {
        LocalNetworkSendCoordinator.shared.deactivate()
        context = nil
    }

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: "local-network-send.shelf", title: L10n.tr("Raftakileri yerel ağda gönder…"),
                        subtitle: L10n.tr("Raftaki dosyaları LocalSend cihazına gönder"), symbol: symbol,
                        action: { [weak self] in
                            guard let items = self?.context?.shelfItems() else { return }
                            LocalNetworkSendCoordinator.shared.present(items: items)
                        })]
    }

    func settingsContent() -> AnyView? {
        AnyView(LocalNetworkSendSettingsView(store: FeatureDefaults(featureID: id, defaults: context?.defaults ?? .standard)))
    }

    static func defaultAlias() -> String {
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    }

    static func alias(in store: FeatureDefaults) -> String {
        let stored = store.string(aliasKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? defaultAlias() : stored
    }
}

private struct LocalNetworkSendSettingsView: View {
    let store: FeatureDefaults
    @State private var alias: String

    init(store: FeatureDefaults) {
        self.store = store
        _alias = State(initialValue: store.string(LocalNetworkSendFeature.aliasKey) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.tr("Cihaz adı")).font(.system(size: 12, weight: .medium, design: .rounded))
                Spacer()
                TextField(LocalNetworkSendFeature.defaultAlias(), text: $alias)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 210)
                    .accessibilityLabel(L10n.tr("Cihaz adı"))
            }
            Text(L10n.tr("Alıcının ekranında bu ad görünür. Boş bırakırsan Mac’inin adı kullanılır."))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(L10n.tr("LocalSend açık protokolünü kullanır. Gönderirken ağdaki cihazlar aranır; ilk kullanımda macOS yerel ağ izni ister."))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Label(L10n.tr("Dosyalar yalnızca yerel ağınızdaki seçtiğiniz cihaza gönderilir."), systemImage: "lock")
                .font(.system(size: 11, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            LocalSendReceiveSettingsView(settings: LocalSendReceiveSettings(store: store))
        }
        .onChange(of: alias) { _, value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            store.set(trimmed.isEmpty ? nil : trimmed, for: LocalNetworkSendFeature.aliasKey)
        }
    }
}

/// The context-menu entry shown in the shelves; renders nothing while the feature is off.
struct LocalNetworkSendMenuButton: View {
    let items: [FileShelfItem]

    var body: some View {
        if LocalNetworkSendCoordinator.shared.isAvailable, items.contains(where: { $0.kind == .file }) {
            Button(L10n.tr("Yerel ağda gönder…")) { LocalNetworkSendCoordinator.shared.present(items: items) }
        }
    }
}

/// Owns the send window. At most one is open; a running transfer is never replaced.
@MainActor
final class LocalNetworkSendCoordinator {
    static let shared = LocalNetworkSendCoordinator()

    private(set) var isAvailable = false
    private var store: FeatureDefaults?
    private let fingerprint = LocalSendAnnouncementCodec.randomFingerprint()
    private var panel: NSPanel?
    private var model: LocalSendFlowModel?
    private var closeObserver: NSObjectProtocol?
    private var receiver: LocalSendReceiveController?

    func activate(store: FeatureDefaults, context: FeatureContext) {
        self.store = store
        isAvailable = true
        let controller = LocalSendReceiveController(settings: LocalSendReceiveSettings(store: store), context: context)
        receiver = controller
        controller.apply()
    }

    /// The settings view calls this after the receive switch changes.
    func receiveSettingsChanged() { receiver?.apply() }

    func deactivate() {
        receiver?.stop()
        receiver = nil
        isAvailable = false
        store = nil
        closeWindow()
    }

    func present(items: [FileShelfItem]) {
        guard isAvailable, let store else { return }
        let urls = items.filter { $0.kind == .file }.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        if let model, model.phase.isRunning {
            panel?.makeKeyAndOrderFront(nil)
            return
        }
        closeWindow()

        let ownInfo = LocalSendAnnouncementCodec.ownInfo(alias: LocalNetworkSendFeature.alias(in: store), fingerprint: receiver?.fingerprint ?? fingerprint)
        let model = LocalSendFlowModel(sources: urls, ownInfo: ownInfo, discovery: LocalSendDiscovery(ownInfo: ownInfo),
                                       requestPIN: { Self.askForPIN() })
        model.onClose = { [weak self] in self?.closeWindow() }
        self.model = model

        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 580),
                            styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = L10n.tr("Yerel ağda gönder")
        panel.isReleasedWhenClosed = false
        AppWindowChrome.configure(panel)
        panel.contentView = AppWindowHostingView(rootView: AppWindowShell(
            title: L10n.tr("Yerel ağda gönder"), symbol: "wifi", onClose: { [weak self] in self?.closeWindow() }
        ) { LocalSendFlowView(model: model) })
        panel.setContentSize(NSSize(width: 440, height: 580))
        closeObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: panel, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.windowWillClose() }
        }
        self.panel = panel
        panel.center()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        model.startDiscovery()
    }

    private func closeWindow() {
        let panel = self.panel
        windowWillClose()
        panel?.close()
    }

    private func windowWillClose() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        model?.shutdown()
        model = nil
        panel = nil
    }

    private static func askForPIN() -> String? {
        let field = NSTextField(string: "")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 28)
        field.placeholderString = L10n.tr("PIN")
        field.setAccessibilityLabel(L10n.tr("PIN"))
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Alıcı PIN istiyor")
        alert.informativeText = L10n.tr("Alıcının ekranındaki veya ayarlarındaki PIN kodunu yazın.")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: L10n.tr("Gönder"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }
}
