import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// The normal file shelf the capability wraps (the live one is `LiveFileShelfService`). The
/// secure shelf is a different package and capability.
@MainActor
protocol FileShelfServing: AnyObject {
    func items() -> [FileShelfItem]
    func add(urls: [URL])
    func add(text: String)
    func open(_ item: FileShelfItem) -> Bool
    func reveal(_ item: FileShelfItem) -> Bool
    func copyFile(_ item: FileShelfItem) -> Bool
    func copyPath(_ item: FileShelfItem) -> Bool
    func quickLook(_ item: FileShelfItem) -> Bool
    func remove(_ item: FileShelfItem) -> Bool
    func clear()
}

/// A background tray action (zip, convert…) as the shelf shows it.
struct FileShelfJob: Equatable, Identifiable {
    enum Kind: String {
        case zip, convertImage, resizeImage, removeBackground, compressVideo, mergePDF
        case extractAudio, toWAV, makeGIF, trim, convertMP4, compressToSize, stripMetadata, splitPDF, extractText
    }
    enum State: String { case running, done, failed, cancelled }

    let id: String
    let kind: Kind
    let title: String
    var progress: Double
    var state: State
    var message: String

    /// What the shelf shows next to the title: the running verb, or the outcome.
    var label: String {
        switch state {
        case .running:
            switch kind {
            case .zip: return L10n.tr("Zip'leniyor")
            case .convertImage: return L10n.tr("Görsel dönüştürülüyor")
            case .resizeImage: return L10n.tr("Görsel küçültülüyor")
            case .removeBackground: return L10n.tr("Arka plan siliniyor")
            case .compressVideo: return L10n.tr("Video sıkıştırılıyor")
            case .mergePDF: return L10n.tr("PDF birleştiriliyor")
            case .extractAudio: return L10n.tr("Ses çıkarılıyor")
            case .toWAV: return L10n.tr("WAV'a dönüştürülüyor")
            case .makeGIF: return L10n.tr("GIF hazırlanıyor")
            case .trim: return L10n.tr("Kırpılıyor")
            case .convertMP4: return L10n.tr("MP4'e dönüştürülüyor")
            case .compressToSize: return L10n.tr("Hedef boyuta sıkıştırılıyor")
            case .stripMetadata: return L10n.tr("Meta veriler siliniyor")
            case .splitPDF: return L10n.tr("PDF bölünüyor")
            case .extractText: return L10n.tr("Metin çıkarılıyor")
            }
        case .done: return L10n.tr("Hazır")
        case .failed: return L10n.tr("Başarısız")
        case .cancelled: return L10n.tr("İptal edildi")
        }
    }

    var json: JSONValue {
        .object([
            "id": .string(id), "kind": .string(kind.rawValue), "title": .string(title), "label": .string(label),
            "progress": .number(progress), "state": .string(state.rawValue), "message": .string(message)
        ])
    }
}

enum FilesShelfCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)
    case unknownItem

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message): return message
        case .unknownItem: return "The item is not on the shelf any more"
        }
    }
}

/// `files.shelf` — the normal file shelf for packages.
///
/// The shelf itself (`FileShelfStore`) stays in the host: the top bar and panel drops and the
/// command palette keep filling it without any widget. They hold this capability as host
/// features `"topBarDrop"` and `"commandPalette"` and add through `hostAdd`, so package widgets
/// see the change as `changed`.
///
/// Packages never see a path. Items carry an opaque `id`, a `file` handle (what a `dragSource`
/// needs; empty for text and links) and an `icon` handle.
///
/// Methods:
/// - `list()` → `{items: [{id, name, kind: "file"|"text"|"link", size?, addedAt, file: handle|"", icon: handle|""}]}`
/// - `add({items: [{kind: "file"|"url"|"text", handle, name?}]})` — handles come from a
///   `dropTarget` and must belong to the calling instance; images are ignored.
/// - `open`, `reveal`, `copyFile`, `copyPath`, `quickLook` `({id})` → `bool`
/// - `remove({id})` → `bool`, `clear()` → `null` (only while a user action is handled).
/// - Tray actions, all on-device, user actions only: `zip({ids})`,
///   `convertImage({ids, format: "jpeg"|"png"|"heic"|"tiff"|"webp"})`, `resizeImage({ids, maxEdge: 2048|1280|640})`
///   (never upscales), `removeBackground({ids})` (Vision subject cut-out → PNG with alpha),
///   `compressVideo({ids})`, `mergePDF({ids})`, `extractAudio({ids})` (M4A), `toWAV({ids})`, `makeGIF({ids})`,
///   `trim({ids, start, end})` (seconds, one file), `convertMP4({ids})`, `compressToSize({ids, megabytes: 8|25|50|100})`,
///   `stripMetadata({ids})`, `splitPDF({ids})`, `extractText({ids})` (on-device OCR of images and PDFs → `.txt` + clipboard) start a cancellable background job → `{jobId}`; the outputs
///   land next to the sources (unique names) and are added to the shelf. `airDrop({ids})` → `bool`.
///   `jobs()` → `{jobs: [{id, kind, title, progress, state: "running"|"done"|"failed"|"cancelled", message}]}`,
///   `cancelJob({jobId})` → `bool`, `dismissJobs()` → `null`.
@MainActor
final class FilesShelfCapability: WidgetCapability {
    nonisolated static let name = "files.shelf"
    nonisolated static let version = 1
    nonisolated static let permission: WidgetPackageCapability? = .fileRead
    nonisolated static let userActionMethods: Set<String> = [
        "clear", "remove", "open", "copyFile", "copyPath", "quickLook",
        "zip", "convertImage", "resizeImage", "removeBackground", "compressVideo", "mergePDF", "airDrop", "cancelJob", "dismissJobs",
        "extractAudio", "toWAV", "makeGIF", "trim", "convertMP4", "compressToSize", "stripMetadata", "splitPDF", "extractText"
    ]
    nonisolated static let maximumDroppedItems = 20

    private final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var sink: (any WidgetCapabilityEventSink)?
        func set(_ value: any WidgetCapabilityEventSink) { lock.withLock { sink = value } }
        func emit(_ payload: JSONValue) {
            let current = lock.withLock { sink }
            current?.emit(FilesShelfCapability.name, event: "changed", payload: payload)
        }
    }

    private let service: any FileShelfServing
    private let content: WidgetContentStore
    private let clock: @Sendable () -> Date
    private let events = EventBox()
    private var tokens: [String: String] = [:]          // shelf key → opaque id
    private var itemsByToken: [String: FileShelfItem] = [:]
    private var addedAt: [String: Date] = [:]
    private var fileHandles: [String: String] = [:]
    private var iconHandles: [String: String] = [:]
    /// Called on the main actor after the shelf changed (the host re-renders).
    var onChange: (@MainActor () -> Void)?
    private let airDropSender: @MainActor ([URL]) -> Bool
    private var jobList: [FileShelfJob] = []
    private var jobTasks: [String: Task<Void, Never>] = [:]
    private var lastReportedProgress: [String: Double] = [:]

    init(
        service: any FileShelfServing, content: WidgetContentStore,
        clock: @escaping @Sendable () -> Date = Date.init,
        airDropSender: @escaping @MainActor ([URL]) -> Bool = FilesShelfCapability.sendViaAirDrop
    ) {
        self.service = service
        self.content = content
        self.clock = clock
        self.airDropSender = airDropSender
    }

    static func sendViaAirDrop(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, let sharing = NSSharingService(named: .sendViaAirDrop), sharing.canPerform(withItems: urls) else { return false }
        sharing.perform(withItems: urls)
        return true
    }

    nonisolated func attach(events sink: any WidgetCapabilityEventSink) {
        events.set(sink)
    }

    func start() async {}
    func stop() async {}

    // MARK: Host feature entry points

    /// The top bar / panel drop and the command palette add through here, so the shelf keeps
    /// filling (and package widgets keep updating) when no widget is placed.
    func hostAdd(urls: [URL]) {
        service.add(urls: urls)
        changed()
    }

    func hostAdd(text: String) {
        service.add(text: text)
        changed()
    }

    /// Host-side typed accessor for the native detail view (newest first, as the old built-in
    /// listed them). It is not a bridge method, so a package script never sees a path.
    func detailItems() -> [(id: String, item: FileShelfItem)] {
        service.items().reversed().prefix(FileShelfSnapshot.maximumItemCount).map { (token(for: $0), $0) }
    }

    func changed() {
        onChange?()
        events.emit(.object(["count": .number(Double(service.items().count))]))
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
        case "list":
            return list()
        case "add":
            guard let instance else { throw FilesShelfCapabilityError.invalidArguments("add needs a calling instance") }
            return .number(Double(try add(arguments, from: instance)))
        case "open":
            return .bool(service.open(try item(arguments)))
        case "reveal":
            return .bool(service.reveal(try item(arguments)))
        case "copyFile":
            return .bool(service.copyFile(try item(arguments)))
        case "copyPath":
            return .bool(service.copyPath(try item(arguments)))
        case "quickLook":
            return .bool(service.quickLook(try item(arguments)))
        case "remove":
            let target = try item(arguments)
            let removed = service.remove(target)
            if removed { forget(Self.key(of: target)) }
            changed()
            return .bool(removed)
        case "zip":
            return try startJob(.zip, arguments)
        case "convertImage":
            return try startJob(.convertImage, arguments)
        case "resizeImage":
            return try startJob(.resizeImage, arguments)
        case "removeBackground":
            return try startJob(.removeBackground, arguments)
        case "compressVideo":
            return try startJob(.compressVideo, arguments)
        case "mergePDF":
            return try startJob(.mergePDF, arguments)
        case "extractAudio": return try startJob(.extractAudio, arguments)
        case "toWAV": return try startJob(.toWAV, arguments)
        case "makeGIF": return try startJob(.makeGIF, arguments)
        case "trim": return try startJob(.trim, arguments)
        case "convertMP4": return try startJob(.convertMP4, arguments)
        case "compressToSize": return try startJob(.compressToSize, arguments)
        case "stripMetadata": return try startJob(.stripMetadata, arguments)
        case "splitPDF": return try startJob(.splitPDF, arguments)
        case "extractText": return try startJob(.extractText, arguments)
        case "airDrop":
            return .bool(airDropSender(try files(arguments).map { URL(fileURLWithPath: $0.path) }))
        case "jobs":
            return .object(["jobs": .array(jobList.map(\.json))])
        case "cancelJob":
            guard let id = arguments["jobId"]?.stringValue else { throw FilesShelfCapabilityError.invalidArguments("cancelJob needs {jobId}") }
            return .bool(cancelJob(id: id))
        case "dismissJobs":
            jobList.removeAll { $0.state != .running }
            changed()
            return .null
        case "clear":
            service.clear()
            content.revoke(owner: .capability(Self.name))
            tokens.removeAll()
            itemsByToken.removeAll()
            fileHandles.removeAll()
            iconHandles.removeAll()
            addedAt.removeAll()
            changed()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Listing

    private func list() -> JSONValue {
        let items = service.items()
        let keys = Set(items.map(Self.key(of:)))
        for key in Array(tokens.keys) where !keys.contains(key) { forget(key) }
        let now = clock()
        let listed = items.map { item -> JSONValue in
            let key = Self.key(of: item)
            if addedAt[key] == nil { addedAt[key] = now }
            var value: [String: JSONValue] = [
                "id": .string(token(for: item)),
                "name": .string(item.name),
                "kind": .string(item.kind.rawValue),
                "addedAt": .number((addedAt[key] ?? now).timeIntervalSince1970),
                "file": .string(""),
                "icon": .string("")
            ]
            if item.kind == .file {
                value["file"] = .string(fileHandle(for: item))
                value["icon"] = .string(iconHandle(for: item))
                if let size = Self.size(of: item.path) { value["size"] = .number(Double(size)) }
            }
            return .object(value)
        }
        return .object(["items": .array(listed)])
    }

    private func add(_ arguments: JSONValue, from instance: WidgetInstanceID) throws -> Int {
        guard case .array(let dropped)? = arguments["items"] else {
            throw FilesShelfCapabilityError.invalidArguments("add needs {items: [...]}")
        }
        var urls: [URL] = []
        var texts: [String] = []
        for entry in dropped.prefix(Self.maximumDroppedItems) {
            guard let kind = entry["kind"]?.stringValue, let handle = entry["handle"]?.stringValue,
                  content.owner(of: handle) == .instance(instance) else { continue }
            switch kind {
            case "file":
                if let url = content.fileURL(for: handle) { urls.append(url) }
            case "url", "text":
                if let text = content.text(for: handle) { texts.append(text) }
            default:
                continue  // images are not shelved
            }
        }
        if !urls.isEmpty { service.add(urls: urls) }
        for text in texts { service.add(text: text) }
        if !urls.isEmpty || !texts.isEmpty { changed() }
        return urls.count + texts.count
    }

    /// `{ids: [..]}` or `{id}` → the existing file items, in shelf order of the request.
    private func files(_ arguments: JSONValue) throws -> [FileShelfItem] {
        var ids: [String] = []
        if case .array(let values)? = arguments["ids"] { ids = values.compactMap(\.stringValue) }
        if let id = arguments["id"]?.stringValue { ids.append(id) }
        guard !ids.isEmpty else { throw FilesShelfCapabilityError.invalidArguments("this method needs {ids: [String]}") }
        var seen = Set<String>()
        let items = try ids.filter { seen.insert($0).inserted }.map { id -> FileShelfItem in
            guard let item = itemsByToken[id] else { throw FilesShelfCapabilityError.unknownItem }
            return item
        }
        return items.filter { $0.kind == .file && FileManager.default.fileExists(atPath: $0.path) }
    }

    private func item(_ arguments: JSONValue) throws -> FileShelfItem {
        guard let id = arguments["id"]?.stringValue, !id.isEmpty else {
            throw FilesShelfCapabilityError.invalidArguments("this method needs {id: String}")
        }
        guard let item = itemsByToken[id] else { throw FilesShelfCapabilityError.unknownItem }
        return item
    }

    // MARK: Jobs

    /// Typed accessor for the native detail.
    func detailJobs() -> [FileShelfJob] { jobList }

    private func startJob(_ kind: FileShelfJob.Kind, _ arguments: JSONValue) throws -> JSONValue {
        let urls = try files(arguments).map { URL(fileURLWithPath: $0.path) }
        let format: FileShelfImageFormat
        switch arguments["format"]?.stringValue {
        case "png": format = .png
        case "heic": format = .heic
        case "tiff": format = .tiff
        case "webp":
            guard FileShelfImageFormat.webp.isWritable else { throw FilesShelfCapabilityError.invalidArguments("webp is not writable on this system") }
            format = .webp
        default: format = .jpeg
        }
        var maxEdge = FileShelfResizeTarget.medium.rawValue
        if kind == .resizeImage {
            guard let value = arguments["maxEdge"]?.doubleValue, value.rounded() == value,
                  FileShelfResizeTarget(rawValue: Int(value)) != nil else {
                throw FilesShelfCapabilityError.invalidArguments("resizeImage needs {maxEdge: 2048|1280|640}")
            }
            maxEdge = Int(value)
        }
        var trimRange = (start: 0.0, end: 0.0)
        var megabytes = 25
        if kind == .trim {
            guard let start = arguments["start"]?.doubleValue, let end = arguments["end"]?.doubleValue, urls.count == 1,
                  FileShelfTransformService.isValidTrimRange(start: start, end: end, duration: .infinity) else {
                throw FilesShelfCapabilityError.invalidArguments("trim needs one file and {start, end} seconds")
            }
            trimRange = (start, end)
        }
        if kind == .compressToSize {
            guard let value = arguments["megabytes"]?.doubleValue, FileShelfTransformService.targetSizePresetsMB.contains(Int(value)) else {
                throw FilesShelfCapabilityError.invalidArguments("compressToSize needs {megabytes: 8|25|50|100}")
            }
            megabytes = Int(value)
        }
        let usable: [URL]
        switch kind {
        case .zip: usable = urls
        case .convertImage, .resizeImage, .removeBackground: usable = urls.filter(FileShelfTransformService.isImage)
        case .compressVideo: usable = urls.filter(FileShelfTransformService.isVideo)
        case .mergePDF: usable = urls.filter { FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0) }
        case .extractAudio: usable = urls.filter { FileShelfTransformService.isVideo($0) || FileShelfTransformService.isAudio($0) }
        case .toWAV: usable = urls.filter(FileShelfTransformService.isAudio)
        case .makeGIF, .compressToSize: usable = urls.filter(FileShelfTransformService.isVideo)
        case .trim: usable = urls.filter { FileShelfTransformService.isVideo($0) || FileShelfTransformService.isAudio($0) }
        case .convertMP4: usable = urls.filter(FileShelfTransformService.isMP4Convertible)
        case .stripMetadata: usable = urls.filter { FileShelfTransformService.isImage($0) || FileShelfTransformService.isVideo($0) }
        case .splitPDF: usable = urls.filter(FileShelfTransformService.isPDF)
        case .extractText: usable = urls.filter { FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0) }
        }
        guard !usable.isEmpty else { throw FilesShelfCapabilityError.invalidArguments("no suitable files for this action") }
        return .object(["jobId": .string(launch(kind, urls: usable, format: format, maxEdge: maxEdge, trim: trimRange, megabytes: megabytes))])
    }

    private func launch(
        _ kind: FileShelfJob.Kind, urls: [URL], format: FileShelfImageFormat, maxEdge: Int = 1280,
        trim: (start: Double, end: Double) = (0, 0), megabytes: Int = 25
    ) -> String {
        jobList.removeAll { $0.state != .running }
        let id = "j_" + UUID().uuidString
        let title = urls.count == 1 ? urls[0].lastPathComponent : L10n.tr("\(count: urls.count) dosya")
        jobList.append(FileShelfJob(id: id, kind: kind, title: title, progress: 0, state: .running, message: ""))
        let archiveName = L10n.tr("Arşiv")
        let suffix = L10n.tr("sıkıştırılmış")
        let mergedName = L10n.tr("Birleştirilmiş")
        let report: FileShelfTransformService.Progress = { [weak self] value in
            Task { @MainActor in self?.report(id, progress: value) }
        }
        jobTasks[id] = Task { [weak self] in
            do {
                let work = Task.detached(priority: .userInitiated) { () async throws -> [URL] in
                    switch kind {
                    case .zip: return [try await FileShelfTransformService.zip(urls, archiveName: archiveName, progress: report)]
                    case .convertImage:
                        return try urls.enumerated().map { index, url in
                            let output = try FileShelfTransformService.convertImage(url, to: format)
                            report(Double(index + 1) / Double(urls.count))
                            return output
                        }
                    case .resizeImage:
                        return try urls.enumerated().map { index, url in
                            let output = try FileShelfTransformService.resizeImage(url, maxEdge: maxEdge)
                            report(Double(index + 1) / Double(urls.count))
                            return output
                        }
                    case .removeBackground:
                        return try urls.enumerated().map { index, url in
                            let output = try FileShelfTransformService.removeBackground(url)
                            report(Double(index + 1) / Double(urls.count))
                            return output
                        }
                    case .compressVideo:
                        var results: [URL] = []
                        for (index, url) in urls.enumerated() {
                            results.append(try await FileShelfTransformService.compressVideo(url, nameSuffix: suffix) { value in
                                report((Double(index) + value) / Double(urls.count))
                            })
                        }
                        return results
                    case .mergePDF: return [try FileShelfTransformService.mergePDF(urls, name: mergedName)]
                    case .extractAudio:
                        return try await Self.eachFile(urls, report) { try await FileShelfTransformService.extractAudio($0, progress: $1) }
                    case .toWAV:
                        return try await Self.eachFile(urls, report) { try await FileShelfTransformService.convertToWAV($0, progress: $1) }
                    case .makeGIF:
                        return try await Self.eachFile(urls, report) { try await FileShelfTransformService.makeGIF($0, progress: $1) }
                    case .trim:
                        return try await Self.eachFile(urls, report) {
                            try await FileShelfTransformService.trim($0, start: trim.start, end: trim.end, progress: $1)
                        }
                    case .convertMP4:
                        return try await Self.eachFile(urls, report) { try await FileShelfTransformService.convertToMP4($0, progress: $1) }
                    case .compressToSize:
                        return try await Self.eachFile(urls, report) {
                            try await FileShelfTransformService.compressToTargetSize($0, megabytes: megabytes, progress: $1).url
                        }
                    case .stripMetadata:
                        return try await Self.eachFile(urls, report) {
                            FileShelfTransformService.isImage($0)
                                ? try FileShelfTransformService.stripImageMetadata($0)
                                : try await FileShelfTransformService.stripVideoMetadata($0, progress: $1)
                        }
                    case .splitPDF:
                        return try urls.compactMap { try FileShelfTransformService.splitPDF($0).first?.deletingLastPathComponent() }
                    case .extractText:
                        return try await ShelfOCRService.extractText(from: urls)
                    }
                }
                let outputs = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
                self?.finish(id, outputs: outputs, error: nil)
            } catch is CancellationError {
                self?.finish(id, outputs: [], error: CancellationError())
            } catch {
                self?.finish(id, outputs: [], error: error)
            }
        }
        changed()
        return id
    }

    /// Runs `transform` on each file in turn and spreads each file's progress over the whole job.
    nonisolated private static func eachFile(
        _ urls: [URL], _ report: @escaping FileShelfTransformService.Progress,
        _ transform: (URL, @escaping FileShelfTransformService.Progress) async throws -> URL
    ) async throws -> [URL] {
        var results: [URL] = []
        for (index, url) in urls.enumerated() {
            try Task.checkCancellation()
            results.append(try await transform(url) { value in report((Double(index) + value) / Double(urls.count)) })
        }
        return results
    }

    private func report(_ id: String, progress: Double) {
        guard let index = jobList.firstIndex(where: { $0.id == id }), jobList[index].state == .running else { return }
        let value = min(max(progress, 0), 1)
        guard value - (lastReportedProgress[id] ?? 0) >= 0.02 else { return }
        lastReportedProgress[id] = value
        jobList[index].progress = value
        changed()
    }

    private func finish(_ id: String, outputs: [URL], error: Error?) {
        jobTasks[id] = nil
        lastReportedProgress[id] = nil
        guard let index = jobList.firstIndex(where: { $0.id == id }) else { return }
        if !outputs.isEmpty { service.add(urls: outputs) }
        if error is CancellationError || (jobList[index].state == .cancelled) {
            jobList[index].state = .cancelled
        } else if let error {
            jobList[index].state = .failed
            jobList[index].message = error.localizedDescription
        } else {
            jobList[index].state = .done
            jobList[index].progress = 1
            jobList[index].message = outputs.first?.lastPathComponent ?? ""
        }
        changed()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, let current = self.jobList.firstIndex(where: { $0.id == id }), self.jobList[current].state != .running else { return }
            self.jobList.remove(at: current)
            self.changed()
        }
    }

    private func cancelJob(id: String) -> Bool {
        guard let index = jobList.firstIndex(where: { $0.id == id }), jobList[index].state == .running else { return false }
        jobList[index].state = .cancelled
        jobTasks[id]?.cancel()
        changed()
        return true
    }

    /// Waits for every running job (tests).
    func waitForJobs() async {
        for task in Array(jobTasks.values) { await task.value }
    }

    private func token(for item: FileShelfItem) -> String {
        let key = Self.key(of: item)
        let value = tokens[key] ?? "f_" + UUID().uuidString
        tokens[key] = value
        itemsByToken[value] = item
        return value
    }

    private func fileHandle(for item: FileShelfItem) -> String {
        let key = Self.key(of: item)
        if let handle = fileHandles[key] { return handle }
        let handle = content.register(.file(URL(fileURLWithPath: item.path)), owner: .capability(Self.name))
        fileHandles[key] = handle
        return handle
    }

    private func iconHandle(for item: FileShelfItem) -> String {
        let key = Self.key(of: item)
        if let handle = iconHandles[key] { return handle }
        let handle = content.register(.image(NSWorkspace.shared.icon(forFile: item.path)), owner: .capability(Self.name))
        iconHandles[key] = handle
        return handle
    }

    private func forget(_ key: String) {
        if let token = tokens.removeValue(forKey: key) { itemsByToken[token] = nil }
        fileHandles[key] = nil
        iconHandles[key] = nil
        addedAt[key] = nil
    }

    private static func key(of item: FileShelfItem) -> String {
        "\(item.kind.rawValue):\(item.path)"
    }

    nonisolated private static func size(of path: String) -> Int? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)
        return attributes?[.size] as? Int
    }
}

// MARK: - Live service

/// The real shelf: `FileShelfStore` and the existing action service.
@MainActor
final class LiveFileShelfService: FileShelfServing {
    let store: FileShelfStore

    init(store: FileShelfStore) {
        self.store = store
    }

    func items() -> [FileShelfItem] { store.snapshot().items }
    func add(urls: [URL]) { store.add(urls: urls) }
    func add(text: String) { store.add(text: text) }

    func open(_ item: FileShelfItem) -> Bool {
        switch item.kind {
        case .link: return URL(string: item.path).map { NSWorkspace.shared.open($0) } ?? false
        case .text: return FileShelfActionService.copyPath(path: item.path)
        case .file: return FileShelfActionService.open(path: item.path)
        }
    }

    func reveal(_ item: FileShelfItem) -> Bool {
        item.kind == .file && FileShelfActionService.reveal(path: item.path)
    }

    func copyFile(_ item: FileShelfItem) -> Bool {
        item.kind == .file ? FileShelfActionService.copyFile(path: item.path) : FileShelfActionService.copyPath(path: item.path)
    }

    func copyPath(_ item: FileShelfItem) -> Bool {
        FileShelfActionService.copyPath(path: item.path)
    }

    func quickLook(_ item: FileShelfItem) -> Bool {
        guard item.kind == .file, FileManager.default.fileExists(atPath: item.path) else { return false }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/qlmanage")
        process.arguments = ["-p", item.path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        return (try? process.run()) != nil
    }

    func remove(_ item: FileShelfItem) -> Bool { store.remove(path: item.path) }
    func clear() { store.clear() }
}
