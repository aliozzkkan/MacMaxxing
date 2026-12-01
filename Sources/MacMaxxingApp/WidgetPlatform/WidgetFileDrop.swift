import AppKit
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

/// Helpers shared by every surface that accepts a dropped `.mxwidget` file.
enum WidgetFileDrop {
    /// True while the drag in progress carries only `.mxwidget` files (read from the drag pasteboard,
    /// because SwiftUI hands out the providers only on drop).
    static var isDraggingOnlyWidgetFiles: Bool {
        let urls = NSPasteboard(name: .drag)
            .readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return !urls.isEmpty && urls.allSatisfy(WidgetFileInstaller.isWidgetFile)
    }

    /// Resolves the dropped providers to file URLs on the main actor; false when nothing is a file.
    @discardableResult
    static func loadFileURLs(from providers: [NSItemProvider], completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        let lock = NSLock()
        nonisolated(unsafe) var urls: [URL] = []
        let group = DispatchGroup()
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                let url = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) } ?? item as? URL
                guard let url else { return }
                lock.lock()
                urls.append(url)
                lock.unlock()
            }
        }
        group.notify(queue: .main) {
            lock.lock()
            let collected = urls
            lock.unlock()
            MainActor.assumeIsolated { completion(collected) }
        }
        return true
    }
}

/// The dashed overlay shown while a widget file is dragged over a window.
struct WidgetFileDropOverlay: View {
    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "square.and.arrow.down.on.square.fill")
                .font(.system(size: 28, weight: .semibold))
            Text(verbatim: L10n.tr("Widget'ı Kur"))
                .font(.system(size: 16, weight: .bold, design: .rounded))
            Text(verbatim: L10n.tr("Widget'ı kurmak için bırakın"))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.68))
        }
        .foregroundStyle(Color.cyan.opacity(0.95))
    }
}
