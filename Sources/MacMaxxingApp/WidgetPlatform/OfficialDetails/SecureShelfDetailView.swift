import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

private let secureDropTypes = [UTType.fileURL.identifier, UTType.utf8PlainText.identifier, UTType.url.identifier, UTType.png.identifier]

enum SecureShelfNoteEditorContent {
    static func text(from data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else { throw SecureShelfError.invalidData }
        return text
    }
}

/// Güvenli Raf eylemleri: her biri `secure.shelf` yeteneğinin bir yöntemine gider (kullanıcı
/// tıklaması). Not metni ve önizlemeler ana makinede kalır; yetenek ve betik onları bu yoldan görmez.
struct SecureShelfDetailActions {
    var unlock: () async -> Void = {}
    var lock: () -> Void = {}
    var pickFiles: () -> Void = {}
    /// Boş bir not oluşturur ve kimliğini döndürür.
    var newNote: () async -> UUID? = { nil }
    var copyNote: (UUID) -> Void = { _ in }
    var export: (UUID) -> Void = { _ in }
    var remove: (UUID) -> Void = { _ in }
}

struct SecureShelfDetailView: View {
    @ObservedObject var store: SecureShelfStore
    var actions = SecureShelfDetailActions()
    var onClose: () -> Void = {}
    var initialSelection: UUID? = nil
    var initialPreview: SecureShelfLoadedPreview? = nil
    var previewLoading = false
    @State private var targeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L10n.tr("Güvenli Raf"), systemImage: "lock.shield")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                if store.isUnlocked {
                    Button { actions.lock() } label: { Label(L10n.tr("Kilitle"), systemImage: "lock") }
                        .buttonStyle(.bordered)
                }
                // Eski popup'ta kapat düğmesi raf seçicinin satırındaydı; seçici artık yok.
                Button(action: onClose) { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help(L10n.tr("Kapat"))
            }
            if store.isUnlocked {
                SecureShelfUnlockedView(store: store, actions: actions, initialSelection: initialSelection,
                                        initialPreview: initialPreview, previewLoading: previewLoading).id(store.sessionID)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "lock.shield").font(.system(size: 42, weight: .ultraLight)).foregroundStyle(.mint)
                    Text(L10n.tr("Dosyaların ve notların sana özel."))
                        .font(.system(size: 18, weight: .semibold)).multilineTextAlignment(.center)
                    Text(L10n.tr("İçerikler bu Mac'te şifreli saklanır. Açmak için Touch ID veya Mac giriş parolanı kullan."))
                        .font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button { Task { await actions.unlock() } } label: {
                        Label(store.isBusy ? L10n.tr("Doğrulanıyor…") : L10n.tr("Kilidi aç"), systemImage: "touchid")
                    }.buttonStyle(.bordered).disabled(store.isBusy)
                    Text(L10n.tr("2 dakika işlem yapılmadığında ve Mac kilitlendiğinde yeniden kilitlenir."))
                        .font(.system(size: 10)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let message = store.displayMessage {
                Text(message).font(.system(size: 11)).foregroundStyle(.orange)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if targeted { RoundedRectangle(cornerRadius: 12).strokeBorder(.mint, lineWidth: 1) } }
        .onDrop(of: secureDropTypes, isTargeted: $targeted, perform: store.acceptDrop)
    }
}

private struct SecureShelfUnlockedView: View {
    @ObservedObject var store: SecureShelfStore
    let actions: SecureShelfDetailActions
    @State private var selected: UUID?
    @State private var search = ""
    @State private var text = ""
    @State private var preview: SecureShelfLoadedPreview?
    @State private var deleting: UUID?
    @State private var selectionTicket = UUID()
    @State private var readTask: Task<Void, Never>?
    @State private var isLoadingPreview = false
    @State private var didLoadNote = false
    private let injectedPreview: Bool
    private let needsInitialLoad: Bool

    init(store: SecureShelfStore, actions: SecureShelfDetailActions, initialSelection: UUID? = nil,
         initialPreview: SecureShelfLoadedPreview? = nil, previewLoading: Bool = false) {
        self.store = store
        self.actions = actions
        injectedPreview = initialPreview != nil || previewLoading
        _selected = State(initialValue: initialSelection)
        let note = store.entries.first { $0.id == initialSelection }?.kind == .note
        let data = note ? initialSelection.flatMap { store.cachedNoteContent(for: $0) } : nil
        let noteText = data.flatMap { try? SecureShelfNoteEditorContent.text(from: $0) }
        needsInitialLoad = initialSelection != nil && (note ? noteText == nil : true)
        _text = State(initialValue: noteText ?? "")
        _didLoadNote = State(initialValue: note && noteText != nil)
        _preview = State(initialValue: initialPreview)
        _isLoadingPreview = State(initialValue: previewLoading)
    }

    private var selectedEntry: SecureShelfEntry? { store.entries.first { $0.id == selected } }
    private var filtered: [SecureShelfEntry] {
        store.entries.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Button { actions.pickFiles() } label: { Label(L10n.tr("Dosya ekle"), systemImage: "plus") }
                Button {
                    Task { @MainActor in
                        if let id = await actions.newNote() { select(id) }
                    }
                } label: { Label(L10n.tr("Yeni not"), systemImage: "square.and.pencil") }
                Spacer()
                if store.isBusy { ProgressView().controlSize(.small) }
            }.buttonStyle(.bordered).disabled(store.isBusy)
            TextField(L10n.tr("Güvenli Raf'ta ara"), text: $search)
                .textFieldStyle(.roundedBorder).onChange(of: search) { _, _ in store.touch() }
            HStack(alignment: .top, spacing: 12) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(filtered) { entry in
                            Button { select(entry.id) } label: {
                                HStack(alignment: .top, spacing: 7) {
                                    Image(systemName: entry.kind == .note ? "note.text" : "doc")
                                        .frame(width: 16)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(entry.byteCount), countStyle: .file))
                                            .font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }.padding(7).frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(selected == entry.id ? Color.mint.opacity(0.65) : .clear) }
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(width: 172)
                Divider()
                editor.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }.frame(maxHeight: .infinity)
            Text(L10n.tr("Sürükle-bırak ile şifreli kopya eklenir; kaynak dosya dışarıda kalır."))
                .font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(2)
        }
        .onChange(of: store.isUnlocked) { _, unlocked in
            if !unlocked { preview = nil; text = ""; search = ""; selected = nil }
        }
        .onAppear {
            if !injectedPreview, needsInitialLoad, let selected { select(selected) }
        }
        .onDisappear {
            selectionTicket = UUID()
            readTask?.cancel()
            readTask = nil
        }
        .alert(L10n.tr("Şifreli öğe silinsin mi?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button(L10n.tr("İptal"), role: .cancel) { deleting = nil }
            Button(L10n.tr("Sil"), role: .destructive) {
                if let deleting { actions.remove(deleting) }
                selected = nil; preview = nil; text = ""; deleting = nil
            }
        } message: { Text(L10n.tr("Bu işlem geri alınamaz. Dışarıdaki kaynak dosya silinmez.")) }
    }

    @ViewBuilder private var editor: some View {
        if let entry = selectedEntry {
            VStack(alignment: .leading, spacing: 8) {
                if entry.kind == .note, didLoadNote, !isLoadingPreview {
                    TextEditor(text: Binding(get: { text }, set: { value in
                        guard didLoadNote, store.isUnlocked, selected == entry.id,
                              store.saveNoteDeferred(id: entry.id, text: value) else { return }
                        text = value
                    })).font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(WidgetInk.fg(0.1)) }
                    Text(L10n.tr("Notlar otomatik kaydedilir."))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                } else if isLoadingPreview {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if entry.kind == .note {
                    Text(SecureShelfError.invalidData.localizedDescription)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else if case .pdf(let document)? = preview {
                    SecureShelfPDFPreview(document: document)
                } else if case .image(let image)? = preview {
                    Image(nsImage: NSImage(cgImage: image, size: .zero)).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Image(systemName: "doc.fill").font(.system(size: 30)).foregroundStyle(.mint)
                        Text(entry.name).font(.system(size: 14, weight: .medium)).lineLimit(4)
                        Text(L10n.tr("Dosya şifreli saklanıyor. Başka bir uygulamada kullanmak için dışa aktar."))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }.frame(maxHeight: .infinity, alignment: .topLeading)
                }
                HStack(spacing: 6) {
                    if entry.kind == .note {
                        Button { actions.copyNote(entry.id) } label: { Image(systemName: "doc.on.doc") }
                            .disabled(isLoadingPreview || !didLoadNote)
                            .help(L10n.tr("Metni kopyala; kilitlenince pano temizlenir"))
                    }
                    Button { actions.export(entry.id) } label: { Label(L10n.tr("Dışa aktar"), systemImage: "square.and.arrow.up") }
                    Spacer(minLength: 0)
                    Button { deleting = entry.id } label: { Image(systemName: "trash") }.help(L10n.tr("Sil"))
                }.buttonStyle(.bordered)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "tray.and.arrow.down").font(.system(size: 30, weight: .light)).foregroundStyle(.mint)
                Text(L10n.tr("Dosya, metin veya bağlantı bırak."))
                    .font(.system(size: 16, weight: .semibold))
                Text(L10n.tr("Bir öğe seçerek görüntüleyebilir veya yeni bir not yazabilirsin."))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }
    private func select(_ id: UUID) {
        selectionTicket = UUID()
        readTask?.cancel()
        readTask = nil
        guard let entry = store.entries.first(where: { $0.id == id }) else { return }
        let ticket = selectionTicket
        preview = nil
        selected = id
        text = ""
        didLoadNote = false
        isLoadingPreview = true
        readTask = Task { @MainActor in
            do {
                if entry.kind == .file {
                    let loaded = try await store.loadPreview(for: id)
                    guard selectionTicket == ticket, store.isUnlocked, store.entries.contains(where: { $0.id == id }) else { return }
                    preview = loaded
                } else {
                    let data = try await store.loadContent(for: id)
                    guard selectionTicket == ticket, store.isUnlocked, store.entries.contains(where: { $0.id == id }) else { return }
                    text = try SecureShelfNoteEditorContent.text(from: data)
                    didLoadNote = true
                }
                isLoadingPreview = false
            } catch {
                if selectionTicket == ticket, store.isUnlocked, !Task.isCancelled {
                    isLoadingPreview = false
                    store.message = error.localizedDescription
                }
            }
        }
    }
}

struct SecureShelfPDFPreview: NSViewRepresentable {
    let document: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = document
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {
        if view.document !== document { view.document = document }
    }
    static func dismantleNSView(_ view: PDFView, coordinator: ()) { view.document = nil }
}
