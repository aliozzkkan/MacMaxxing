import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI
import UniformTypeIdentifiers

/// Observable flags shared by the panel controller and its SwiftUI content.
@MainActor
final class FloatingShelfState: ObservableObject {
    @Published var isPinned = false
    @Published var isDropTargeted = false
}

/// Reads whatever a drop carries: files first, then links and plain text.
@MainActor
enum FloatingShelfDropReader {
    static let acceptedTypes: [UTType] = [.fileURL, .url, .plainText]

    static func read(_ providers: [NSItemProvider], completion: @escaping @MainActor ([URL], [String]) -> Void) {
        let group = DispatchGroup()
        let box = DropBox()
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        box.add(url: url)
                    } else if let url = item as? URL {
                        box.add(url: url)
                    }
                    group.leave()
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.url.identifier, options: nil) { item, _ in
                    if let url = item as? URL { box.add(text: url.absoluteString) }
                    else if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        box.add(text: url.absoluteString)
                    }
                    group.leave()
                }
            } else if provider.canLoadObject(ofClass: NSString.self) {
                group.enter()
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    if let text = object as? NSString { box.add(text: text as String) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            let (urls, texts) = box.snapshot()
            MainActor.assumeIsolated { completion(urls, texts) }
        }
    }

    private final class DropBox: @unchecked Sendable {
        private let lock = NSLock()
        private var urls: [URL] = []
        private var texts: [String] = []
        func add(url: URL) { lock.withLock { urls.append(url) } }
        func add(text: String) { lock.withLock { texts.append(text) } }
        func snapshot() -> ([URL], [String]) { lock.withLock { (urls, texts) } }
    }
}

/// Everything the shelf panel shows, without a surface behind it (so tests can check for overflow).
struct FloatingShelfContentView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var state: FloatingShelfState
    var onClose: () -> Void = {}

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 4)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if model.shelfItems.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 4) {
                        ForEach(model.shelfItems, id: \.path) { item in
                            FloatingShelfTile(model: model, item: item)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(width: FloatingShelfPlacement.panelSize.width, height: FloatingShelfPlacement.panelSize.height, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(verbatim: L10n.tr("Yüzen raf"))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(IslandTheme.Text.primary)
                .lineLimit(1)
            if !model.shelfItems.isEmpty {
                Text(verbatim: "\(model.shelfItems.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(IslandTheme.Text.tertiary)
            }
            Spacer(minLength: 0)
            Button { state.isPinned.toggle() } label: {
                Image(systemName: state.isPinned ? "pin.fill" : "pin")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(state.isPinned ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(IslandTheme.Text.secondary))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(state.isPinned ? L10n.tr("Sabitlemeyi kaldır") : L10n.tr("Açık tut"))
            .accessibilityLabel(state.isPinned ? L10n.tr("Sabitlemeyi kaldır") : L10n.tr("Açık tut"))
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.tr("Kapat"))
            .accessibilityLabel(L10n.tr("Kapat"))
        }
        .frame(height: 22)
    }

    private var emptyState: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(spacing: 4) {
            Image(systemName: "arrow.down.to.line.compact")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(state.isDropTargeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(IslandTheme.Text.tertiary))
            Text(verbatim: L10n.tr("Dosyaları buraya bırak"))
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(IslandTheme.Text.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(shape.strokeBorder(
            state.isDropTargeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(IslandTheme.Surface.outline),
            style: StrokeStyle(lineWidth: 1, dash: [6, 4])))
    }
}

/// The glass surface around the content: 22 pt corners, Liquid Glass on macOS 26.
struct FloatingShelfPanelView: View {
    @ObservedObject var model: IslandModel
    @ObservedObject var state: FloatingShelfState
    var onClose: () -> Void
    var onDrop: ([NSItemProvider]) -> Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        FloatingShelfContentView(model: model, state: state, onClose: onClose)
            .background { surface }
            .clipShape(shape)
            .overlay(shape.strokeBorder(state.isDropTargeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(IslandTheme.Surface.hairline),
                                        lineWidth: state.isDropTargeted ? 2 : 0.8))
            .contentShape(shape)
            .onDrop(of: FloatingShelfDropReader.acceptedTypes, isTargeted: Binding(
                get: { state.isDropTargeted }, set: { state.isDropTargeted = $0 }), perform: onDrop)
            .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var surface: some View {
        if reduceTransparency {
            shape.fill(Color(white: 0.12))
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            AppGlassMaterialView()
        }
    }
}

struct FloatingShelfTile: View {
    @ObservedObject var model: IslandModel
    let item: FileShelfItem
    @State private var thumbnail: IslandShelfThumbnail?
    @State private var isMissing = false
    @State private var hovering = false

    init(model: IslandModel, item: FileShelfItem) {
        self.model = model
        self.item = item
        _thumbnail = State(initialValue: item.kind == .file ? IslandShelfThumbnailLoader.cached(path: item.path) : nil)
    }

    var body: some View {
        VStack(spacing: 3) {
            thumbnailView.frame(width: 40, height: 40)
            Text(verbatim: item.name)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(hovering ? IslandTheme.Text.primary : IslandTheme.Text.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity)
        .frame(height: 58)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WidgetInk.fg(hovering ? 0.10 : 0)))
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { model.open(item) }
        .onDrag { dragProvider() }
        .contextMenu { menu }
        .task(id: item.path) {
            guard item.kind == .file else { return }
            if thumbnail == nil { isMissing = false }
            if let loaded = await IslandShelfThumbnailLoader.load(path: item.path) {
                thumbnail = loaded
            } else {
                isMissing = true
            }
        }
        .help(isMissing ? L10n.tr("Dosya bulunamadı") : (item.kind == .file ? item.path : item.name))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var thumbnailView: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        switch item.kind {
        case .file:
            ZStack {
                if let thumbnail {
                    if thumbnail.isFileIcon {
                        Image(nsImage: thumbnail.image).resizable().aspectRatio(contentMode: .fit).padding(2)
                    } else {
                        Image(nsImage: thumbnail.image).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 40, height: 40)
                            .clipShape(shape)
                            .overlay(shape.strokeBorder(WidgetInk.fg(0.14), lineWidth: 0.5))
                    }
                } else if isMissing {
                    shape.fill(WidgetInk.fg(0.05))
                    Image(systemName: "questionmark.circle").font(.system(size: 15)).foregroundStyle(WidgetInk.fg(0.3))
                } else {
                    shape.fill(WidgetInk.fg(0.07))
                }
            }
            .opacity(isMissing ? 0.7 : 1)
        case .link:
            symbolTile("link", shape: shape)
        case .text:
            symbolTile("text.alignleft", shape: shape)
        }
    }

    private func symbolTile(_ name: String, shape: RoundedRectangle) -> some View {
        ZStack {
            shape.fill(WidgetInk.fg(0.08))
            Image(systemName: name).font(.system(size: 16, weight: .semibold)).foregroundStyle(WidgetInk.fg(0.66))
        }
    }

    private func dragProvider() -> NSItemProvider {
        switch item.kind {
        case .file: return NSItemProvider(contentsOf: URL(fileURLWithPath: item.path)) ?? NSItemProvider()
        case .link: return URL(string: item.path).flatMap { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider(object: item.path as NSString)
        case .text: return NSItemProvider(object: item.path as NSString)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button(L10n.tr("Aç")) { model.open(item) }
        if item.kind == .file {
            Button(L10n.tr("Finder'da göster")) { model.reveal(item) }
        }
        LocalNetworkSendMenuButton(items: [item])
        Button(L10n.tr("Yeniden adlandır…")) { FileShelfRenamePrompt.present(item: item, model: model) }
        Divider()
        Button(L10n.tr("Kaldır"), role: .destructive) { model.remove(item) }
    }
}
