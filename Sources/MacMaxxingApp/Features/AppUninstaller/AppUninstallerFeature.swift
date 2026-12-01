import AppKit
import MacMaxxingCore
import SwiftUI

@MainActor
final class AppUninstallerWindowController {
    static let sizing = AppWindowSizing(
        defaultSize: NSSize(width: 900, height: 640),
        minimumSize: NSSize(width: 720, height: 480)
    )

    private var panel: NSPanel?
    private var model: AppUninstallerModel?
    private let sizeGuard = AppWindowSizeGuard(sizing: AppUninstallerWindowController.sizing)

    func show() {
        let isFirstShow = panel == nil
        let panel = panel ?? makePanel()
        self.panel = panel
        let model = model ?? AppUninstallerModel()
        self.model = model
        if isFirstShow {
            panel.setSwiftUIContent(AppWindowShell(
                title: L10n.tr("Uygulama kaldırıcı"),
                symbol: "trash.square",
                onClose: { [weak panel] in panel?.close() }
            ) { AppUninstallerView(model: model) })
            panel.place(Self.sizing, on: NSScreen.main)
        }
        model.loadAppList()
        panel.orderFrontRegardless()
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    func tearDown() {
        model?.cancelWork()
        panel?.close()
        panel = nil
        model = nil
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.sizing.defaultSize),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("Uygulama kaldırıcı")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.delegate = sizeGuard
        panel.backgroundColor = NSColor(red: 0.022, green: 0.014, blue: 0.040, alpha: 1)
        panel.isReleasedWhenClosed = false
        AppWindowChrome.configure(panel)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

@MainActor
final class AppUninstallerFeature: AppFeature {
    nonisolated static let featureID = "app-uninstaller"

    let id = AppUninstallerFeature.featureID
    var title: String { L10n.tr("Uygulama kaldırıcı") }
    var summary: String {
        L10n.tr("Bir uygulamayı ve artık dosyalarını boyutlarıyla görüp onayınızla Çöp Sepeti'ne taşıyın; önbellek ve günlükleri de temizleyin.")
    }
    let symbol = "trash.square"
    let category: FeatureCategory = .files
    /// Does nothing until its window is opened.
    let defaultEnabled = true

    private let window = AppUninstallerWindowController()

    func start(context: FeatureContext) {}

    func stop() { window.tearDown() }

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: "app-uninstaller.open", title: L10n.tr("Uygulama kaldır…"),
                        subtitle: L10n.tr("Uygulamayı ve artıklarını Çöp Sepeti'ne taşı"), symbol: symbol,
                        action: { [weak self] in self?.window.show() })]
    }

    func settingsContent() -> AnyView? {
        AnyView(AppUninstallerSettingsView { [weak self] in self?.window.show() })
    }
}

private struct AppUninstallerSettingsView: View {
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("Hiçbir şey doğrudan silinmez: her öğe onayınızdan sonra Çöp Sepeti'ne taşınır."))
                .font(.system(size: 11, design: .rounded)).foregroundStyle(.secondary)
            Button(L10n.tr("Uygulama kaldırıcıyı aç…"), action: open).controlSize(.small)
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }
}
