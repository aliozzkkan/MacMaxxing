import AppKit
import SwiftUI
import MacMaxxingCore

struct SavedSnippet: Codable, Identifiable, Equatable, PreferenceIdentifiedRecord {
    var id: UUID
    var title: String
    var text: String
}

@MainActor
final class SnippetController {
    static let shared = SnippetController()
    private let key = "savedSnippets.v1"
    private var panel: NSPanel?
    private lazy var persistence = PreferenceCollectionStore<SavedSnippet>(
        key: key, title: L10n.tr("Kısa Metinler"), normalize: preservingUniquePreferenceIDs
    )

    var entries: [SavedSnippet] {
        persistence.load()
    }

    func show() {
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 550, height: 410),
                                 styleMask: [.titled, .closable, .resizable, .utilityWindow],
                                 backing: .buffered, defer: false)
            window.title = L10n.tr("Kısa Metinler")
            window.minSize = NSSize(width: 400, height: 300)
            window.isReleasedWhenClosed = false
            AppWindowChrome.configure(window)
            window.contentView = AppWindowHostingView(rootView: AppWindowShell(
                title: L10n.tr("Kısa Metinler"), symbol: "text.quote",
                onClose: { [weak window] in window?.close() }
            ) { SnippetEditor(key: key, persistence: persistence) })
            window.setContentSize(NSSize(width: 550, height: 410))
            window.center()
            panel = window
        }
        panel?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SnippetEditor: View {
    let key: String
    @State private var persistence: PreferenceCollectionStore<SavedSnippet>
    @State private var snippets: [SavedSnippet] = []
    @State private var savedSnippets: [SavedSnippet]?
    @State private var selectedID: UUID?
    private var selectedIndex: Int? { snippets.firstIndex { $0.id == selectedID } }

    init(key: String, persistence: PreferenceCollectionStore<SavedSnippet>? = nil) {
        self.key = key
        _persistence = State(initialValue: persistence ?? PreferenceCollectionStore(
            key: key, title: L10n.tr("Kısa Metinler"), normalize: preservingUniquePreferenceIDs
        ))
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading) {
                Button { add() } label: { Label(L10n.tr("Yeni kısa metin"), systemImage: "plus") }
                List(selection: $selectedID) {
                    ForEach(snippets) { snippet in
                        Text(snippet.title.isEmpty ? L10n.tr("Adsız") : snippet.title).tag(snippet.id)
                    }
                    .onDelete(perform: remove)
                }.scrollContentBackground(.hidden)
            }.padding(14).frame(width: 180)
            Divider()
            if let index = selectedIndex {
                VStack(alignment: .leading) {
                    TextField(L10n.tr("Başlık"), text: $snippets[index].title)
                    TextEditor(text: $snippets[index].text)
                        .font(.system(.body, design: .monospaced))
                        .scrollContentBackground(.hidden)
                    HStack {
                        Button(L10n.tr("Kopyala")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(snippets[index].text, forType: .string)
                        }
                        Spacer()
                        Button(L10n.tr("Sil"), role: .destructive) { remove(IndexSet(integer: index)) }
                    }
                }.padding(15)
            } else {
                Text(L10n.tr("Bir kısa metin seçin")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            guard savedSnippets == nil else { return }
            snippets = persistence.load()
            savedSnippets = snippets
            selectedID = snippets.first?.id
        }
        .onChange(of: snippets) { _, newValue in
            guard let savedSnippets, newValue != savedSnippets else { return }
            if persistence.save(newValue) { self.savedSnippets = newValue }
        }
        .frame(minWidth: 400, minHeight: 220)
    }

    private func add() {
        let item = SavedSnippet(id: UUID(), title: L10n.tr("Yeni kısa metin"), text: "")
        snippets.append(item)
        selectedID = item.id
    }

    private func remove(_ offsets: IndexSet) {
        snippets.remove(atOffsets: offsets)
        if !snippets.contains(where: { $0.id == selectedID }) { selectedID = snippets.first?.id }
    }
}
