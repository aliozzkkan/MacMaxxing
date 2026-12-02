import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// One clipboard history entry as the capability sees it. `isConcealed` is a defensive flag: the
/// store never records concealed content, but an entry flagged by any source is never listed.
struct ClipboardHistoryEntry: Equatable, Sendable {
    let id: String
    /// `text`, `file`, `image` or `link`.
    let kind: String
    let title: String
    let detail: String?
    let copiedAt: Date
    let pinned: Bool
    var isConcealed = false
    /// Short user labels (≤ 24 characters, ≤ 5), see `ClipboardTagPolicy`.
    var tags: [String] = []
}

/// Capture settings that outlive any widget (plan decision 8).
struct ClipboardCaptureConfig: Equatable, Sendable {
    var captureText = true
    var captureFiles = true
    var captureImages = true
    var ignoreConcealed = true
    /// 0 (keep), 1, 24 or 168.
    var retentionHours = 0
    /// 0 (never), 1, 5 or 15.
    var autoClearMinutes = 0
    var ignoredApps: [String] = []
    /// How many entries the history keeps.
    var capacity = 20

    static let retentionChoices: Set<Int> = [0, 1, 24, 168]
    static let autoClearChoices: Set<Int> = [0, 1, 5, 15]

    var json: JSONValue {
        .object([
            "captureText": .bool(captureText),
            "captureFiles": .bool(captureFiles),
            "captureImages": .bool(captureImages),
            "ignoreConcealed": .bool(ignoreConcealed),
            "retentionHours": .number(Double(retentionHours)),
            "autoClearMinutes": .number(Double(autoClearMinutes)),
            "ignoredApps": .array(ignoredApps.map(JSONValue.string)),
            "capacity": .number(Double(capacity))
        ])
    }

    /// Reads a stored or incoming config over `self`; unknown or invalid values are rejected.
    func applying(_ value: JSONValue) throws -> ClipboardCaptureConfig {
        guard case .object(let fields) = value else { throw ClipboardHistoryCapabilityError.invalidArguments("configure needs an object") }
        var result = self
        func bool(_ key: String, _ target: inout Bool) throws {
            guard let field = fields[key], field != .null else { return }
            guard case .bool(let flag) = field else { throw ClipboardHistoryCapabilityError.invalidArguments("\(key) must be a boolean") }
            target = flag
        }
        func choice(_ key: String, allowed: Set<Int>, _ target: inout Int) throws {
            guard let field = fields[key], field != .null else { return }
            guard let number = field.doubleValue, number.rounded() == number, allowed.contains(Int(number)) else {
                throw ClipboardHistoryCapabilityError.invalidArguments("\(key) must be one of \(allowed.sorted())")
            }
            target = Int(number)
        }
        try bool("captureText", &result.captureText)
        try bool("captureFiles", &result.captureFiles)
        try bool("captureImages", &result.captureImages)
        try bool("ignoreConcealed", &result.ignoreConcealed)
        try choice("retentionHours", allowed: Self.retentionChoices, &result.retentionHours)
        try choice("autoClearMinutes", allowed: Self.autoClearChoices, &result.autoClearMinutes)
        if let field = fields["ignoredApps"], field != .null {
            guard case .array(let items) = field else { throw ClipboardHistoryCapabilityError.invalidArguments("ignoredApps must be an array") }
            let ids = items.compactMap(\.stringValue)
            guard ids.count == items.count, ids.count <= 100, ids.allSatisfy({ !$0.isEmpty && $0.count <= 200 }) else {
                throw ClipboardHistoryCapabilityError.invalidArguments("ignoredApps must hold at most 100 bundle ids")
            }
            result.ignoredApps = Array(Set(ids)).sorted()
        }
        if let field = fields["capacity"], field != .null {
            guard let number = field.doubleValue, number.rounded() == number, (1...100).contains(Int(number)) else {
                throw ClipboardHistoryCapabilityError.invalidArguments("capacity must be 1...100")
            }
            result.capacity = Int(number)
        }
        return result
    }
}

/// The clipboard history service the capability wraps (the live one is `LiveClipboardHistoryService`).
@MainActor
protocol ClipboardHistoryServing: AnyObject {
    func entries() -> [ClipboardHistoryEntry]
    func imageData(id: String) -> Data?
    /// The text of a text entry (for cleaning a link).
    func text(id: String) -> String?
    /// Reads the system pasteboard; true when the history changed.
    func poll() -> Bool
    func copy(id: String) -> Bool
    func copyLatest() -> Bool
    func copyText(_ text: String) -> Bool
    func paste(id: String) -> Bool
    func togglePin(id: String)
    /// Replaces the labels of one entry (normalized by the store).
    func setTags(_ tags: [String], id: String)
    func clear()
    func configure(_ config: ClipboardCaptureConfig)
}

extension ClipboardHistoryServing {
    func setTags(_ tags: [String], id: String) {}
}

enum ClipboardHistoryCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message): return message
        }
    }
}

/// `clipboard.history` — the clipboard history for packages (and, as a host feature, the
/// command palette).
///
/// Capture keeps running while the capability has a consumer, so the command palette holds it
/// as host feature `"commandPalette"` and removing the last widget does not stop it. It draws
/// nothing; images are content handles, never bytes, so state stays small.
///
/// Methods:
/// - `list({query?, limit?})` → `{items: [{id, kind: "text"|"file"|"image"|"link", title, detail?,
///   copiedAt, pinned, tags: [String], image?: handle}]}` — titles are cut at 200 characters, at most
///   100 items, concealed entries never appear; `query` also matches the tags.
/// - `copy({id})`, `copyCleanLink({id})`, `copyLatest()`, `paste({id})`, `togglePin({id})` → `bool`.
/// - `setTags({id, tags: [String]})` → `{tags}` the stored labels (≤ 24 characters each, ≤ 5, unique
///   ignoring case; an empty list removes them).
/// - `clear()` → `null` (only while a user action is handled).
/// - `configure({captureText?, captureFiles?, captureImages?, ignoreConcealed?, retentionHours?: 0|1|24|168,
///   autoClearMinutes?: 0|1|5|15, ignoredApps?: [bundleID]})` → the stored config.
/// Event `changed` `{count}` when the history changes.
@MainActor
final class ClipboardHistoryCapability: WidgetCapability {
    nonisolated static let name = "clipboard.history"
    nonisolated static let version = 1
    nonisolated static let permission: WidgetPackageCapability? = .clipboard
    nonisolated static let userActionMethods: Set<String> = ["clear", "paste", "copy", "copyLatest", "copyCleanLink", "togglePin", "setTags", "configure"]
    nonisolated static let maximumTitleLength = 200
    nonisolated static let maximumItems = 100
    nonisolated static let configName = "clipboard.history"

    private final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var sink: (any WidgetCapabilityEventSink)?
        func set(_ value: any WidgetCapabilityEventSink) { lock.withLock { sink = value } }
        func emit(_ payload: JSONValue) {
            let current = lock.withLock { sink }
            current?.emit(ClipboardHistoryCapability.name, event: "changed", payload: payload)
        }
    }

    private let service: any ClipboardHistoryServing
    private let content: WidgetContentStore
    private let configStore: CapabilityConfigStore
    private let pollInterval: Duration
    private let ticker: SharedPasteboardTicker?
    private var tickerSubscription: SharedPasteboardTicker.Subscription?
    private let events = EventBox()
    private var config = ClipboardCaptureConfig()
    private var pollTask: Task<Void, Never>?
    private var imageHandles: [String: String] = [:]
    /// Called on the main actor after the history changed (the host re-renders).
    var onChange: (@MainActor () -> Void)?

    init(
        service: any ClipboardHistoryServing,
        content: WidgetContentStore,
        configStore: CapabilityConfigStore,
        pollInterval: Duration = .seconds(1),
        ticker: SharedPasteboardTicker? = nil
    ) {
        self.service = service
        self.content = content
        self.configStore = configStore
        self.pollInterval = pollInterval
        self.ticker = ticker
    }

    var isPolling: Bool { pollTask != nil || tickerSubscription != nil }
    var currentConfig: ClipboardCaptureConfig { config }

    nonisolated func attach(events sink: any WidgetCapabilityEventSink) {
        events.set(sink)
    }

    func start() async {
        guard pollTask == nil, tickerSubscription == nil else { return }
        loadStoredConfig()
        service.configure(config)
        if let ticker {
            tickerSubscription = ticker.subscribe { [weak self] in
                guard let self else { return }
                if self.service.poll() { self.historyChanged() }
            }
            return
        }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleepWhileActive(for: self?.pollInterval ?? .seconds(1), tolerance: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                if self.service.poll() { self.historyChanged() }
            }
        }
    }

    func stop() async {
        pollTask?.cancel()
        pollTask = nil
        tickerSubscription?.cancel()
        tickerSubscription = nil
    }

    /// Host-side typed accessor for the native detail view. It is not a bridge method, so a package
    /// script never reaches it; concealed entries are never listed.
    func latestEntries() -> [ClipboardHistoryEntry] {
        Array(service.entries().filter { !$0.isConcealed }.prefix(Self.maximumItems))
    }

    /// The host (or the store's asynchronous captures) reports a change.
    func historyChanged() {
        onChange?()
        events.emit(.object(["count": .number(Double(service.entries().count))]))
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "list":
            return list(arguments)
        case "copy":
            return .bool(service.copy(id: try Self.id(arguments)))
        case "copyCleanLink":
            let id = try Self.id(arguments)
            guard let text = service.text(id: id) else { return .bool(false) }
            return .bool(service.copyText(TrackingLinkCleaner.clean(text) ?? text))
        case "copyLatest":
            return .bool(service.copyLatest())
        case "paste":
            return .bool(service.paste(id: try Self.id(arguments)))
        case "togglePin":
            service.togglePin(id: try Self.id(arguments))
            historyChanged()
            return .bool(true)
        case "setTags":
            let id = try Self.id(arguments)
            guard case .array(let values)? = arguments["tags"] else {
                throw ClipboardHistoryCapabilityError.invalidArguments("setTags needs {id, tags: [String]}")
            }
            let tags = values.compactMap(\.stringValue)
            guard tags.count == values.count, tags.count <= 50 else {
                throw ClipboardHistoryCapabilityError.invalidArguments("tags must be an array of at most 50 strings")
            }
            service.setTags(ClipboardTagPolicy.normalize(tags), id: id)
            historyChanged()
            let stored = service.entries().first { $0.id == id }?.tags ?? []
            return .object(["tags": .array(stored.map(JSONValue.string))])
        case "clear":
            service.clear()
            content.revoke(owner: .capability(Self.name))
            imageHandles.removeAll()
            historyChanged()
            return .null
        case "configure":
            let updated = try config.applying(arguments)
            config = updated
            configStore.setConfig(updated.json, for: Self.configName)
            service.configure(updated)
            return updated.json
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Listing

    private func list(_ arguments: JSONValue) -> JSONValue {
        let limit = Int(min(max(arguments["limit"]?.doubleValue ?? 20, 1), Double(Self.maximumItems)))
        let query = arguments["query"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let visible = service.entries().filter { entry in
            guard !entry.isConcealed else { return false }
            guard !query.isEmpty else { return true }
            return entry.title.lowercased().contains(query) || (entry.detail?.lowercased().contains(query) ?? false)
                || entry.tags.contains { $0.lowercased().contains(query) }
        }
        let items = visible.prefix(limit).map { entry -> JSONValue in
            var item: [String: JSONValue] = [
                "id": .string(entry.id),
                "kind": .string(entry.kind),
                "title": .string(String(entry.title.prefix(Self.maximumTitleLength))),
                "copiedAt": .number(entry.copiedAt.timeIntervalSince1970),
                "pinned": .bool(entry.pinned),
                "tags": .array(entry.tags.map(JSONValue.string))
            ]
            if let detail = entry.detail, !detail.isEmpty { item["detail"] = .string(String(detail.prefix(Self.maximumTitleLength))) }
            if entry.kind == "image", let handle = imageHandle(for: entry.id) { item["image"] = .string(handle) }
            return .object(item)
        }
        return .object(["items": .array(Array(items))])
    }

    /// One handle per image entry, reused across listings; the cache is reset when it grows past a
    /// full history so an old handle never outlives the content store's budget silently.
    private func imageHandle(for id: String) -> String? {
        // The store shares one image budget with every capability and may have evicted the handle.
        if let handle = imageHandles[id], content.image(for: handle) != nil { return handle }
        guard let data = service.imageData(id: id), let full = NSImage(data: data) else { return nil }
        let image = WidgetContentStore.downscaled(full, maxSide: 256)
        if imageHandles.count >= Self.maximumItems {
            content.revoke(owner: .capability(Self.name))
            imageHandles.removeAll()
        }
        let handle = content.register(.image(image), owner: .capability(Self.name))
        imageHandles[id] = handle
        return handle
    }

    private func loadStoredConfig() {
        guard let stored = configStore.config(for: Self.configName),
              let loaded = try? ClipboardCaptureConfig().applying(stored) else { return }
        config = loaded
    }

    private static func id(_ arguments: JSONValue) throws -> String {
        guard let id = arguments["id"]?.stringValue, !id.isEmpty else {
            throw ClipboardHistoryCapabilityError.invalidArguments("this method needs {id: String}")
        }
        return id
    }
}

// MARK: - Live service

/// The real history: `ClipboardHistoryStore` plus the host's copy and paste behavior.
@MainActor
final class LiveClipboardHistoryService: ClipboardHistoryServing {
    private let store: ClipboardHistoryStore
    private let isActive: () -> Bool
    private let copyItem: (String) -> Bool
    private let copyLatestItem: () -> Void

    init(
        store: ClipboardHistoryStore,
        isActive: @escaping () -> Bool = { true },
        copyItem: @escaping (String) -> Bool,
        copyLatestItem: @escaping () -> Void
    ) {
        self.store = store
        self.isActive = isActive
        self.copyItem = copyItem
        self.copyLatestItem = copyLatestItem
    }

    func entries() -> [ClipboardHistoryEntry] {
        store.snapshot().items.map { item in
            ClipboardHistoryEntry(
                id: item.id,
                kind: Self.kind(of: item),
                title: item.title,
                detail: item.detail,
                copiedAt: item.copiedAt,
                pinned: store.isPinned(id: item.id),
                tags: store.tags(for: item.id)
            )
        }
    }

    private static func kind(of item: ClipboardHistoryItem) -> String {
        switch item.kind {
        case .file: return "file"
        case .image: return "image"
        case .text:
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let isLink = (title.hasPrefix("http://") || title.hasPrefix("https://")) && !title.contains(where: \.isWhitespace)
            return isLink ? "link" : "text"
        }
    }

    func imageData(id: String) -> Data? { store.imageData(id: id) }
    func text(id: String) -> String? { store.plainText(id: id) }
    func poll() -> Bool { isActive() && store.poll() }
    func copy(id: String) -> Bool { copyItem(id) }

    func copyLatest() -> Bool {
        guard !store.snapshot().items.isEmpty else { return false }
        copyLatestItem()
        return true
    }

    func copyText(_ text: String) -> Bool {
        store.suspendCapture(for: 1)
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    func paste(id: String) -> Bool {
        guard copyItem(id) else { return false }
        store.suspendCapture(for: 2)
        PlainTextPasteService.paste(into: NSWorkspace.shared.frontmostApplication)
        return true
    }

    func togglePin(id: String) { store.togglePin(id: id) }
    func setTags(_ tags: [String], id: String) { store.setTags(tags, for: id) }
    func clear() { store.clear() }

    func configure(_ config: ClipboardCaptureConfig) {
        var preferences = ClipboardHistoryStore.defaultPreferences
        preferences.maximumRows = config.capacity
        preferences.booleanOptions["captureText"] = config.captureText
        preferences.booleanOptions["captureFiles"] = config.captureFiles
        preferences.booleanOptions["captureImages"] = config.captureImages
        preferences.booleanOptions["ignoreConcealed"] = config.ignoreConcealed
        preferences.integerOptions[ProductivityPreferences.clipboardRetention] = config.retentionHours
        preferences.integerOptions[ProductivityPreferences.clipboardAutoClearMinutes] = config.autoClearMinutes
        preferences.textOptions[ProductivityPreferences.ignoredClipboardApps] = config.ignoredApps.joined(separator: ",")
        store.updatePreferences(preferences)
    }
}
