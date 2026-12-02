import AppKit
import CryptoKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import UniformTypeIdentifiers

enum AppsPortableCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message): return message
        }
    }
}

/// One create or update as the capability tracks it. Paths stay host-side.
struct PortableJob: Equatable, Identifiable {
    enum Kind: String { case create, update }
    enum State: String { case running, done, failed }

    let id: String
    let title: String
    let kind: Kind
    var state: State = .running
    var step: String = ""
    var error: String = ""

    var json: JSONValue {
        .object([
            "id": .string(id), "title": .string(title), "kind": .string(kind.rawValue),
            "state": .string(state.rawValue), "step": .string(step), "error": .string(error)
        ])
    }
}

/// `apps.portable` — installs any macOS app (`.app`, `.dmg`, `.zip`, `.pkg`) into one self-contained
/// folder that keeps the app's user data with it and leaves the Mac it runs on as it found it.
///
/// Packages never see a path: dropped handles are resolved here (they must belong to the calling
/// instance) and folders are addressed by a stable id derived from their path.
///
/// Methods:
/// - `list()` → `{apps: [{id, name, version, location, state: "ready"|"running"|"missing",
///   warning: ""|"systemExtension"|"helperTool"}], jobs: [{id, title, kind: "create"|"update",
///   state: "running"|"done"|"failed", step: "reading"|"copying"|"verifying"|"", error: ""|"unsupported"|
///   "sandboxed"|"noApp"|"readOnly"|"damaged"|"differentApp"|"running"|"failed"}]}`. `location` is the
///   name of the folder (or disk) that holds the portable folder. Portable folders on mounted volumes
///   (`/Volumes/*`, depth <= 2) are listed on their own.
/// - `create({items: [{kind: "file", handle}]})` and `choose()` → `{jobIds}`; ask for the destination
///   folder, then build in the background (user actions). `choose` also asks for the source.
/// - `launch({id})` → bool, `reveal({id})` → bool, `update({id})` → `{jobIds}` (asks for the new
///   version; `Data/` stays), `remove({id})` → bool (asks, then moves the folder to the Trash),
///   `forget({id})` → bool, `addExisting()` → bool, `dismissJobs()` → null. All user actions.
/// - Event `changed` `{running, count}` whenever a job or the registry changes.
@MainActor
final class AppsPortableCapability: WidgetCapability {
    nonisolated static let name = "apps.portable"
    nonisolated static let version = 1
    nonisolated static let permission: WidgetPackageCapability? = .shellCommand
    nonisolated static let userActionMethods: Set<String> = [
        "create", "choose", "launch", "reveal", "update", "remove", "forget", "addExisting", "dismissJobs"
    ]
    nonisolated static let maximumSourcesPerCall = 10
    nonisolated static let maximumKeptJobs = 20

    // @unchecked Sendable: sink yalnızca kendi NSLock'u altında okunup yazılıyor.
    private final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var sink: (any WidgetCapabilityEventSink)?
        func set(_ value: any WidgetCapabilityEventSink) { lock.withLock { sink = value } }
        func emit(_ payload: JSONValue) {
            let current = lock.withLock { sink }
            current?.emit(AppsPortableCapability.name, event: "changed", payload: payload)
        }
    }

    private struct Registry: Codable {
        var folders: [String] = []
        var forgotten: [String] = []
    }

    private let content: WidgetContentStore
    private let builder: PortableAppBuilder
    private let registryURL: URL
    private let volumeRoots: @MainActor () -> [URL]
    private let sourceChooser: @MainActor () -> [URL]
    private let destinationChooser: @MainActor () -> URL?
    private let existingChooser: @MainActor () -> URL?
    private let launcher: @MainActor (URL) async -> Bool
    private let revealer: @MainActor ([URL]) -> Void
    private let confirmRemoval: @MainActor (String) -> Bool
    private let recycler: @MainActor (URL) async -> Bool
    private let events = EventBox()
    private var registry = Registry()
    private var jobList: [PortableJob] = []
    private var iconHandles: [String: String] = [:]
    private var tasks: [String: Task<Void, Never>] = [:]
    private var queueTail: Task<Void, Never>?

    init(
        content: WidgetContentStore,
        builder: PortableAppBuilder = PortableAppBuilder(),
        registryURL: URL = AppsPortableCapability.defaultRegistryURL,
        volumeRoots: @escaping @MainActor () -> [URL] = AppsPortableCapability.mountedVolumes,
        sourceChooser: @escaping @MainActor () -> [URL] = AppsPortableCapability.chooseSources,
        destinationChooser: @escaping @MainActor () -> URL? = AppsPortableCapability.chooseDestination,
        existingChooser: @escaping @MainActor () -> URL? = AppsPortableCapability.chooseExistingFolder,
        launcher: @escaping @MainActor (URL) async -> Bool = AppsPortableCapability.openLauncher,
        revealer: @escaping @MainActor ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
        confirmRemoval: @escaping @MainActor (String) -> Bool = AppsPortableCapability.askToRemove,
        recycler: @escaping @MainActor (URL) async -> Bool = AppsPortableCapability.moveToTrash
    ) {
        self.content = content
        self.builder = builder
        self.registryURL = registryURL
        self.volumeRoots = volumeRoots
        self.sourceChooser = sourceChooser
        self.destinationChooser = destinationChooser
        self.existingChooser = existingChooser
        self.launcher = launcher
        self.revealer = revealer
        self.confirmRemoval = confirmRemoval
        self.recycler = recycler
        if let data = try? Data(contentsOf: registryURL), let loaded = try? JSONDecoder().decode(Registry.self, from: data) {
            registry = loaded
        }
    }

    nonisolated func attach(events sink: any WidgetCapabilityEventSink) { events.set(sink) }
    func start() async {}
    func stop() async {}

    // MARK: Defaults

    nonisolated static var defaultRegistryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacMaxxing/portable-apps.json")
    }

    static func mountedVolumes() -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: "/Volumes"), includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey])) ?? []
        return entries.filter {
            let values = try? $0.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            return values?.isDirectory == true && values?.isSymbolicLink != true
        }
    }

    static func chooseSources() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle, .diskImage, .zip, UTType(filenameExtension: "pkg")].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        return AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK ? panel.urls : []
    }

    static func chooseDestination() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L10n.tr("Buraya Kur")
        return AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK ? panel.url : nil
    }

    static func chooseExistingFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        return AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK ? panel.url : nil
    }

    static func openLauncher(_ bundle: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: bundle, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                continuation.resume(returning: error == nil)
            }
        }
    }

    static func askToRemove(_ name: String) -> Bool {
        let alert = AppThemedAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.tr("\(name) taşınabilir klasörü silinsin mi?")
        alert.informativeText = L10n.tr("Klasör Çöp Sepeti'ne taşınır. Uygulama ve içindeki tüm verisi gider.")
        alert.addButton(withTitle: L10n.tr("Çöp Sepeti'ne Taşı"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        return alert.runModal() == NSApplication.ModalResponse(rawValue: 1000)
    }

    static func moveToTrash(_ url: URL) async -> Bool {
        await withCheckedContinuation { continuation in
            NSWorkspace.shared.recycle([url]) { _, error in continuation.resume(returning: error == nil) }
        }
    }

    // MARK: Calls

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        try await handle(method: method, arguments: arguments, from: nil)
    }

    func invoke(method: String, arguments: JSONValue, from instance: WidgetInstanceID) async throws -> JSONValue {
        try await handle(method: method, arguments: arguments, from: instance)
    }

    private func handle(method: String, arguments: JSONValue, from instance: WidgetInstanceID?) async throws -> JSONValue {
        switch method {
        case "list":
            return list()
        case "create":
            guard let instance else { throw AppsPortableCapabilityError.invalidArguments("create needs a calling instance") }
            return try create(arguments, from: instance)
        case "choose":
            let sources = sourceChooser()
            guard !sources.isEmpty else { return .object(["jobIds": .array([])]) }
            return buildJobs(sources)
        case "launch":
            guard let folder = try folder(arguments), folder.state != .missing,
                  let bundle = launcherBundle(in: folder.url) else { return .bool(false) }
            return .bool(await launcher(bundle))
        case "reveal":
            guard let folder = try folder(arguments) else { return .bool(false) }
            revealer([folder.url])
            return .bool(true)
        case "update":
            guard let folder = try folder(arguments) else { return .object(["jobIds": .array([])]) }
            guard let source = sourceChooser().first else { return .object(["jobIds": .array([])]) }
            return .object(["jobIds": .array([startJob(kind: .update, title: folder.name, source: source, folder: folder.url, destination: nil)].map(JSONValue.string))])
        case "remove":
            guard let folder = try folder(arguments), folder.state != .running else { return .bool(false) }
            guard confirmRemoval(folder.name) else { return .bool(false) }
            guard await recycler(folder.url) else { return .bool(false) }
            registry.folders.removeAll { $0 == folder.url.standardizedFileURL.path }
            saveRegistry()
            changed()
            return .bool(true)
        case "forget":
            guard let folder = try folder(arguments) else { return .bool(false) }
            let path = folder.url.standardizedFileURL.path
            registry.folders.removeAll { $0 == path }
            if !registry.forgotten.contains(path) { registry.forgotten.append(path) }
            saveRegistry()
            changed()
            return .bool(true)
        case "addExisting":
            guard let url = existingChooser(), let folder = builder.read(url) else { return .bool(false) }
            register(folder.url)
            changed()
            return .bool(true)
        case "dismissJobs":
            jobList.removeAll { $0.state != .running }
            changed()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Folders

    private static func identifier(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.standardizedFileURL.path.utf8))
        return "p_" + digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private func register(_ url: URL) {
        let path = url.standardizedFileURL.path
        registry.forgotten.removeAll { $0 == path }
        if !registry.folders.contains(path) { registry.folders.append(path) }
        saveRegistry()
    }

    private func saveRegistry() {
        try? FileManager.default.createDirectory(at: registryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(registry) { try? data.write(to: registryURL, options: .atomic) }
    }

    /// Registered folders that still read, then folders found on mounted volumes. Forgotten ones stay out.
    private func knownFolders() -> [PortableFolder] {
        var seen = Set<String>()
        var result: [PortableFolder] = []
        let forgotten = Set(registry.forgotten)
        func add(_ folder: PortableFolder) {
            let path = folder.url.standardizedFileURL.path
            if !forgotten.contains(path), seen.insert(path).inserted { result.append(folder) }
        }
        for path in registry.folders {
            if let folder = builder.read(URL(fileURLWithPath: path, isDirectory: true)) { add(folder) }
        }
        for folder in builder.scan(volumeRoots(), maxDepth: 2) { add(folder) }
        return result
    }

    private func folder(_ arguments: JSONValue) throws -> PortableFolder? {
        guard let id = arguments["id"]?.stringValue else { throw AppsPortableCapabilityError.invalidArguments("this method needs {id}") }
        return knownFolders().first { Self.identifier(for: $0.url) == id }
    }

    private func launcherBundle(in folder: URL) -> URL? {
        let children = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return children.first { $0.pathExtension == "app" && $0.lastPathComponent.hasSuffix(" Portable.app") }
    }

    /// Row status for states that need words; a ready app shows its version and place instead.
    static func stateText(_ state: PortableFolder.State) -> String {
        switch state {
        case .ready: return ""
        case .running: return L10n.tr("Çalışıyor")
        case .missing: return L10n.tr("Bulunamadı")
        }
    }

    /// The app's own icon as a content handle, cached per folder; empty while the app is missing.
    private func iconHandle(for folder: PortableFolder) -> String {
        guard folder.state != .missing else { return "" }
        let app = folder.url.appendingPathComponent(folder.appPath)
        let key = app.standardizedFileURL.path
        if let handle = iconHandles[key], content.owner(of: handle) != nil { return handle }
        let handle = content.register(.image(NSWorkspace.shared.icon(forFile: app.path)), owner: .capability(Self.name))
        iconHandles[key] = handle
        return handle
    }

    private func location(of folder: URL) -> String {
        folder.deletingLastPathComponent().lastPathComponent
    }

    private func list() -> JSONValue {
        let apps = knownFolders().map { folder -> JSONValue in
            .object([
                "id": .string(Self.identifier(for: folder.url)), "name": .string(folder.name),
                "version": .string(folder.version), "location": .string(location(of: folder.url)),
                "state": .string(folder.state.rawValue), "stateText": .string(Self.stateText(folder.state)),
                "warning": .string(folder.warning), "icon": .string(iconHandle(for: folder))
            ])
        }
        return .object(["apps": .array(apps), "jobs": .array(jobList.map(\.json))])
    }

    // MARK: Create

    private func create(_ arguments: JSONValue, from instance: WidgetInstanceID) throws -> JSONValue {
        guard case .array(let dropped)? = arguments["items"] else {
            throw AppsPortableCapabilityError.invalidArguments("create needs {items: [...]}")
        }
        var urls: [URL] = []
        for entry in dropped.prefix(Self.maximumSourcesPerCall) {
            guard entry["kind"]?.stringValue == "file", let handle = entry["handle"]?.stringValue,
                  content.owner(of: handle) == .instance(instance),
                  let url = content.fileURL(for: handle) else { continue }
            urls.append(url)
        }
        guard !urls.isEmpty else { throw AppsPortableCapabilityError.invalidArguments("no usable files") }
        return buildJobs(urls)
    }

    private func buildJobs(_ sources: [URL]) -> JSONValue {
        guard let destination = destinationChooser() else { return .object(["jobIds": .array([])]) }
        let ids = sources.map {
            startJob(kind: .create, title: $0.deletingPathExtension().lastPathComponent, source: $0, folder: nil, destination: destination)
        }
        return .object(["jobIds": .array(ids.map(JSONValue.string))])
    }

    // MARK: Jobs

    private func startJob(kind: PortableJob.Kind, title: String, source: URL, folder: URL?, destination: URL?) -> String {
        let id = "j_" + UUID().uuidString
        jobList.append(PortableJob(id: id, title: title, kind: kind, step: "reading"))
        let previous = queueTail
        let builder = builder
        let task = Task { [weak self] in
            // One job at a time; a queued job waits (and shows as running).
            await previous?.value
            guard !Task.isCancelled else { self?.finish(id, folder: nil, error: CancellationError()); return }
            let report: @Sendable (PortableBuildStep) -> Void = { step in
                Task { @MainActor in self?.setStep(step, of: id) }
            }
            do {
                let work = Task.detached(priority: .userInitiated) { () throws -> PortableFolder in
                    switch kind {
                    case .create:
                        guard let destination else { throw PortableAppError.failed }
                        return try builder.create(from: source, in: destination, step: report)
                    case .update:
                        guard let folder else { throw PortableAppError.failed }
                        return try builder.update(folder, from: source, step: report)
                    }
                }
                let result = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                self?.finish(id, folder: result.url, error: nil)
            } catch {
                self?.finish(id, folder: nil, error: error)
            }
        }
        tasks[id] = task
        queueTail = task
        trimFinishedJobs()
        changed()
        return id
    }

    private func setStep(_ step: PortableBuildStep, of id: String) {
        guard let index = jobList.firstIndex(where: { $0.id == id }), jobList[index].state == .running else { return }
        jobList[index].step = step.rawValue
        changed()
    }

    private func finish(_ id: String, folder: URL?, error: Error?) {
        tasks[id] = nil
        guard let index = jobList.firstIndex(where: { $0.id == id }) else { return }
        jobList[index].step = ""
        if let error {
            jobList[index].state = .failed
            jobList[index].error = (error as? PortableAppError)?.code ?? "failed"
        } else {
            jobList[index].state = .done
            if let folder { register(folder) }
        }
        changed()
    }

    private func trimFinishedJobs() {
        while jobList.count > Self.maximumKeptJobs, let index = jobList.firstIndex(where: { $0.state != .running }) {
            jobList.remove(at: index)
        }
    }

    private func changed() {
        events.emit(.object([
            "running": .number(Double(jobList.filter { $0.state == .running }.count)),
            "count": .number(Double(jobList.count))
        ]))
    }

    /// Waits for every job (tests).
    func waitForJobs() async {
        for task in Array(tasks.values) { await task.value }
    }
}
