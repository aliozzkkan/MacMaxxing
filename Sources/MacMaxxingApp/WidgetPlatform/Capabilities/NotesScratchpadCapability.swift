import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `notes.scratchpad` — the Quick Notes pages (`ScratchpadStore`), the same store the standalone
/// notes window edits. Consent category `notes`.
///
/// Methods (note ids are the page UUIDs):
/// - `list({limit?})` → `{count, items: [{id, title, preview, updatedAt}]}`, newest edit first; `preview` is
///   the first two non-empty lines cut at 160 characters (`limit` 1…100, default 50).
/// - `read({id})` → `{id, title, text}` (text cut at 20 000 characters).
/// - `append({text, id?})` → `{id}`: adds `text` as a new line at the end of the page `id` (the newest
///   edited page when omitted). Blank text is ignored (`{id: null}`).
/// - `create({title?, text?})` → `{id}`; `update({id, text?, title?})` → `{ok}`.
/// - `delete({id})` → `{ok}` (only while a user action is handled; the store keeps at least one page).
/// - `open({id?})` → `{ok}`: shows the standalone window on that page.
/// - `editor({id})` → `{handle, id}`: a text handle for the `textEditor` node (autosave), filled with the
///   page text; `commit({id, handle})` → `{ok}` writes the handle's text back to the page.
/// - Event `changed` (`{count}`) whenever any page changes, whoever changed it.
final class NotesScratchpadCapability: WidgetCapability, @unchecked Sendable {
    static let name = "notes.scratchpad"
    static let version = 1
    static let permission: WidgetPackageCapability? = .notes
    /// Everything that changes or opens notes; `list`, `read` and `editor` stay available to refresh timers.
    static let userActionMethods: Set<String> = ["delete", "append", "create", "update", "open", "commit"]

    static let maximumTextCharacters = 20_000
    static let maximumPreviewCharacters = 160

    private let store: @MainActor () -> ScratchpadStore
    private let content: WidgetContentStore
    private let openWindow: @MainActor (UUID?) -> Void
    private let relay = CapabilityEventRelay()
    private let lock = NSLock()
    private var observerToken: UUID?
    /// Text handles handed out by `editor`, by page id: reused so one editor keeps one handle.
    private var editorHandles: [UUID: String] = [:]
    private var handleOwners: [String: UUID] = [:]

    init(
        store: @escaping @MainActor () -> ScratchpadStore = { ScratchpadStore.shared },
        content: WidgetContentStore,
        openWindow: @escaping @MainActor (UUID?) -> Void = { ScratchpadController.shared.show(pageID: $0) }
    ) {
        self.store = store
        self.content = content
        self.openWindow = openWindow
    }

    func attach(events: any WidgetCapabilityEventSink) { relay.attach(events) }

    func start() async {
        guard lock.withLock({ observerToken == nil }) else { return }
        let store = self.store
        let token = await MainActor.run {
            let instance = store()
            instance.load()
            return instance.addObserver { [weak self] in self?.emitChanged() }
        }
        lock.withLock { observerToken = token }
    }

    func stop() async {
        guard let token = lock.withLock({ () -> UUID? in
            defer { observerToken = nil }
            return observerToken
        }) else { return }
        let store = self.store
        await MainActor.run { store().removeObserver(token) }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "list": return try await list(arguments)
        case "read": return try await read(arguments)
        case "append": return try await append(arguments)
        case "create": return try await create(arguments)
        case "update": return try await update(arguments)
        case "delete": return try await delete(arguments)
        case "open": return try await open(arguments)
        case "editor": return try await editor(arguments)
        case "commit": return try await commit(arguments)
        default: throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Methods

    private func list(_ arguments: JSONValue) async throws -> JSONValue {
        let limit = try OfficialStatusJSON.clampedInteger(arguments, key: "limit", default: 50, range: 1...100)
        let store = self.store
        return await MainActor.run {
            let instance = store()
            instance.load()
            let rows = Self.newestFirst(instance.pages).prefix(limit).map { page -> JSONValue in
                .object([
                    "id": .string(page.id.uuidString),
                    "title": .string(page.title),
                    "preview": .string(Self.preview(page.text)),
                    "updatedAt": page.updatedAt.map(OfficialStatusJSON.number) ?? .null
                ])
            }
            return .object(["count": .number(Double(instance.pages.count)), "items": .array(Array(rows))])
        }
    }

    private func read(_ arguments: JSONValue) async throws -> JSONValue {
        let id = try Self.pageID(arguments)
        let store = self.store
        guard let page = await MainActor.run(body: { () -> ScratchpadPage? in
            let instance = store()
            instance.load()
            return instance.page(id)
        }) else { throw OfficialStatusCapabilityError.unknownItem }
        return .object([
            "id": .string(page.id.uuidString),
            "title": .string(page.title),
            "text": .string(String(page.text.prefix(Self.maximumTextCharacters)))
        ])
    }

    private func append(_ arguments: JSONValue) async throws -> JSONValue {
        guard let text = arguments["text"]?.stringValue else {
            throw OfficialStatusCapabilityError.invalidArguments("text must be a string")
        }
        let line = String(text.prefix(Self.maximumTextCharacters)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return .object(["id": .null]) }
        let requested = try Self.optionalPageID(arguments)
        let store = self.store
        let id: UUID? = try await MainActor.run {
            let instance = store()
            instance.load()
            let target: ScratchpadPage?
            if let requested {
                guard let page = instance.page(requested) else { throw OfficialStatusCapabilityError.unknownItem }
                target = page
            } else {
                target = Self.newestFirst(instance.pages).first
            }
            guard let target else { return nil }
            let separator = target.text.isEmpty || target.text.hasSuffix("\n") ? "" : "\n"
            instance.update(target.id, text: target.text + separator + line)
            return target.id
        }
        return .object(["id": id.map { .string($0.uuidString) } ?? .null])
    }

    private func create(_ arguments: JSONValue) async throws -> JSONValue {
        let title = arguments["title"]?.stringValue.map { String($0.prefix(200)) }
        let text = String((arguments["text"]?.stringValue ?? "").prefix(Self.maximumTextCharacters))
        let store = self.store
        let id = await MainActor.run { () -> UUID in
            let instance = store()
            instance.load()
            // The empty placeholder page a fresh install shows is reused instead of leaving it behind.
            if instance.pages.count == 1, let only = instance.pages.first, only.text.isEmpty {
                instance.update(only.id, title: title, text: text)
                instance.selectedID = only.id
                return only.id
            }
            return instance.addPage(title: title.flatMap { $0.isEmpty ? nil : $0 }, text: text).id
        }
        return .object(["id": .string(id.uuidString)])
    }

    private func update(_ arguments: JSONValue) async throws -> JSONValue {
        let id = try Self.pageID(arguments)
        let text = arguments["text"]?.stringValue.map { String($0.prefix(Self.maximumTextCharacters)) }
        let title = arguments["title"]?.stringValue.map { String($0.prefix(200)) }
        let store = self.store
        let saved = await MainActor.run { store().update(id, title: title, text: text) }
        if !saved { throw OfficialStatusCapabilityError.unknownItem }
        return .object(["ok": .bool(true)])
    }

    private func delete(_ arguments: JSONValue) async throws -> JSONValue {
        let id = try Self.pageID(arguments)
        let store = self.store
        let removed = await MainActor.run { () -> Bool in
            let instance = store()
            instance.load()
            guard instance.page(id) != nil else { return false }
            instance.remove(id)
            return true
        }
        if !removed { throw OfficialStatusCapabilityError.unknownItem }
        forgetEditor(for: id)
        return .object(["ok": .bool(true)])
    }

    private func open(_ arguments: JSONValue) async throws -> JSONValue {
        let id = try Self.optionalPageID(arguments)
        let openWindow = self.openWindow
        await MainActor.run { openWindow(id) }
        return .object(["ok": .bool(true)])
    }

    private func editor(_ arguments: JSONValue) async throws -> JSONValue {
        let id = try Self.pageID(arguments)
        let store = self.store
        guard let page = await MainActor.run(body: { () -> ScratchpadPage? in
            let instance = store()
            instance.load()
            return instance.page(id)
        }) else { throw OfficialStatusCapabilityError.unknownItem }
        let text = String(page.text.prefix(Self.maximumTextCharacters))
        let handle: String = await MainActor.run {
            let known = lock.withLock { editorHandles[id] }
            if let known, content.setText(text, for: known) { return known }
            let created = content.register(.text(text), owner: .capability(Self.name))
            lock.withLock {
                editorHandles[id] = created
                handleOwners[created] = id
            }
            return created
        }
        return .object(["handle": .string(handle), "id": .string(id.uuidString)])
    }

    private func commit(_ arguments: JSONValue) async throws -> JSONValue {
        let id = try Self.pageID(arguments)
        guard let handle = arguments["handle"]?.stringValue,
              lock.withLock({ handleOwners[handle] }) == id else {
            throw OfficialStatusCapabilityError.invalidArguments("handle does not belong to this note")
        }
        let store = self.store
        let content = self.content
        let saved = await MainActor.run { () -> Bool in
            guard let text = content.text(for: handle) else { return false }
            return store().update(id, text: String(text.prefix(Self.maximumTextCharacters)))
        }
        return .object(["ok": .bool(saved)])
    }

    // MARK: Helpers

    private func forgetEditor(for id: UUID) {
        lock.withLock {
            if let handle = editorHandles.removeValue(forKey: id) { handleOwners[handle] = nil }
        }
    }

    private func emitChanged() {
        let store = self.store
        Task { @MainActor [relay] in
            relay.emit(Self.name, "changed", .object(["count": .number(Double(store().pages.count))]))
        }
    }

    /// Pages by last edit, newest first; pages never edited keep their stored order after the edited ones.
    static func newestFirst(_ pages: [ScratchpadPage]) -> [ScratchpadPage] {
        let indexed = pages.enumerated().map { (index: $0.offset, page: $0.element) }
        return indexed.sorted { lhs, rhs in
            switch (lhs.page.updatedAt, rhs.page.updatedAt) {
            case let (left?, right?): return left == right ? lhs.index > rhs.index : left > right
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return lhs.index < rhs.index
            }
        }.map(\.page)
    }

    /// The first two non-empty lines, each trimmed, joined with a line break, cut at 160 characters.
    static func preview(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(2)
        let joined = lines.joined(separator: "\n")
        return joined.count > maximumPreviewCharacters ? String(joined.prefix(maximumPreviewCharacters)) : joined
    }

    private static func pageID(_ arguments: JSONValue) throws -> UUID {
        guard let id = try optionalPageID(arguments) else {
            throw OfficialStatusCapabilityError.invalidArguments("id must be a note id")
        }
        return id
    }

    private static func optionalPageID(_ arguments: JSONValue) throws -> UUID? {
        guard let raw = arguments["id"], raw != .null else { return nil }
        guard let text = raw.stringValue, let id = UUID(uuidString: text) else {
            throw OfficialStatusCapabilityError.invalidArguments("id must be a note id")
        }
        return id
    }
}
