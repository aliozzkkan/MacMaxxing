import AppKit
import MacMaxxingCore
import SwiftUI

@MainActor
final class FinderServiceFeature: AppFeature {
    nonisolated static let featureID = "finder-service"
    static let keyboardShortcutsURL = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts"

    let id = FinderServiceFeature.featureID
    var title: String { L10n.tr("Finder servisi") }
    var summary: String { L10n.tr("Finder'da dosyaya sağ tıklayıp “MacMaxxing rafına ekle” komutuyla rafa gönder.") }
    let symbol = "folder.badge.plus"
    let category = FeatureCategory.files
    let defaultEnabled = true

    private var provider: FinderServicesProvider?

    func start(context: FeatureContext) {
        let provider = FinderServicesProvider(
            addFiles: { context.addFilesToShelf($0) },
            addText: { context.addTextToShelf($0) },
            didAdd: { context.openIsland(.shelf) })
        self.provider = provider
        NSApplication.shared.servicesProvider = provider
        NSUpdateDynamicServices()
    }

    func stop() {
        if let provider, (NSApplication.shared.servicesProvider as AnyObject?) === provider { NSApplication.shared.servicesProvider = nil }
        provider = nil
        NSUpdateDynamicServices()
    }

    func settingsContent() -> AnyView? {
        AnyView(FinderServiceSettingsView())
    }
}

private struct FinderServiceSettingsView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("Finder'da bir dosyaya sağ tıkla, Servisler menüsünden “MacMaxxing rafına ekle”yi seç. Komut görünmüyorsa Klavye ayarlarında Servisler bölümünden açabilirsin."))
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(L10n.tr("Servis kısayollarını aç")) {
                if let url = URL(string: FinderServiceFeature.keyboardShortcutsURL) { NSWorkspace.shared.open(url) }
            }
            .controlSize(.small)
        }
    }
}
