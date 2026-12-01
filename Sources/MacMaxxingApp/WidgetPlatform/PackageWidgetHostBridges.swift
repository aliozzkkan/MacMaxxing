import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

extension View {
    /// Connects Component Kit parts to the running host: content handles, the themed confirm
    /// alert, the application chooser and drag-and-drop registration for one package instance.
    func packageHostBridges(host: PackageWidgetHost, instance: WidgetInstanceID) -> some View {
        self
            .environment(\.widgetContentResolver, host.contentResolver(for: instance))
            .environment(\.widgetConfirmPresenter, PackageHostBridges.confirmPresenter)
            .environment(\.widgetAppPicker, PackageHostBridges.chooseApplications)
            .environment(\.widgetDropRegistrar, PackageHostBridges.dropRegistrar(host: host, instance: instance))
    }
}

@MainActor
enum PackageHostBridges {
    /// The themed alert; the action runs only when the destructive (first) button is chosen.
    static let confirmPresenter: WidgetConfirmPresenter = { confirm, proceed in
        let alert = AppThemedAlert()
        alert.messageText = confirm.title
        alert.informativeText = confirm.message
        alert.alertStyle = .warning
        alert.addButton(withTitle: confirm.destructiveTitle)
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        if alert.runModal() == .alertFirstButtonReturn { proceed() }
    }

    /// `NSOpenPanel` for applications; returns the chosen apps' bundle ids.
    static let chooseApplications: @MainActor () -> [String] = {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK else { return [] }
        return panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }
    }

    static func dropRegistrar(host: PackageWidgetHost, instance: WidgetInstanceID) -> WidgetDropRegistrar {
        { [weak host] content in
            guard let host else { return nil }
            let owner = WidgetContentOwner.instance(instance)
            switch content {
            case .file(let url): return host.content.register(.file(url), owner: owner)
            case .url(let url): return host.content.register(.text(url.absoluteString), owner: owner)
            case .text(let text): return host.content.register(.text(text), owner: owner)
            case .image(let image): return host.content.register(.image(image), owner: owner)
            }
        }
    }
}
