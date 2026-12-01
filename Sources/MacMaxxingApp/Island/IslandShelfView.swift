import MacMaxxingWidgetFoundation
import AppKit
import MacMaxxingCore
import SwiftUI

/// Raf sekmesi: raf öğeleri ızgarası; dosyalar adaya bırakılınca raf'a eklenir.
struct IslandShelfView: View {
    @ObservedObject var model: IslandModel
    @Environment(\.islandFileDropTargeted) private var dropTargeted
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: IslandLayoutMetrics.shelfColumnGap, alignment: .top), count: IslandLayoutMetrics.shelfColumns
    )

    var body: some View {
        VStack(alignment: .leading, spacing: IslandLayoutMetrics.shelfHeaderGap) {
            header
            if model.shelfItems.isEmpty {
                emptyState
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, alignment: .leading, spacing: IslandLayoutMetrics.shelfRowGap) {
                        ForEach(model.shelfItems, id: \.path) { item in
                            IslandShelfTile(model: model, item: item)
                        }
                    }
                }
            }
        }
        .padding(IslandLayoutMetrics.outerPadding)
        .overlay {
            if dropTargeted, !model.shelfItems.isEmpty {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.accentColor.opacity(0.1)))
                    .padding(4)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: dropTargeted)
    }

    /// Başlık satırı; az önce eklenen dosyalar için eylem şeridi aynı satırın üstünde belirir.
    /// Satır yüksekliği sabit olduğundan şerit kapanınca karolar kaymaz.
    private var header: some View {
        let recent = model.recentShelfItems
        let actions = FileShelfTrayAction.suggestions(for: recent)
        let showsStrip = !recent.isEmpty && !actions.isEmpty
        return ZStack(alignment: .leading) {
            headerContent
                .opacity(showsStrip ? 0 : 1)
                .accessibilityHidden(showsStrip)
            if showsStrip {
                IslandShelfRecentStrip(model: model, items: recent, actions: actions)
                    .transition(.opacity)
            }
        }
        .frame(height: IslandLayoutMetrics.shelfHeaderHeight)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsStrip)
    }

    private var headerContent: some View {
        HStack(spacing: 8) {
            Text(verbatim: L10n.tr("Raf"))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(WidgetInk.fg(0.92))
            if !model.shelfItems.isEmpty {
                Text(verbatim: "\(model.shelfItems.count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(WidgetInk.fg(0.42))
            }
            Spacer(minLength: 0)
            if let label = model.shelfJobLabel {
                Text(verbatim: label)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(WidgetInk.fg(0.55))
            }
        }
        .frame(height: IslandLayoutMetrics.shelfHeaderHeight)
    }

    private var emptyState: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return HStack(spacing: 14) {
            Image(systemName: "arrow.down.to.line.compact")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(dropTargeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(WidgetInk.fg(0.45)))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: L10n.tr("Dosyaları buraya bırak"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetInk.fg(dropTargeted ? 0.95 : 0.72))
                Text(verbatim: L10n.tr("Bırakılan dosyalar burada saklanır; sonra istediğin yere sürükleyebilirsin."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(WidgetInk.fg(0.42))
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(Color.accentColor.opacity(dropTargeted ? 0.14 : 0.03)))
        .overlay(
            shape.strokeBorder(
                dropTargeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(WidgetInk.fg(0.2)),
                style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1.2, dash: [7, 5])
            )
        )
        .scaleEffect(dropTargeted ? 1.015 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.8), value: dropTargeted)
        .accessibilityElement(children: .combine)
    }
}

struct IslandShelfTile: View {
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
        VStack(spacing: 4) {
            thumbnailView
                .frame(width: 42, height: 42)
            Text(verbatim: item.name)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(WidgetInk.fg(hovering ? 0.96 : 0.74))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity)
        .frame(height: IslandLayoutMetrics.shelfRowHeight)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(WidgetInk.fg(hovering ? 0.09 : 0))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onTapGesture(count: 2) { model.open(item) }
        .onTapGesture { model.quickLook(item) }
        .onDrag { dragProvider() }
        .contextMenu { menu }
        .task(id: item.path) {
            guard item.kind == .file else { return }
            if thumbnail == nil { isMissing = false }
            if let loaded = await IslandShelfThumbnailLoader.load(path: item.path) {
                withAnimation(.easeOut(duration: 0.2)) { thumbnail = loaded }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { isMissing = true }
            }
        }
        .help(isMissing ? L10n.tr("Dosya bulunamadı") : (item.kind == .file ? item.path : item.name))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.name)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var thumbnailView: some View {
        switch item.kind {
        case .file:
            fileThumbnail
        case .link:
            symbolTile("link")
        case .text:
            symbolTile("text.alignleft")
        }
    }

    private var fileThumbnail: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return ZStack {
            if let thumbnail {
                if thumbnail.isFileIcon {
                    Image(nsImage: thumbnail.image).resizable().aspectRatio(contentMode: .fit).padding(2)
                } else {
                    Image(nsImage: thumbnail.image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .clipShape(shape)
                        .overlay(shape.strokeBorder(WidgetInk.fg(0.14), lineWidth: 0.5))
                }
                if thumbnail.isVideo {
                    Image(systemName: "play.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.black.opacity(0.55)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(2)
                }
            } else if isMissing {
                shape.fill(WidgetInk.fg(0.05))
                    .overlay(shape.strokeBorder(WidgetInk.fg(0.1), style: StrokeStyle(lineWidth: 0.8, dash: [3, 3])))
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(WidgetInk.fg(0.3))
            } else {
                shape.fill(WidgetInk.fg(0.07))
            }
        }
        .opacity(isMissing ? 0.7 : 1)
        .transition(.opacity)
    }

    private func symbolTile(_ name: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WidgetInk.fg(0.08))
            Image(systemName: name)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(WidgetInk.fg(0.66))
        }
    }

    private func dragProvider() -> NSItemProvider {
        switch item.kind {
        case .file:
            return NSItemProvider(contentsOf: URL(fileURLWithPath: item.path)) ?? NSItemProvider()
        case .link:
            return URL(string: item.path).flatMap { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider(object: item.path as NSString)
        case .text:
            return NSItemProvider(object: item.path as NSString)
        }
    }

    @ViewBuilder
    private var menu: some View {
        Button(L10n.tr("Aç")) { model.open(item) }
        if item.kind == .file {
            Button(L10n.tr("Hızlı Bak")) { model.quickLook(item) }
            Button(L10n.tr("Finder'da göster")) { model.reveal(item) }
        }
        Button(item.kind == .file ? L10n.tr("Dosyayı kopyala") : L10n.tr("Kopyala")) { model.copyFile(item) }
        if item.kind == .file {
            Button(L10n.tr("Yolu kopyala")) { model.copyPath(item) }
            Divider()
            ForEach(FileShelfTrayAction.menuSections(for: [item], excluding: [.mergePDF]), id: \.group) { section in
                Menu(section.group.title) {
                    ForEach(section.actions, id: \.self) { action in
                        Button(action.title) { model.runShelfAction(action, on: item) }
                    }
                }
            }
            if FileShelfTrayAction.airDrop.isApplicable(to: [item]) {
                Button(FileShelfTrayAction.airDrop.title) { model.runShelfAction(.airDrop, on: item) }
            }
        }
        LocalNetworkSendMenuButton(items: [item])
        Button(L10n.tr("Yeniden adlandır…")) { FileShelfRenamePrompt.present(item: item, model: model) }
        Divider()
        Button(L10n.tr("Raftan kaldır"), role: .destructive) { model.remove(item) }
    }
}
