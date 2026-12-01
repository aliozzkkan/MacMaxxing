import AppKit
import SwiftUI
import MacMaxxingCore
import MacMaxxingWidgetFoundation

struct ScratchpadPage: Codable, Identifiable, Equatable, PreferenceIdentifiedRecord {
    var id: UUID
    var title: String
    var text: String
    /// Last edit. Optional so notes saved before it existed still decode (no migration).
    var updatedAt: Date? = nil
}

/// The single source of truth for Quick Notes: the standalone window and the `notes.scratchpad`
/// widget capability both read and edit the same pages through one store, so an edit in one shows
/// in the other without a reload.
@MainActor
final class ScratchpadStore: ObservableObject {
    static let defaultKey = "scratchpad.pages.v1"
    static let shared = ScratchpadStore(storageKey: defaultKey)

    @Published var pages: [ScratchpadPage] = [] {
        didSet { pagesChanged(from: oldValue) }
    }
    /// The page the window shows; the capability's `open` sets it before showing the window.
    @Published var selectedID: UUID?

    private let persistence: PreferenceCollectionStore<ScratchpadPage>
    private var savedPages: [ScratchpadPage]?
    private var observers: [UUID: () -> Void] = [:]
    private var isStamping = false

    init(storageKey: String, persistence: PreferenceCollectionStore<ScratchpadPage>? = nil) {
        self.persistence = persistence ?? PreferenceCollectionStore(
            key: storageKey, title: L10n.tr("Hızlı Notlar"), normalize: preservingUniquePreferenceIDs
        )
    }

    /// Reads the saved pages once. A placeholder or recovered collection is not a user edit, so
    /// opening a damaged note must not trigger an autosave.
    func load() {
        guard savedPages == nil else { return }
        let saved = persistence.load()
        pages = saved.isEmpty ? [ScratchpadPage(id: UUID(), title: L10n.tr("Yeni not"), text: "")] : saved
        savedPages = pages
        if selectedID == nil || !pages.contains(where: { $0.id == selectedID }) { selectedID = pages.first?.id }
        notifyObservers()
    }

    func page(_ id: UUID) -> ScratchpadPage? { pages.first { $0.id == id } }

    @discardableResult
    func addPage(title: String? = nil, text: String = "") -> ScratchpadPage {
        load()
        let page = ScratchpadPage(id: UUID(), title: title ?? L10n.tr("Yeni not"), text: text)
        pages.append(page)
        selectedID = page.id
        return page
    }

    func remove(_ id: UUID) {
        load()
        pages.removeAll { $0.id == id }
        if pages.isEmpty { addPage() } else if selectedID == id || selectedID == nil { selectedID = pages.first?.id }
    }

    /// Replaces the title and/or text of a page; false when the page does not exist.
    @discardableResult
    func update(_ id: UUID, title: String? = nil, text: String? = nil) -> Bool {
        load()
        guard let index = pages.firstIndex(where: { $0.id == id }) else { return false }
        if let title { pages[index].title = title }
        if let text { pages[index].text = text }
        return true
    }

    @discardableResult
    func addObserver(_ handler: @escaping () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func removeObserver(_ token: UUID) { observers[token] = nil }

    private func pagesChanged(from old: [ScratchpadPage]) {
        // Before the first load (or while it assigns) nothing is an edit.
        guard savedPages != nil, !isStamping, old != pages else { return }
        isStamping = true
        defer { isStamping = false }
        // Pages whose content changed get a fresh edit time (a reorder alone does not).
        let previous = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Date()
        for index in pages.indices {
            let page = pages[index]
            if let before = previous[page.id], before.title == page.title, before.text == page.text { continue }
            pages[index].updatedAt = now
        }
        if let savedPages, savedPages != pages, persistence.save(pages) { self.savedPages = pages }
        notifyObservers()
    }

    private func notifyObservers() {
        for handler in observers.values { handler() }
    }
}

@MainActor
final class ScratchpadController {
    static let shared = ScratchpadController()
    private var panel: NSPanel?

    func show(pageID: UUID? = nil) {
        let store = ScratchpadStore.shared
        store.load()
        if let pageID, store.page(pageID) != nil { store.selectedID = pageID }
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 470),
                                 styleMask: [.titled, .closable, .resizable, .utilityWindow],
                                 backing: .buffered, defer: false)
            window.title = L10n.tr("Hızlı Notlar")
            window.minSize = NSSize(width: 460, height: 320)
            window.isReleasedWhenClosed = false
            AppWindowChrome.configure(window)
            window.contentView = AppWindowHostingView(rootView: AppWindowShell(
                title: L10n.tr("Hızlı Notlar"), symbol: "note.text",
                onClose: { [weak window] in window?.close() }
            ) { ScratchpadView(storageKey: ScratchpadStore.defaultKey) })
            window.setContentSize(NSSize(width: 660, height: 470))
            window.center()
            panel = window
        }
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct ScratchpadView: View {
    @StateObject private var store: ScratchpadStore
    @State private var showsPreview = false

    init(storageKey: String, persistence: PreferenceCollectionStore<ScratchpadPage>? = nil) {
        // The default key is the app-wide store the widget shares; any other key (tests) is private.
        let shared = storageKey == ScratchpadStore.defaultKey && persistence == nil
        _store = StateObject(wrappedValue: shared
            ? ScratchpadStore.shared
            : ScratchpadStore(storageKey: storageKey, persistence: persistence))
    }

    private var selectedIndex: Int? { store.pages.firstIndex { $0.id == store.selectedID } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(store.pages) { page in
                            Button { store.selectedID = page.id } label: {
                                Text(page.title.isEmpty ? L10n.tr("Adsız not") : page.title)
                                    .lineLimit(1).frame(maxWidth: 130)
                            }
                                .buttonStyle(AppWindowButtonStyle())
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(store.selectedID == page.id ? Color.accentColor : .clear))
                                .contextMenu {
                                    Button(L10n.tr("Notu sil"), role: .destructive) { store.remove(page.id) }
                                }
                        }
                    }
                }
                Button { store.addPage() } label: { Image(systemName: "plus") }
                    .help(L10n.tr("Yeni not"))
                Toggle(L10n.tr("Önizleme"), isOn: $showsPreview).toggleStyle(.button)
                Button(L10n.tr("Dışa aktar")) { exportSelected() }.disabled(selectedIndex == nil)
            }
            .padding(12)
            Divider()
            if let index = selectedIndex {
                TextField(L10n.tr("Not başlığı"), text: $store.pages[index].title)
                    .font(.headline).textFieldStyle(.plain).padding(.horizontal, 14).padding(.top, 12)
                if showsPreview {
                    ScrollView { WidgetMarkdownText(source: store.pages[index].text, size: 13).padding(14) }
                } else {
                    TextEditor(text: $store.pages[index].text)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden).padding(14)
                }
            }
        }
        .onAppear { store.load() }
        .frame(minWidth: 460, minHeight: 240)
    }

    private func exportSelected() {
        guard let index = selectedIndex else { return }
        let page = store.pages[index]
        let panel = NSSavePanel()
        panel.nameFieldStringValue = page.title + ".md"
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
        ScratchpadExportService.write(page.text, to: url)
    }
}

@MainActor
enum ScratchpadExportService {
    @discardableResult
    static func write(_ text: String, to url: URL, reportError: (Error) -> Void = { error in
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Dosya kaydedilemedi")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }) -> Bool {
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            return true
        } catch {
            reportError(error)
            return false
        }
    }
}
