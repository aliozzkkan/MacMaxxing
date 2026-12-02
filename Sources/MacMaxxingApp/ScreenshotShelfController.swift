import AppKit
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

enum ScreenshotShelfLayout {
    static let cardSize = NSSize(width: 246, height: 154)
    static let verticalStep: CGFloat = 50
    static let horizontalStep: CGFloat = 8
    static let maximumVisibleItems = 5
    static let windowPadding: CGFloat = 12
    static let screenMargin: CGFloat = 18
    static let previewWindowLevel = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)

    static func cardZIndex(index: Int, itemCount: Int, isHovered: Bool) -> Double {
        if isHovered {
            return Double(itemCount + 2)
        }
        return Double(itemCount - index)
    }

    static func windowSize(itemCount: Int) -> NSSize {
        let visibleCount = max(1, min(itemCount, maximumVisibleItems))
        return NSSize(
            width: cardSize.width
                + CGFloat(visibleCount - 1) * horizontalStep
                + windowPadding * 2,
            height: cardSize.height
                + CGFloat(visibleCount - 1) * verticalStep
                + 38
                + windowPadding * 2
        )
    }
}

@MainActor
final class ScreenshotShelfController {
    private let model = ScreenshotShelfModel()
    private let defaults: UserDefaults
    private var panel: ScreenshotShelfPanel?
    private var previewPanel: ScreenshotPreviewPanel?
    private var isEnabled = false
    private var knownPaths: Set<String> = []
    private var hasScanBaseline = false
    private var screenObserver: NSObjectProtocol?
    private var thumbnailTasks: [String: Task<Void, Never>] = [:]
    private var loadedThumbnails: [String: Date] = [:]
    private var previewTask: Task<Void, Never>?
    private var previewTicket = UUID()
    private var previewAnnotationSession: ScreenshotAnnotationSession?

    var onDeleteFile: ((String) async -> Bool)? {
        get { model.onDeleteFile }
        set { model.onDeleteFile = newValue }
    }

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
        model.onKeep = { [weak self] path in
            self?.dismiss(path: path)
        }
        model.onDelete = { [weak self] path in
            Task { @MainActor in
                await self?.delete(path: path)
            }
        }
        model.onPreview = { [weak self] path in
            self?.showPreview(path: path)
        }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.placePanel()
            }
        }
    }

    func configure(enabled: Bool, initialSnapshot: ScreenshotHistorySnapshot) {
        guard enabled != isEnabled else {
            if enabled {
                ingest(initialSnapshot)
            }
            return
        }

        isEnabled = enabled
        knownPaths = Set(initialSnapshot.items.map(\.path))
        hasScanBaseline = initialSnapshot.scanStatus.isReady

        guard enabled else {
            thumbnailTasks.values.forEach { $0.cancel() }
            thumbnailTasks = [:]
            loadedThumbnails = [:]
            model.thumbnails = [:]
            previewTicket = UUID()
            previewTask?.cancel()
            previewAnnotationSession?.cancel()
            model.items = []
            persistPendingPaths()
            panel?.orderOut(nil)
            previewPanel?.orderOut(nil)
            return
        }

        // A failed scan must not erase the saved list of pending shelf cards.
        guard initialSnapshot.scanStatus.isReady else { return }
        model.items = persistedItems(from: initialSnapshot)
        persistPendingPaths()
        updatePanel()
    }

    func ingest(_ snapshot: ScreenshotHistorySnapshot) {
        guard isEnabled, snapshot.scanStatus.isReady else { return }
        if !hasScanBaseline {
            hasScanBaseline = true
            knownPaths = Set(snapshot.items.map(\.path))
            model.items = persistedItems(from: snapshot)
            persistPendingPaths()
            updatePanel()
            return
        }

        let existingItems = model.items.filter { ScreenshotHistoryReader.availability(of: $0.path) != .missing }
        let newItems = snapshot.items.filter { !knownPaths.contains($0.path) }
        knownPaths.formUnion(snapshot.items.map(\.path))

        var seen: Set<String> = []
        let updatedItems = (newItems + existingItems).filter { seen.insert($0.path).inserted }
        guard updatedItems != model.items else { return }

        model.items = updatedItems
        persistPendingPaths()
        updatePanel()
    }

    func close() {
        previewTicket = UUID()
        previewTask?.cancel()
        previewAnnotationSession?.cancel()
        thumbnailTasks.values.forEach { $0.cancel() }
        thumbnailTasks = [:]
        panel?.close()
        previewPanel?.close()
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
    }

    private func dismiss(path: String) {
        model.items.removeAll { $0.path == path }
        persistPendingPaths()
        updatePanel()
    }

    @discardableResult
    private func delete(path: String) async -> Bool {
        guard await model.onDeleteFile?(path) == true else { return false }
        dismiss(path: path)
        return true
    }

    func showPreview(path: String) {
        previewAnnotationSession?.cancel()
        previewTask?.cancel()
        let ticket = UUID()
        previewTicket = ticket
        previewTask = Task { [weak self] in
            do {
                let loaded = try await ScreenshotImageLoader.shared.load(URL(fileURLWithPath: path), thumbnail: false)
                guard let self, previewTicket == ticket, !Task.isCancelled else { return }
                presentPreview(path: path, image: NSImage(cgImage: loaded.image, size: .zero))
            } catch {
                guard let self, previewTicket == ticket, !Task.isCancelled else { return }
                let alert = AppThemedAlert()
                alert.messageText = L10n.tr("Dosya açılamadı")
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private func presentPreview(path: String, image: NSImage) {
        previewAnnotationSession?.cancel()
        let annotationSession = ScreenshotAnnotationSession()
        previewAnnotationSession = annotationSession
        let previewPanel = previewPanel ?? makePreviewPanel()
        self.previewPanel = previewPanel
        previewPanel.contentViewController = NSHostingController(
            rootView: ScreenshotShelfPreviewView(
                image: image,
                filename: URL(fileURLWithPath: path).lastPathComponent,
                fileURL: URL(fileURLWithPath: path),
                onClose: { [weak self, weak previewPanel] in
                    self?.previewTicket = UUID()
                    self?.previewTask?.cancel()
                    previewPanel?.orderOut(nil)
                },
                onReveal: { ScreenshotHistoryActionService.reveal(path: path) },
                onCopy: { await ScreenshotHistoryActionService.copyImage(path: path) },
                onOverwriteSaved: { [weak self] in
                    self?.refreshShelfItem(path: path)
                },
                onDelete: { [weak self, weak previewPanel] in
                    Task { @MainActor in
                        guard await self?.delete(path: path) == true else { return }
                        previewPanel?.orderOut(nil)
                    }
                },
                annotationSession: annotationSession
            )
        )
        placePreviewPanel(previewPanel)
        previewPanel.orderFrontRegardless()
        previewPanel.makeKey()
    }

    private func refreshShelfItem(path: String) {
        guard let index = model.items.firstIndex(where: { $0.path == path }) else { return }
        let current = model.items[index]
        let values = try? URL(fileURLWithPath: path)
            .resourceValues(forKeys: [.contentModificationDateKey])
        var refreshedItems = model.items
        refreshedItems[index] = ScreenshotHistoryItem(
            id: current.id,
            name: current.name,
            path: current.path,
            modifiedAt: values?.contentModificationDate ?? Date()
        )
        model.items = refreshedItems
        prepareThumbnails()
    }

    private func updatePanel() {
        prepareThumbnails()
        guard isEnabled, !model.items.isEmpty else {
            panel?.orderOut(nil)
            return
        }

        let panel: ScreenshotShelfPanel
        if let existingPanel = self.panel {
            panel = existingPanel
        } else {
            panel = makePanel()
            panel.contentViewController = NSHostingController(rootView: ScreenshotShelfView(model: model))
            self.panel = panel
        }
        placePanel()
        panel.orderFrontRegardless()
    }

    private func prepareThumbnails() {
        let visible = Array(model.items.prefix(ScreenshotShelfLayout.maximumVisibleItems))
        let paths = Set(visible.map(\.path))
        for path in Array(thumbnailTasks.keys) where !paths.contains(path) {
            thumbnailTasks.removeValue(forKey: path)?.cancel()
        }
        model.thumbnails = model.thumbnails.filter { paths.contains($0.key) }
        loadedThumbnails = loadedThumbnails.filter { paths.contains($0.key) }
        for item in visible where loadedThumbnails[item.path] != item.modifiedAt && thumbnailTasks[item.path] == nil {
            thumbnailTasks[item.path] = Task { [weak self] in
                let loaded = try? await ScreenshotImageLoader.shared.load(URL(fileURLWithPath: item.path), thumbnail: true)
                guard let self, !Task.isCancelled else { return }
                thumbnailTasks[item.path] = nil
                guard model.items.contains(where: { $0.path == item.path && $0.modifiedAt == item.modifiedAt }) else {
                    prepareThumbnails()
                    return
                }
                if let loaded {
                    model.thumbnails[item.path] = NSImage(cgImage: loaded.image, size: .zero)
                    loadedThumbnails[item.path] = item.modifiedAt
                }
            }
        }
    }

    private func makePanel() -> ScreenshotShelfPanel {
        let panel = ScreenshotShelfPanel(
            contentRect: NSRect(origin: .zero, size: ScreenshotShelfLayout.windowSize(itemCount: 1)),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }

    private func makePreviewPanel() -> ScreenshotPreviewPanel {
        let panel = ScreenshotPreviewPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 520),
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = ScreenshotShelfLayout.previewWindowLevel
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isMovable = true
        AppWindowChrome.configure(panel)
        panel.minSize = NSSize(width: 480, height: 420)
        return panel
    }

    private func placePanel() {
        guard let panel else { return }
        let screen = screenForShelf()
        guard let visibleFrame = screen?.visibleFrame else { return }

        let size = ScreenshotShelfLayout.windowSize(itemCount: model.items.count)
        let origin = NSPoint(
            x: visibleFrame.maxX - size.width - ScreenshotShelfLayout.screenMargin,
            y: visibleFrame.minY + ScreenshotShelfLayout.screenMargin
        )
        let targetFrame = NSRect(origin: origin, size: size)
        guard !NSEqualRects(panel.frame, targetFrame) else { return }
        panel.setFrame(targetFrame, display: true, animate: panel.isVisible)
    }

    private func placePreviewPanel(_ panel: NSPanel) {
        guard let visibleFrame = screenForShelf()?.visibleFrame else {
            panel.center()
            return
        }
        let width = min(760, visibleFrame.width - 80)
        let height = min(520, visibleFrame.height - 80)
        panel.setFrame(
            NSRect(
                x: visibleFrame.midX - width / 2,
                y: visibleFrame.midY - height / 2,
                width: width,
                height: height
            ),
            display: true
        )
    }

    private func screenForShelf() -> NSScreen? {
        NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
    }

    private func persistedItems(from snapshot: ScreenshotHistorySnapshot) -> [ScreenshotHistoryItem] {
        let pendingPaths = defaults.stringArray(forKey: "screenshotShelf.pendingPaths") ?? []
        let itemsByPath = Dictionary(uniqueKeysWithValues: snapshot.items.map { ($0.path, $0) })
        return pendingPaths.compactMap { itemsByPath[$0] }
    }

    private func persistPendingPaths() {
        defaults.set(model.items.map(\.path), forKey: "screenshotShelf.pendingPaths")
    }
}

@MainActor
final class ScreenshotShelfModel: ObservableObject {
    @Published var items: [ScreenshotHistoryItem] = []
    @Published var thumbnails: [String: NSImage] = [:]
    var onKeep: (String) -> Void = { _ in }
    var onDelete: (String) -> Void = { _ in }
    var onPreview: (String) -> Void = { _ in }
    var onDeleteFile: ((String) async -> Bool)?
}

private final class ScreenshotShelfPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class ScreenshotPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        orderOut(sender)
    }
}

struct ScreenshotShelfView: View {
    @ObservedObject var model: ScreenshotShelfModel
    @State private var hoveredPath: String?

    private var visibleItems: [ScreenshotHistoryItem] {
        Array(model.items.prefix(ScreenshotShelfLayout.maximumVisibleItems))
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ForEach(Array(visibleItems.enumerated()), id: \.element.id) { index, item in
                screenshotCard(item: item, index: index)
                    .offset(
                        x: CGFloat(index) * ScreenshotShelfLayout.horizontalStep,
                        y: -30 - CGFloat(index) * ScreenshotShelfLayout.verticalStep
                    )
                    .zIndex(ScreenshotShelfLayout.cardZIndex(
                        index: index,
                        itemCount: visibleItems.count,
                        isHovered: hoveredPath == item.path
                    ))
            }

            if model.items.count > 1 {
                Text(verbatim: L10n.tr("\(model.items.count) görüntü"))
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(GlassBackdropView(role: .thin).clipShape(Capsule()))
                    .overlay(Capsule().stroke(Color.white.opacity(0.13), lineWidth: 0.5))
                    .offset(x: ScreenshotShelfLayout.cardSize.width - 74)
                    .zIndex(Double(visibleItems.count + 1))
                    .accessibilityLabel(L10n.tr("Rafta \(model.items.count) ekran görüntüsü var"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(ScreenshotShelfLayout.windowPadding)
        .animation(.spring(response: 0.25, dampingFraction: 0.88), value: model.items)
        .animation(.spring(response: 0.2, dampingFraction: 0.9), value: hoveredPath)
    }

    private func screenshotCard(item: ScreenshotHistoryItem, index: Int) -> some View {
        let isFront = index == 0
        let isHovered = hoveredPath == item.path
        return ZStack(alignment: .bottom) {
            if let image = model.thumbnails[item.path] {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(
                        width: ScreenshotShelfLayout.cardSize.width,
                        height: ScreenshotShelfLayout.cardSize.height
                    )
                    .clipped()
            } else {
                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .overlay {
                        Image(systemName: "photo")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white.opacity(0.42))
                    }
            }

            LinearGradient(
                colors: [.clear, .black.opacity(isFront || isHovered ? 0.82 : 0.34)],
                startPoint: .center,
                endPoint: .bottom
            )

            if isFront || isHovered {
                HStack(spacing: 0) {
                    shelfAction(title: L10n.tr("Sakla"), systemImage: "tray.and.arrow.down") {
                        model.onKeep(item.path)
                    }

                    Divider().overlay(Color.white.opacity(0.14))

                    shelfAction(title: L10n.tr("Sil"), systemImage: "trash") {
                        model.onDelete(item.path)
                    }
                }
                .frame(height: 42)
                .background(GlassBackdropView(role: .thin))
            }
        }
        .frame(width: ScreenshotShelfLayout.cardSize.width, height: ScreenshotShelfLayout.cardSize.height)
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .stroke(Color.white.opacity(isHovered ? 0.34 : 0.18), lineWidth: isHovered ? 1 : 0.5)
        }
        .shadow(color: .black.opacity(0.38), radius: 12, y: 7)
        .scaleEffect(isHovered ? 1.018 : 1)
        .contextMenu {
            Button(L10n.tr("Metin ve QR oku")) { ScreenReadingService.shared.read(path: item.path) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .onTapGesture {
            model.onPreview(item.path)
        }
        .onHover { hovering in
            hoveredPath = hovering ? item.path : (hoveredPath == item.path ? nil : hoveredPath)
        }
        .onDrag {
            NSItemProvider(object: URL(fileURLWithPath: item.path) as NSURL)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("\(item.name), ekran görüntüsü"))
        .accessibilityHint(L10n.tr("Büyütmek için tıkla veya başka bir uygulamaya sürükle"))
    }

    private func shelfAction(
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct ScreenshotShelfPreviewView: View {
    let filename: String
    let fileURL: URL
    let onClose: () -> Void
    let onReveal: () -> Void
    let onCopy: @MainActor () async -> Bool
    let onOverwriteSaved: () -> Void
    let onDelete: () -> Void
    /// Sabitle düğmesi yalnızca verildiğinde görünür (öğe yakalama sonucu).
    let onPin: (() -> Void)?
    @StateObject private var annotationEditor: ScreenshotAnnotationEditor
    @State private var didCopy = false
    @State private var isAnnotating = false
    @ObservedObject private var annotationSession: ScreenshotAnnotationSession
    @State private var copyTask: Task<Void, Never>?
    @State private var copyTicket = UUID()

    init(
        image: NSImage,
        filename: String,
        fileURL: URL,
        onClose: @escaping () -> Void,
        onReveal: @escaping () -> Void,
        onCopy: @escaping @MainActor () async -> Bool,
        onOverwriteSaved: @escaping () -> Void = {},
        onDelete: @escaping () -> Void,
        initiallyAnnotating: Bool = false,
        annotationSession: ScreenshotAnnotationSession = ScreenshotAnnotationSession(),
        editor: ScreenshotAnnotationEditor? = nil,
        onPin: (() -> Void)? = nil
    ) {
        self.onPin = onPin
        self.filename = filename
        self.fileURL = fileURL
        self.onClose = onClose
        self.onReveal = onReveal
        self.onCopy = onCopy
        self.onOverwriteSaved = onOverwriteSaved
        self.onDelete = onDelete
        _annotationEditor = StateObject(wrappedValue: editor ?? ScreenshotAnnotationEditor(image: image))
        _isAnnotating = State(initialValue: initiallyAnnotating)
        _annotationSession = ObservedObject(wrappedValue: annotationSession)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: L10n.tr("Ekran Görüntüsü"))
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                    Text(filename)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }
                Spacer()

                ShareLink(item: fileURL) {
                    previewToolbarIcon("square.and.arrow.up")
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Paylaş"))

                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isAnnotating.toggle()
                        annotationEditor.savedName = nil
                    }
                } label: {
                    previewToolbarIcon(
                        "pencil.tip",
                        foreground: isAnnotating ? .blue : .white.opacity(0.82),
                        background: isAnnotating ? .blue.opacity(0.18) : .white.opacity(0.06)
                    )
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Hızlı işaretleme"))

                Button {
                    copyTask?.cancel()
                    copyTicket = UUID()
                    let ticket = copyTicket
                    copyTask = Task {
                        let copied = await onCopy()
                        guard !Task.isCancelled, copyTicket == ticket else { return }
                        guard copied else { NSSound.beep(); return }
                        withAnimation(.easeOut(duration: 0.14)) { didCopy = true }
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled, copyTicket == ticket else { return }
                        withAnimation(.easeIn(duration: 0.16)) {
                            didCopy = false
                        }
                    }
                } label: {
                    previewToolbarIcon(didCopy ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Görseli kopyala"))

                if let onPin {
                    Button(action: onPin) {
                        previewToolbarIcon("pin")
                    }
                    .buttonStyle(.plain)
                    .help(L10n.tr("Sabitle"))
                }

                Button(action: onReveal) {
                    previewToolbarIcon("folder")
                }
                .buttonStyle(.plain)
                .help(L10n.tr("Finder'da göster"))

                Button(role: .destructive, action: onDelete) {
                    previewToolbarIcon("trash", foreground: .red.opacity(0.9))
                }
                .buttonStyle(.plain)
                .disabled(annotationSession.isSaving)
                .help(L10n.tr("Çöp Sepeti'ne taşı"))

                Button {
                    annotationSession.cancel()
                    copyTask?.cancel()
                    copyTicket = UUID()
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .fontWeight(.bold)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help(L10n.tr("Kapat"))
            }
            .padding(.horizontal, 18)
            .frame(height: 58)
            .background(ScreenshotPreviewWindowDragArea())

            if isAnnotating {
                annotationToolbar
                    .transition(.move(edge: .top).combined(with: .opacity))
            }

            annotationImageArea
        }
        .foregroundStyle(.white)
        .background(AppWindowDragArea())
        .background(AppDetailGlassBackground(accent: .clear))
        .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
        .preferredColorScheme(.dark)
        .onDisappear {
            annotationSession.cancel()
            copyTicket = UUID()
            copyTask?.cancel()
            didCopy = false
        }
    }

    private func previewToolbarIcon(
        _ systemImage: String,
        foreground: Color = .white.opacity(0.82),
        background: Color = .white.opacity(0.06)
    ) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: 30, height: 30)
            .background(background, in: Circle())
            .contentShape(Circle())
    }

    private var annotationToolbar: some View {
        ScreenshotAnnotationToolbar(editor: annotationEditor, isSaving: annotationSession.isSaving) { overwrite in
            saveAnnotations(overwrite: overwrite)
        }
    }

    private func saveAnnotations(overwrite: Bool) {
        annotationEditor.save(using: annotationSession, sourceURL: fileURL,
                              overwrite: overwrite, onOverwrite: { onOverwriteSaved() })
    }

    private var annotationImageArea: some View {
        ScreenshotAnnotationCanvas(editor: annotationEditor, isAnnotating: isAnnotating)
    }
}

private struct ScreenshotPreviewWindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        ScreenshotPreviewDragView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class ScreenshotPreviewDragView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
