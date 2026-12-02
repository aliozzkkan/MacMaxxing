import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// One screenshot the capability can list. `url` never leaves the host: packages get handles.
struct ScreenshotEntry: Equatable, Sendable {
    let url: URL
    let name: String
    let modifiedAt: Date
}

enum ScreenshotScanStatusValue: String, Sendable {
    case ok, needsAccess, empty, failed
}

struct ScreenshotListing: Equatable, Sendable {
    var entries: [ScreenshotEntry]
    var status: ScreenshotScanStatusValue
}

/// What the capability needs from the screenshot machinery (the live one is
/// `LiveScreenshotHistoryService`).
@MainActor
protocol ScreenshotHistoryServing: AnyObject {
    /// True while the floating shelf is enabled (it keeps its own scan running).
    var shelfEnabled: Bool { get }
    func listing() -> ScreenshotListing
    /// Scans the screenshot folder and merges the result.
    func refresh() async
    func thumbnail(for url: URL) async -> NSImage?
    func preview(_ url: URL)
    func reveal(_ url: URL)
    func trash(_ url: URL) async -> Bool
    func readText(_ url: URL) async throws -> (text: String, codes: [String])
    func requestFolderAccess() async -> Bool
    func openShelfSettings()
    /// The scan status with its folder and reason, for the native detail.
    func scanStatus() -> ScreenshotScanStatus
}

extension ScreenshotHistoryServing {
    func scanStatus() -> ScreenshotScanStatus {
        switch listing().status {
        case .ok, .empty: return .ready
        case .needsAccess: return .unavailable(directoryPath: "", reason: .permissionDenied)
        case .failed: return .unavailable(directoryPath: "", reason: .readFailed)
        }
    }
}

/// One screenshot as the native detail lists it: an opaque id for the capability's methods plus
/// the host-side file (the detail shows the path and a thumbnail, as the old built-in did).
struct ScreenshotDetailItem: Equatable {
    let id: String
    let name: String
    let path: String
    let modifiedAt: Date
}

struct ScreenshotDetailListing: Equatable {
    var items: [ScreenshotDetailItem]
    var scanStatus: ScreenshotScanStatus
}

enum ScreenshotsHistoryCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)
    case unknownItem

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message): return message
        case .unknownItem: return "The screenshot is not in the list any more"
        }
    }
}

/// `screenshots.history` — recent screenshots for packages.
///
/// Packages never see a path: items carry an opaque `id`, a `thumbnail` handle and a `file`
/// handle (what a `dragSource` needs). The floating shelf window and the system thumbnail
/// replacement stay app settings; while they are enabled the host holds this capability as host
/// feature `"screenshotShelf"`, so it keeps running without any widget.
///
/// Methods:
/// - `list({limit?})` → `{items: [{id, name, modifiedAt, thumbnail: handle|"", file: handle}],
///   scanStatus: "ok"|"needsAccess"|"empty"|"failed", shelfEnabled}`. Thumbnails load in the
///   background; the `changed` event fires when new ones are ready.
/// - `preview({id})`, `reveal({id})` → `bool`; `trash({id})` → `bool` (user action only).
/// - `readText({id})` → `{text, qr?}` (on-device recognition, text cut at 4000 characters).
/// - `requestFolderAccess()` → `bool`, `openShelfSettings()` → `null`.
@MainActor
final class ScreenshotsHistoryCapability: WidgetCapability {
    nonisolated static let name = "screenshots.history"
    nonisolated static let version = 1
    nonisolated static let permission: WidgetPackageCapability? = .fileRead
    nonisolated static let runsOnlyWhileDashboardVisible = true
    /// `readText` runs OCR over the user's screenshots; `preview`, `reveal` and `openShelfSettings` open windows;
    /// `requestFolderAccess` shows a system prompt. `list` stays available to refresh timers.
    nonisolated static let userActionMethods: Set<String> = [
        "trash", "readText", "preview", "reveal", "requestFolderAccess", "openShelfSettings"
    ]
    nonisolated static let maximumItems = 20
    nonisolated static let maximumTextLength = 4_000

    private final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var sink: (any WidgetCapabilityEventSink)?
        func set(_ value: any WidgetCapabilityEventSink) { lock.withLock { sink = value } }
        func emit(_ payload: JSONValue) {
            let current = lock.withLock { sink }
            current?.emit(ScreenshotsHistoryCapability.name, event: "changed", payload: payload)
        }
    }

    private let service: any ScreenshotHistoryServing
    private let content: WidgetContentStore
    private let scanInterval: Duration
    private let watcher: ScreenshotFolderWatcher?
    private var watchLease: ScreenshotFolderWatcher.Lease?
    private let events = EventBox()
    private var scanTask: Task<Void, Never>?
    private var tokens: [String: String] = [:]      // path → opaque id
    private var entriesByToken: [String: ScreenshotEntry] = [:]
    private var thumbnailHandles: [String: String] = [:]  // path → handle
    private var fileHandles: [String: String] = [:]
    private var loadingThumbnails: Set<String> = []
    private var lastSignature = ""

    /// `watcher` verilirse klasör olay güdümlü izlenir (yedek yoklama izleyicinin süresiyle);
    /// verilmezse `scanInterval` ile yoklanır.
    init(
        service: any ScreenshotHistoryServing,
        content: WidgetContentStore,
        scanInterval: Duration = .seconds(2),
        watcher: ScreenshotFolderWatcher? = nil
    ) {
        self.service = service
        self.content = content
        self.scanInterval = scanInterval
        self.watcher = watcher
    }

    var isScanning: Bool { scanTask != nil }

    nonisolated func attach(events sink: any WidgetCapabilityEventSink) {
        events.set(sink)
    }

    func start() async {
        guard scanTask == nil else { return }
        watchLease = watcher?.retain()
        scanTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.service.refresh()
                self.publishIfChanged()
                if let watcher = self.watcher {
                    try? await watcher.sleepUntilChange()
                } else {
                    try? await Task.sleepWhileActive(for: self.scanInterval)
                }
            }
        }
    }

    func stop() async {
        scanTask?.cancel()
        scanTask = nil
        watchLease?.end()
        watchLease = nil
    }

    /// Host-side typed accessor for the native detail view. It is not a bridge method, so a
    /// package script never sees a path.
    func detailListing() -> ScreenshotDetailListing {
        let listing = service.listing()
        let items = listing.entries.prefix(Self.maximumItems).map { entry in
            ScreenshotDetailItem(id: token(for: entry), name: entry.name, path: entry.url.path, modifiedAt: entry.modifiedAt)
        }
        return ScreenshotDetailListing(items: Array(items), scanStatus: service.scanStatus())
    }

    /// Rescans the screenshot folder now (the detail's "Yeniden dene").
    func refreshNow() async {
        await service.refresh()
        publishIfChanged(force: true)
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "list":
            return list(arguments)
        case "preview":
            service.preview(try entry(arguments).url)
            return .bool(true)
        case "reveal":
            service.reveal(try entry(arguments).url)
            return .bool(true)
        case "trash":
            let target = try entry(arguments)
            let trashed = await service.trash(target.url)
            if trashed { forget(target.url.path) }
            publishIfChanged(force: trashed)
            return .bool(trashed)
        case "readText":
            let reading = try await service.readText(try entry(arguments).url)
            var result: [String: JSONValue] = ["text": .string(String(reading.text.prefix(Self.maximumTextLength)))]
            if let code = reading.codes.first { result["qr"] = .string(String(code.prefix(Self.maximumTextLength))) }
            return .object(result)
        case "requestFolderAccess":
            let granted = await service.requestFolderAccess()
            if granted { await service.refresh() }
            publishIfChanged(force: granted)
            return .bool(granted)
        case "openShelfSettings":
            service.openShelfSettings()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Listing

    private func list(_ arguments: JSONValue) -> JSONValue {
        let limit = Int(min(max(arguments["limit"]?.doubleValue ?? 6, 1), Double(Self.maximumItems)))
        let listing = service.listing()
        let shown = Array(listing.entries.prefix(limit))
        pruneCaches(keeping: Set(listing.entries.map(\.url.path)))
        let items = shown.map { entry -> JSONValue in
            .object([
                "id": .string(token(for: entry)),
                "name": .string(entry.name),
                "modifiedAt": .number(entry.modifiedAt.timeIntervalSince1970),
                "thumbnail": .string(thumbnailHandle(for: entry)),
                "file": .string(fileHandle(for: entry))
            ])
        }
        return .object([
            "items": .array(items),
            "scanStatus": .string(listing.status.rawValue),
            "shelfEnabled": .bool(service.shelfEnabled)
        ])
    }

    private func token(for entry: ScreenshotEntry) -> String {
        let path = entry.url.path
        let value = tokens[path] ?? "s_" + UUID().uuidString
        tokens[path] = value
        entriesByToken[value] = entry
        return value
    }

    private func entry(_ arguments: JSONValue) throws -> ScreenshotEntry {
        guard let id = arguments["id"]?.stringValue, !id.isEmpty else {
            throw ScreenshotsHistoryCapabilityError.invalidArguments("this method needs {id: String}")
        }
        guard let entry = entriesByToken[id] else { throw ScreenshotsHistoryCapabilityError.unknownItem }
        return entry
    }

    private func fileHandle(for entry: ScreenshotEntry) -> String {
        let path = entry.url.path
        if let handle = fileHandles[path] { return handle }
        let handle = content.register(.file(entry.url), owner: .capability(Self.name))
        fileHandles[path] = handle
        return handle
    }

    /// The thumbnail handle when it is ready; otherwise "" and a background load that fires
    /// `changed` when it finishes (a package call may not wait for image decoding).
    private func thumbnailHandle(for entry: ScreenshotEntry) -> String {
        let path = entry.url.path
        // The store shares one image budget with every capability and may have evicted the handle.
        if let handle = thumbnailHandles[path] {
            if content.image(for: handle) != nil { return handle }
            thumbnailHandles[path] = nil
        }
        guard loadingThumbnails.insert(path).inserted else { return "" }
        let url = entry.url
        Task { @MainActor [weak self] in
            let image = await self?.service.thumbnail(for: url)
            guard let self else { return }
            self.loadingThumbnails.remove(path)
            guard let image, self.entriesByToken.values.contains(where: { $0.url.path == path }) else { return }
            self.thumbnailHandles[path] = self.content.register(.image(image), owner: .capability(Self.name))
            self.events.emit(.object(["thumbnails": .number(Double(self.thumbnailHandles.count))]))
        }
        return ""
    }

    private func forget(_ path: String) {
        if let token = tokens.removeValue(forKey: path) { entriesByToken[token] = nil }
        thumbnailHandles[path] = nil
        fileHandles[path] = nil
    }

    /// Drops cache entries of files that left the list so the maps stay as small as the history.
    private func pruneCaches(keeping paths: Set<String>) {
        for path in Array(tokens.keys) where !paths.contains(path) { forget(path) }
        for path in Array(thumbnailHandles.keys) where !paths.contains(path) { thumbnailHandles[path] = nil }
        for path in Array(fileHandles.keys) where !paths.contains(path) { fileHandles[path] = nil }
    }

    private func publishIfChanged(force: Bool = false) {
        let listing = service.listing()
        let signature = listing.status.rawValue + "|" + listing.entries.map { "\($0.url.path)@\($0.modifiedAt.timeIntervalSince1970)" }.joined(separator: ",")
        guard force || signature != lastSignature else { return }
        lastSignature = signature
        events.emit(.object(["count": .number(Double(listing.entries.count)), "scanStatus": .string(listing.status.rawValue)]))
    }
}

// MARK: - Live service

/// The real screenshot machinery: the host's merged history, the shelf controller and the
/// on-device reader. The host passes closures so this file never reaches into the app delegate.
@MainActor
final class LiveScreenshotHistoryService: ScreenshotHistoryServing {
    struct Hooks {
        var snapshot: @MainActor () -> ScreenshotHistorySnapshot
        var shelfEnabled: @MainActor () -> Bool
        var refresh: @MainActor () async -> Void
        var preview: @MainActor (String) -> Void
        var trash: @MainActor (String) async -> Bool
        var openShelfSettings: @MainActor () -> Void
    }

    private let hooks: Hooks

    init(hooks: Hooks) {
        self.hooks = hooks
    }

    var shelfEnabled: Bool { hooks.shelfEnabled() }

    func listing() -> ScreenshotListing {
        let snapshot = hooks.snapshot()
        let entries = snapshot.items.map { ScreenshotEntry(url: URL(fileURLWithPath: $0.path), name: $0.name, modifiedAt: $0.modifiedAt) }
        let status: ScreenshotScanStatusValue
        switch snapshot.scanStatus {
        case .loading, .ready: status = entries.isEmpty ? .empty : .ok
        case .unavailable(_, let reason):
            status = reason == .permissionDenied ? .needsAccess : .failed
        }
        return ScreenshotListing(entries: entries, status: status)
    }

    func refresh() async {
        // The shelf's poller already keeps the history current while it is enabled.
        guard !hooks.shelfEnabled() else { return }
        await hooks.refresh()
    }

    /// Only the bounded decoder: it applies the folder access and the byte and pixel limits.
    func thumbnail(for url: URL) async -> NSImage? {
        guard let loaded = try? await ScreenshotImageLoader.shared.load(url, thumbnail: true) else { return nil }
        return NSImage(cgImage: loaded.image, size: NSSize(width: loaded.image.width, height: loaded.image.height))
    }

    func preview(_ url: URL) { hooks.preview(url.path) }
    func reveal(_ url: URL) { ScreenshotHistoryActionService.reveal(path: url.path) }
    func trash(_ url: URL) async -> Bool { await hooks.trash(url.path) }

    func readText(_ url: URL) async throws -> (text: String, codes: [String]) {
        let reading = try await Task.detached(priority: .userInitiated) { try ScreenReadingService.recognize(url: url) }.value
        return (reading.text, reading.codes)
    }

    func requestFolderAccess() async -> Bool {
        (try? ScreenshotFolderAccess.requestAccess(to: ScreenshotHistoryReader.screenshotDirectory())) ?? false
    }

    func openShelfSettings() { hooks.openShelfSettings() }
    func scanStatus() -> ScreenshotScanStatus { hooks.snapshot().scanStatus }
}
