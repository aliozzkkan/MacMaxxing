import AppKit
import MacMaxxingCore

/// Command palette app launcher: typing an app name lists matching installed apps; Return opens or activates it.
@MainActor
final class PaletteAppsFeature: AppFeature, PaletteQueryProvider {
    let id = "palette-apps"
    var title: String { L10n.tr("Uygulama başlatma") }
    var summary: String { L10n.tr("Komut paletinde uygulama adını yazıp başlatın.") }
    let symbol = "square.grid.2x2"
    let category = FeatureCategory.productivity
    let defaultEnabled = true

    private static let runningBonus = 50
    private let iconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    init() {}

    var paletteProvider: (any PaletteQueryProvider)? { self }

    func start(context: FeatureContext) {
        Task { _ = await AppCatalog.shared.apps() }
    }

    func stop() { iconCache.removeAllObjects() }

    func results(for query: String) async -> [PaletteCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !trimmed.hasPrefix(":"), !trimmed.hasPrefix("'") else { return [] }
        let apps = await AppCatalog.shared.apps()
        guard !Task.isCancelled else { return [] }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        let ranked = AppSearchRanker.rank(apps, query: trimmed, name: \.name,
                                          bonus: { running.contains($0.url.path) ? Self.runningBonus : 0 })
        return ranked.prefix(8).map { command(for: $0, isRunning: running.contains($0.url.path)) }
    }

    private func icon(for app: InstalledApp) -> NSImage {
        if let cached = iconCache.object(forKey: app.url.path as NSString) { return cached }
        let image = NSWorkspace.shared.icon(forFile: app.url.path)
        image.size = NSSize(width: 64, height: 64)
        iconCache.setObject(image, forKey: app.url.path as NSString)
        return image
    }

    private func command(for app: InstalledApp, isRunning: Bool) -> PaletteCommand {
        let url = app.url
        let bundleID = app.bundleID
        var subtitle = L10n.tr("Uygulama")
        if isRunning { subtitle += " • " + L10n.tr("Çalışıyor") }
        var actions = [
            PaletteContextAction(id: "reveal", title: L10n.tr("Finder'da göster"), symbol: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        ]
        if isRunning {
            actions.append(PaletteContextAction(id: "quit", title: L10n.tr("Kapat"), symbol: "xmark.circle") {
                NSWorkspace.shared.runningApplications
                    .filter { $0.bundleURL?.path == url.path }
                    .forEach { $0.terminate() }
            })
        }
        actions.append(PaletteContextAction(id: "copy-path", title: L10n.tr("Yolu kopyala"), symbol: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.path, forType: .string)
        })
        var command = PaletteCommand(
            id: "app-" + (bundleID ?? url.path), title: app.name, subtitle: subtitle, symbol: "app",
            section: L10n.tr("Uygulamalar"), icon: icon(for: app),
            secondaryAction: { NSWorkspace.shared.activateFileViewerSelecting([url]) },
            secondaryHint: L10n.tr("Finder'da göster"),
            contextActions: actions,
            action: {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
            })
        command.keywords = bundleID?.split(separator: ".").last.map(String.init) ?? ""
        return command
    }
}
