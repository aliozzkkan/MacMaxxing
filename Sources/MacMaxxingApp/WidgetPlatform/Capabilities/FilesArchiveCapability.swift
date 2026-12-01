import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import UniformTypeIdentifiers

enum FilesArchiveCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message): return message
        }
    }
}

/// One extraction as the capability tracks it. The output location stays host-side.
struct ArchiveJob: Equatable, Identifiable {
    enum State: String { case running, done, failed, cancelled }

    let id: String
    let title: String
    var state: State = .running
    var error: String = ""
    var progress: Double = -1
    var itemCount: Int = 0
    var revealWhenDone = false
    var output: URL?

    var json: JSONValue {
        .object([
            "id": .string(id), "title": .string(title), "state": .string(state.rawValue),
            "error": .string(error), "progress": .number(progress), "itemCount": .number(Double(itemCount))
        ])
    }
}

/// `files.archive` — opens ZIP, TAR (`.tar.gz`, `.tgz`, `.tar.bz2`, `.tbz`, `.tar.xz`, `.txz`), 7z, RAR,
/// xar and cpio archives on the device. Nothing is uploaded and no password is supported yet.
///
/// Packages never see a path: dropped handles are resolved here (they must belong to the calling
/// instance), the output folder lands next to the archive (Downloads when that is not writable) and
/// jobs are named by the archive's file name.
///
/// Methods:
/// - `extract({items: [{kind: "file", handle}], reveal?: Bool})` → `{jobIds}`; one cancellable background
///   job per archive (user action). `reveal` shows the result in Finder when the job succeeds.
/// - `choose({reveal?: Bool})` → `{jobIds}`; opens an open panel for archives, then extracts (user action).
/// - `jobs()` → `{jobs: [{id, title, state: "running"|"done"|"failed"|"cancelled", error: ""|"unsupported"|
///   "encrypted"|"unsafe"|"failed", progress (-1 = indeterminate, 1 when done), itemCount}]}`.
/// - `cancelJob({jobId})` → `bool`, `reveal({jobId})` → `bool` (Finder), `open({jobId})` → `bool`,
///   `dismissJobs()` → `null` (finished jobs); all user actions.
/// - Event `changed` `{running, count}` whenever a job changes.
@MainActor
final class FilesArchiveCapability: WidgetCapability {
    nonisolated static let name = "files.archive"
    nonisolated static let version = 1
    nonisolated static let permission: WidgetPackageCapability? = .fileRead
    nonisolated static let userActionMethods: Set<String> = ["extract", "choose", "cancelJob", "reveal", "open", "dismissJobs"]
    nonisolated static let maximumArchivesPerCall = 20
    nonisolated static let maximumKeptJobs = 20

    private final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var sink: (any WidgetCapabilityEventSink)?
        func set(_ value: any WidgetCapabilityEventSink) { lock.withLock { sink = value } }
        func emit(_ payload: JSONValue) {
            let current = lock.withLock { sink }
            current?.emit(FilesArchiveCapability.name, event: "changed", payload: payload)
        }
    }

    private let content: WidgetContentStore
    private let chooser: @MainActor () -> [URL]
    private let revealer: @MainActor ([URL]) -> Void
    private let opener: @MainActor (URL) -> Bool
    private let outputDirectory: URL?
    private let events = EventBox()
    private var jobList: [ArchiveJob] = []
    private var tasks: [String: Task<Void, Never>] = [:]
    private var queueTail: Task<Void, Never>?

    /// `outputDirectory` is for tests; by default the output goes next to each archive.
    init(
        content: WidgetContentStore,
        outputDirectory: URL? = nil,
        chooser: @escaping @MainActor () -> [URL] = FilesArchiveCapability.chooseArchives,
        revealer: @escaping @MainActor ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
        opener: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.content = content
        self.outputDirectory = outputDirectory
        self.chooser = chooser
        self.revealer = revealer
        self.opener = opener
    }

    nonisolated func attach(events sink: any WidgetCapabilityEventSink) { events.set(sink) }
    func start() async {}
    func stop() async {}

    static func chooseArchives() -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ArchiveExtractor.panelExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        return AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK ? panel.urls : []
    }

    // MARK: Calls

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        try handle(method: method, arguments: arguments, from: nil)
    }

    func invoke(method: String, arguments: JSONValue, from instance: WidgetInstanceID) async throws -> JSONValue {
        try handle(method: method, arguments: arguments, from: instance)
    }

    private func handle(method: String, arguments: JSONValue, from instance: WidgetInstanceID?) throws -> JSONValue {
        switch method {
        case "extract":
            guard let instance else { throw FilesArchiveCapabilityError.invalidArguments("extract needs a calling instance") }
            return try extract(arguments, from: instance)
        case "choose":
            let urls = chooser()
            guard !urls.isEmpty else { return .object(["jobIds": .array([])]) }
            return .object(["jobIds": .array(start(urls, reveal: Self.flag(arguments["reveal"])).map(JSONValue.string))])
        case "jobs":
            return .object(["jobs": .array(jobList.map(\.json))])
        case "cancelJob":
            guard let id = arguments["jobId"]?.stringValue else { throw FilesArchiveCapabilityError.invalidArguments("cancelJob needs {jobId}") }
            return .bool(cancelJob(id: id))
        case "reveal":
            guard let url = try finishedOutput(arguments) else { return .bool(false) }
            revealer([url])
            return .bool(true)
        case "open":
            guard let url = try finishedOutput(arguments) else { return .bool(false) }
            return .bool(opener(url))
        case "dismissJobs":
            jobList.removeAll { $0.state != .running }
            changed()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    private func extract(_ arguments: JSONValue, from instance: WidgetInstanceID) throws -> JSONValue {
        guard case .array(let dropped)? = arguments["items"] else {
            throw FilesArchiveCapabilityError.invalidArguments("extract needs {items: [...]}")
        }
        var urls: [URL] = []
        for entry in dropped.prefix(Self.maximumArchivesPerCall) {
            guard entry["kind"]?.stringValue == "file", let handle = entry["handle"]?.stringValue,
                  content.owner(of: handle) == .instance(instance),
                  let url = content.fileURL(for: handle) else { continue }
            urls.append(url)
        }
        guard !urls.isEmpty else { throw FilesArchiveCapabilityError.invalidArguments("no usable files") }
        return .object(["jobIds": .array(start(urls, reveal: Self.flag(arguments["reveal"])).map(JSONValue.string))])
    }

    private static func flag(_ value: JSONValue?) -> Bool {
        if case .bool(let flag)? = value { return flag }
        return false
    }

    private func finishedOutput(_ arguments: JSONValue) throws -> URL? {
        guard let id = arguments["jobId"]?.stringValue else { throw FilesArchiveCapabilityError.invalidArguments("this method needs {jobId}") }
        guard let job = jobList.first(where: { $0.id == id }), job.state == .done, let url = job.output,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    // MARK: Jobs

    private func start(_ urls: [URL], reveal: Bool) -> [String] {
        var ids: [String] = []
        for url in urls {
            let id = "a_" + UUID().uuidString
            ids.append(id)
            var job = ArchiveJob(id: id, title: url.lastPathComponent)
            job.revealWhenDone = reveal
            jobList.append(job)
            let previous = queueTail
            let directory = outputDirectory
            let task = Task { [weak self] in
                // One archive at a time; a queued job waits (and shows as running).
                await previous?.value
                guard !Task.isCancelled else { self?.finish(id, output: nil, error: CancellationError()); return }
                do {
                    let work = Task.detached(priority: .userInitiated) { try await ArchiveExtractor.extract(url, outputDirectory: directory) }
                    let output = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                    self?.finish(id, output: output, error: nil)
                } catch {
                    self?.finish(id, output: nil, error: error)
                }
            }
            tasks[id] = task
            queueTail = task
        }
        trimFinishedJobs()
        changed()
        return ids
    }

    private func finish(_ id: String, output: ArchiveExtractor.Output?, error: Error?) {
        tasks[id] = nil
        guard let index = jobList.firstIndex(where: { $0.id == id }) else { return }
        if error is CancellationError || jobList[index].state == .cancelled {
            jobList[index].state = .cancelled
            if let output { try? FileManager.default.removeItem(at: output.folder) }
        } else if let error {
            jobList[index].state = .failed
            jobList[index].error = (error as? ArchiveExtractionError)?.code ?? "failed"
        } else if let output {
            jobList[index].state = .done
            jobList[index].progress = 1
            jobList[index].itemCount = output.itemCount
            jobList[index].output = output.folder
            if jobList[index].revealWhenDone { revealer([output.folder]) }
        }
        changed()
    }

    private func cancelJob(id: String) -> Bool {
        guard let index = jobList.firstIndex(where: { $0.id == id }), jobList[index].state == .running else { return false }
        jobList[index].state = .cancelled
        tasks[id]?.cancel()
        changed()
        return true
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
