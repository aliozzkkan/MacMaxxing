import AppKit
import Combine
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import UniformTypeIdentifiers

/// One vault entry as the capability lists it.
struct SecureShelfItem: Equatable, Sendable {
    let id: String
    /// "file", "image" or "note".
    let kind: String
    let name: String
    let addedAt: Date
}

/// The encrypted vault (`SecureShelfStore`: Keychain key, Touch ID, encrypted records) as the
/// capability sees it. Tests use a fake, so they never reach Touch ID, the Keychain or the disk.
@MainActor
protocol SecureShelfVaulting: AnyObject, Sendable {
    var isUnlocked: Bool { get }
    var items: [SecureShelfItem] { get }
    /// Called whenever the vault locks (manual, timeout, sleep or screen lock).
    var onLocked: (@MainActor () -> Void)? { get set }
    func unlock() async
    func lock()
    func addFiles(_ urls: [URL]) async
    func pickFiles()
    /// Creates an empty note and returns its id.
    func newNote() -> String?
    func noteText(id: String) async -> String?
    func saveNote(id: String, text: String) -> Bool
    func copyNote(id: String)
    func export(id: String)
    func remove(id: String)
    func previewImage(id: String) async -> NSImage?
    /// The vault's own store, for the native detail view only (host side; a package script never
    /// reaches it). Note text and previews are read from it there and never cross the bridge.
    var detailStore: SecureShelfStore? { get }
}

extension SecureShelfVaulting {
    var detailStore: SecureShelfStore? { nil }
}

/// The real vault. Touch ID itself stays in `SecureShelfStore.unlock()`.
@MainActor
final class LiveSecureShelfVault: SecureShelfVaulting {
    private let store: SecureShelfStore
    private var observation: AnyCancellable?
    var onLocked: (@MainActor () -> Void)? {
        didSet { observeIfNeeded() }
    }

    init(store: SecureShelfStore = .shared) {
        self.store = store
    }

    private func observeIfNeeded() {
        guard onLocked != nil, observation == nil else { return }
        observation = store.$isUnlocked.removeDuplicates().dropFirst().sink { [weak self] unlocked in
            guard !unlocked else { return }
            Task { @MainActor in self?.onLocked?() }
        }
    }

    var isUnlocked: Bool { store.isUnlocked }
    var detailStore: SecureShelfStore? { store }

    var items: [SecureShelfItem] {
        store.entries.map { entry in
            SecureShelfItem(id: entry.id.uuidString, kind: Self.kind(of: entry), name: entry.name, addedAt: entry.createdAt)
        }
    }

    private static func kind(of entry: SecureShelfEntry) -> String {
        if entry.kind == .note { return "note" }
        let type = UTType(filenameExtension: URL(fileURLWithPath: entry.name).pathExtension)
        return type?.conforms(to: .image) == true ? "image" : "file"
    }

    func unlock() async { await store.unlock() }
    func lock() { store.lock() }
    func addFiles(_ urls: [URL]) async { await store.addFiles(urls) }
    func pickFiles() { store.pickFiles() }
    func newNote() -> String? { store.saveNote(text: "")?.uuidString }

    func noteText(id: String) async -> String? {
        guard let uuid = UUID(uuidString: id), let data = try? await store.loadContent(for: uuid) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveNote(id: String, text: String) -> Bool {
        guard let uuid = UUID(uuidString: id) else { return false }
        return store.saveNoteDeferred(id: uuid, text: text)
    }

    func copyNote(id: String) {
        if let uuid = UUID(uuidString: id) { store.copyNote(id: uuid) }
    }

    func export(id: String) {
        if let uuid = UUID(uuidString: id) { store.export(id: uuid) }
    }

    func remove(id: String) {
        if let uuid = UUID(uuidString: id) { store.remove(id: uuid) }
    }

    func previewImage(id: String) async -> NSImage? {
        guard let uuid = UUID(uuidString: id), let preview = try? await store.loadPreview(for: uuid),
              case .image(let image) = preview else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

/// `secure.shelf` — the encrypted vault (Touch ID, Keychain key) behind the Secure Shelf package.
///
/// The script never sees vault content: note text and image previews live in the host's
/// `WidgetContentStore` and reach the script only as `"h_<uuid>"` handles. Locking (manual or
/// automatic) revokes every handle this capability issued and emits `locked`.
///
/// Methods:
/// - `state()` → `{locked, itemCount}`.
/// - `unlock()` → state (Touch ID / Mac password; user action only). `lock()` → state.
/// - `list({query?})` → `{items: [{id, kind: "file" | "image" | "note", name, addedAt, preview?: handle}]}`;
///   empty while locked.
/// - `add({items: [{handle}]})` → `{added}`: drop handles (files, images, text and links) are
///   encrypted into the vault. `pickFiles()` and `newNote()` (→ `{id}`) open the picker / add an empty note.
/// - `note({id})` → `{handle}`: a text handle; `saveNote({handle})` writes the edited text back.
/// - `copyNote({id})`, `export({id})`, `remove({id})`.
/// `unlock`, `pickFiles`, `add`, `newNote`, `saveNote`, `copyNote`, `export` and `remove` run only for a user action.
final class SecureShelfCapability: WidgetCapability {
    static let name = "secure.shelf"
    static let version = 1
    static let permission: WidgetPackageCapability? = .secureVault
    static let userActionMethods: Set<String> = ["unlock", "pickFiles", "copyNote", "export", "remove", "add", "newNote", "saveNote"]

    /// How many image previews one `list` call prepares.
    static let previewLimit = 40

    enum CapabilityError: Error, Equatable, LocalizedError {
        case locked
        case invalidArguments(String)

        var errorDescription: String? {
            switch self {
            case .locked: return "the vault is locked"
            case .invalidArguments(let method): return "\(method): invalid arguments"
            }
        }
    }

    /// The handles issued since the vault was unlocked, main actor only.
    @MainActor
    private final class Issued {
        var noteHandles: [String: String] = [:]
        var noteForHandle: [String: String] = [:]
        var previewHandles: [String: String] = [:]
    }

    private let vault: any SecureShelfVaulting
    private let content: WidgetContentStore
    private let relay = CapabilityEventRelay()
    private let issued = Issued()
    private var owner: WidgetContentOwner { .capability(Self.name) }

    init(vault: any SecureShelfVaulting, content: WidgetContentStore) {
        self.vault = vault
        self.content = content
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    /// Host-side typed accessor for the native detail view. It is not a bridge method: the
    /// vault's note text and previews stay on the host.
    @MainActor
    var detailStore: SecureShelfStore? { vault.detailStore }

    func start() async {
        await MainActor.run { vault.onLocked = { [weak self] in self?.didLock() } }
    }

    func stop() async {
        await MainActor.run { vault.onLocked = nil }
    }

    /// Revokes every handle and tells the instances.
    @MainActor
    func didLock() {
        content.revoke(owner: owner)
        issued.noteHandles = [:]
        issued.noteForHandle = [:]
        issued.previewHandles = [:]
        relay.emit(Self.name, "locked", stateValue())
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "state":
            return await MainActor.run { stateValue() }
        case "unlock":
            await vault.unlock()
            let value = await MainActor.run { stateValue() }
            relay.emit(Self.name, "changed", value)
            return value
        case "lock":
            await MainActor.run {
                vault.lock()
                didLock()
            }
            return await MainActor.run { stateValue() }
        case "list":
            return try await list(query: arguments["query"]?.stringValue)
        case "add":
            return try await add(arguments["items"])
        case "pickFiles":
            try await requireUnlocked()
            await vault.pickFiles()
            return .null
        case "newNote":
            try await requireUnlocked()
            guard let id = await vault.newNote() else { throw CapabilityError.invalidArguments(method) }
            relay.emit(Self.name, "changed", await MainActor.run { stateValue() })
            return .object(["id": .string(id)])
        case "note":
            return try await note(id: try Self.id(arguments, method))
        case "saveNote":
            return try await saveNote(handle: arguments["handle"]?.stringValue)
        case "copyNote":
            try await requireUnlocked()
            await vault.copyNote(id: try Self.id(arguments, method))
            return .null
        case "export":
            try await requireUnlocked()
            await vault.export(id: try Self.id(arguments, method))
            return .null
        case "remove":
            try await requireUnlocked()
            let id = try Self.id(arguments, method)
            await MainActor.run {
                vault.remove(id: id)
                forgetHandles(for: id)
            }
            relay.emit(Self.name, "changed", await MainActor.run { stateValue() })
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Methods

    @MainActor
    private func stateValue() -> JSONValue {
        .object([
            "locked": .bool(!vault.isUnlocked),
            "itemCount": .number(vault.isUnlocked ? Double(vault.items.count) : 0)
        ])
    }

    private func requireUnlocked() async throws {
        guard await vault.isUnlocked else { throw CapabilityError.locked }
    }

    private static func id(_ arguments: JSONValue, _ method: String) throws -> String {
        guard let id = arguments["id"]?.stringValue, !id.isEmpty else { throw CapabilityError.invalidArguments(method) }
        return id
    }

    private func list(query: String?) async throws -> JSONValue {
        guard await vault.isUnlocked else { return .object(["items": .array([])]) }
        let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let items = await vault.items.filter { needle.isEmpty || $0.name.lowercased().contains(needle) }
        var rows: [JSONValue] = []
        var previews = 0
        for item in items {
            var fields: [String: JSONValue] = [
                "id": .string(item.id), "kind": .string(item.kind), "name": .string(item.name),
                "addedAt": .number(item.addedAt.timeIntervalSince1970.rounded())
            ]
            if item.kind == "image", previews < Self.previewLimit, let handle = await previewHandle(for: item.id) {
                fields["preview"] = .string(handle)
                previews += 1
            }
            rows.append(.object(fields))
        }
        return .object(["items": .array(rows)])
    }

    private func previewHandle(for id: String) async -> String? {
        if let existing = await MainActor.run(body: { issued.previewHandles[id] }) { return existing }
        guard let image = await vault.previewImage(id: id) else { return nil }
        return await MainActor.run {
            // The vault may have locked while the preview loaded.
            guard vault.isUnlocked else { return nil }
            let handle = content.register(.image(image), owner: owner)
            issued.previewHandles[id] = handle
            return handle
        }
    }

    private func note(id: String) async throws -> JSONValue {
        try await requireUnlocked()
        guard let text = await vault.noteText(id: id) else { throw CapabilityError.invalidArguments("note") }
        let handle: String? = await MainActor.run {
            guard vault.isUnlocked else { return nil }
            if let existing = issued.noteHandles[id], content.setText(text, for: existing) { return existing }
            let handle = content.register(.text(text), owner: owner)
            issued.noteHandles[id] = handle
            issued.noteForHandle[handle] = id
            return handle
        }
        guard let handle else { throw CapabilityError.locked }
        return .object(["handle": .string(handle)])
    }

    private func saveNote(handle: String?) async throws -> JSONValue {
        guard let handle else { throw CapabilityError.invalidArguments("saveNote") }
        let saved: Bool = await MainActor.run {
            guard vault.isUnlocked, let id = issued.noteForHandle[handle], let text = content.text(for: handle) else { return false }
            return vault.saveNote(id: id, text: text)
        }
        return .object(["saved": .bool(saved)])
    }

    private func add(_ items: JSONValue?) async throws -> JSONValue {
        try await requireUnlocked()
        guard case .array(let entries)? = items else { throw CapabilityError.invalidArguments("add") }
        let handles = entries.compactMap { $0["handle"]?.stringValue }
        let resolved: (files: [URL], notes: [String], temporary: [URL]) = await MainActor.run {
            var files: [URL] = []
            var notes: [String] = []
            var temporary: [URL] = []
            for handle in handles {
                // Only handles the host registered for a drop onto an instance.
                guard case .instance? = content.owner(of: handle) else { continue }
                if let url = content.fileURL(for: handle) {
                    files.append(url)
                } else if let text = content.text(for: handle) {
                    notes.append(text)
                } else if let image = content.image(for: handle), let url = Self.temporaryPNG(image) {
                    files.append(url)
                    temporary.append(url)
                }
            }
            return (files, notes, temporary)
        }
        defer { resolved.temporary.forEach { try? FileManager.default.removeItem(at: $0) } }
        if !resolved.files.isEmpty { await vault.addFiles(resolved.files) }
        for text in resolved.notes {
            if let id = await vault.newNote() { _ = await vault.saveNote(id: id, text: text) }
        }
        relay.emit(Self.name, "changed", await MainActor.run { stateValue() })
        return .object(["added": .number(Double(resolved.files.count + resolved.notes.count))])
    }

    @MainActor
    private func forgetHandles(for id: String) {
        if let handle = issued.noteHandles.removeValue(forKey: id) { issued.noteForHandle[handle] = nil }
        issued.previewHandles[id] = nil
    }

    @MainActor
    private static func temporaryPNG(_ image: NSImage) -> URL? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Dropped Image \(UUID().uuidString.prefix(8)).png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}
