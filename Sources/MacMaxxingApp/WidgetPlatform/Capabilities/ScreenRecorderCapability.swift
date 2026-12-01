import AppKit
import AVFoundation
import Combine
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// A recording file as the widget lists it.
struct ScreenRecordingFile: Equatable, Sendable {
    var url: URL
    var date: Date
    var bytes: Int64
    var duration: TimeInterval?

    var name: String { url.lastPathComponent }
}

/// What the capability needs from the screen recorder. The live implementation wraps
/// `ScreenRecorderService.shared`; tests use a fake, so no test ever starts a real recording.
@MainActor
protocol ScreenRecorderControlling: AnyObject, Sendable {
    var state: ScreenRecorderState { get }
    var lastFile: URL? { get }
    var targetSummary: String { get }
    var countdownRemaining: Int { get }
    /// False before macOS 15.
    var isSupported: Bool { get }
    var unsupportedNote: String { get }
    /// Shared with Ayarlar > Araçlar > Ekran kaydı.
    var options: ScreenRecordingOptions { get set }
    /// The target the widget's record button uses: "display", "window" or "area".
    var defaultTarget: String { get set }
    func elapsed(at date: Date) -> TimeInterval
    func start(_ target: ScreenRecordingTarget)
    func stop()
    func cancel()
    /// Newest first, from the recording folder.
    func recordings(limit: Int) -> [ScreenRecordingFile]
    /// Size, date and duration of one file; nil when it does not exist.
    func details(of url: URL) async -> ScreenRecordingFile?
    func open(_ url: URL)
    func reveal(_ url: URL)
    func addToShelf(_ url: URL)
    /// Calls `handler` after every service change. The returned token ends the observation when released.
    func observe(_ handler: @escaping @MainActor () -> Void) -> AnyObject
}

/// The real recorder service, the feature's stored options and folder, the shelf and Finder.
@MainActor
final class LiveScreenRecorderControl: ScreenRecorderControlling {
    private let service: ScreenRecorderService
    private let store: FeatureDefaults
    private let shelf: @MainActor ([URL]) -> Void

    init(
        service: ScreenRecorderService = .shared,
        defaults: UserDefaults = .standard,
        addToShelf: @escaping @MainActor ([URL]) -> Void
    ) {
        self.service = service
        store = FeatureDefaults(featureID: ScreenRecorderFeature.featureID, defaults: defaults)
        shelf = addToShelf
    }

    var state: ScreenRecorderState { service.state }
    var lastFile: URL? { service.lastFile }
    var targetSummary: String { service.targetSummary }
    var countdownRemaining: Int { service.countdownRemaining }
    var isSupported: Bool { ScreenRecorderService.isSupported }
    var unsupportedNote: String { ScreenRecorderEngineFactory.unsupportedNote }

    var options: ScreenRecordingOptions {
        get {
            if let model = ScreenRecorderSettingsModel.current { return model.options }
            var stored = store.value("options", as: ScreenRecordingOptions.self) ?? ScreenRecordingOptions()
            if !ScreenRecordingOptions.supportedFrameRates.contains(stored.framesPerSecond) { stored.framesPerSecond = 30 }
            return stored
        }
        set {
            if let model = ScreenRecorderSettingsModel.current {
                model.options = newValue
            } else {
                store.setValue(newValue, for: "options")
            }
        }
    }

    var defaultTarget: String {
        get { store.string("defaultTarget", default: "display") ?? "display" }
        set { store.set(newValue, for: "defaultTarget") }
    }

    private var folder: URL {
        ScreenRecorderSettingsModel.current?.folder
            ?? store.string("folder").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? ScreenRecordingFileNamer.defaultDirectory
    }

    func elapsed(at date: Date) -> TimeInterval { service.elapsed(at: date) }

    func start(_ target: ScreenRecordingTarget) {
        service.outputDirectory = folder
        service.start(target, options: options)
    }

    func stop() { service.stop() }
    func cancel() { service.cancel() }

    func recordings(limit: Int) -> [ScreenRecordingFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) else { return [] }
        let files = urls.filter { ["mov", "mp4"].contains($0.pathExtension.lowercased()) }.compactMap { url -> ScreenRecordingFile? in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return ScreenRecordingFile(url: url, date: values?.contentModificationDate ?? .distantPast,
                                       bytes: Int64(values?.fileSize ?? 0), duration: nil)
        }
        return Array(files.sorted { $0.date > $1.date }.prefix(limit))
    }

    func details(of url: URL) async -> ScreenRecordingFile? {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let size = values.fileSize else { return nil }
        let seconds = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        return ScreenRecordingFile(url: url, date: values.contentModificationDate ?? .distantPast, bytes: Int64(size),
                                   duration: seconds.isFinite && seconds > 0 ? seconds : nil)
    }

    func open(_ url: URL) { NSWorkspace.shared.open(url) }
    func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    func addToShelf(_ url: URL) { shelf([url]) }

    func observe(_ handler: @escaping @MainActor () -> Void) -> AnyObject {
        // `objectWillChange` fires before the value changes; the handler runs on the next main-actor turn.
        service.objectWillChange.sink { _ in
            Task { @MainActor in handler() }
        } as AnyObject
    }
}

/// `screen.recorder` — drives the app-wide `ScreenRecorderService` (ScreenCaptureKit, macOS 15).
///
/// Methods:
/// - `status()` → `{supported, note (when unsupported), state, countdown, elapsedSeconds, elapsedText, startedAt
///   (epoch seconds or null), target (what is being recorded), error (or null), defaultTarget, options:
///   {systemAudio, microphone, cursor, countdown}, last: {name, durationSeconds, durationText, bytes, sizeText,
///   dateText} or null}`. `state` is `unavailable`, `idle`, `preparing`, `recording`, `finishing`, `finished`
///   (for 90 s after a recording ended, unless dismissed) or `failed`.
/// - `recent({limit?})` → `{recordings: [{id, title, detail, bytes}]}` newest first, from the recording folder.
/// - `start({target?: "display"|"window"|"area"})`, `stop()`, `cancel()`, `dismissResult()` → status. Window
///   and area targets are chosen interactively on screen after `start`.
/// - `revealLast({name?})`, `openLast({name?})`, `addLastToShelf({name?})` → `{ok}`; `name` is a file in the
///   recording folder (default: the last recording).
/// - `configure({defaultTarget?, systemAudio?, microphone?, countdown?})` → status; stored with the feature's
///   own settings so Ayarlar > Araçlar shows the same values.
/// - Event `changed` (status payload) on every state change, and once a second while recording.
/// All methods except `status` and `recent` run only for a user action.
final class ScreenRecorderCapability: WidgetCapability, @unchecked Sendable {
    static let name = "screen.recorder"
    static let version = 1
    static let permission: WidgetPackageCapability? = .screenRecording
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = [
        "start", "stop", "cancel", "dismissResult", "revealLast", "openLast", "addLastToShelf", "configure"
    ]
    /// How long a finished recording stays the headline of the widget.
    static let finishedWindow: TimeInterval = 90

    private let control: any ScreenRecorderControlling
    private let tickInterval: TimeInterval
    private let now: @Sendable () -> Date
    private let relay = CapabilityEventRelay()
    @MainActor private var observation: AnyObject?
    @MainActor private var tickTask: Task<Void, Never>?
    @MainActor private var dismissed: URL?
    @MainActor private var observing = false

    init(control: any ScreenRecorderControlling, tickInterval: TimeInterval = 1, now: @escaping @Sendable () -> Date = Date.init) {
        self.control = control
        self.tickInterval = tickInterval
        self.now = now
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    func start() async {
        await MainActor.run {
            guard !observing else { return }
            observing = true
            observation = control.observe { [weak self] in self?.stateChanged() }
            updateTick()
        }
    }

    func stop() async {
        await MainActor.run {
            observing = false
            observation = nil
            tickTask?.cancel()
            tickTask = nil
        }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        try await handle(method, arguments)
    }

    // MARK: Methods

    @MainActor
    private func handle(_ method: String, _ arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "status":
            return await status()
        case "recent":
            return recent(limit: arguments["limit"]?.doubleValue.map { max(1, min(20, Int($0))) } ?? 5)
        case "start":
            let target = try Self.target(arguments["target"]?.stringValue ?? control.defaultTarget)
            if control.isSupported {
                dismissed = nil
                control.start(target)
            }
            return await status()
        case "stop":
            control.stop()
            return await status()
        case "cancel":
            control.cancel()
            return await status()
        case "dismissResult":
            dismissed = control.lastFile
            return await status()
        case "revealLast", "openLast", "addLastToShelf":
            guard let url = try fileArgument(arguments) else { return .object(["ok": .bool(false)]) }
            switch method {
            case "revealLast": control.reveal(url)
            case "openLast": control.open(url)
            default: control.addToShelf(url)
            }
            return .object(["ok": .bool(true)])
        case "configure":
            guard case .object = arguments else {
                throw OfficialStatusCapabilityError.invalidArguments("configure expects an object")
            }
            if let value = arguments["defaultTarget"]?.stringValue {
                _ = try Self.target(value)
                control.defaultTarget = value
            }
            var options = control.options
            if case .bool(let flag)? = arguments["systemAudio"] { options.systemAudio = flag }
            if case .bool(let flag)? = arguments["microphone"] { options.microphone = flag }
            if case .bool(let flag)? = arguments["countdown"] { options.countdown = flag }
            if options != control.options { control.options = options }
            return await status()
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    @MainActor
    private func fileArgument(_ arguments: JSONValue) throws -> URL? {
        if let name = arguments["name"]?.stringValue {
            guard let file = control.recordings(limit: 200).first(where: { $0.name == name }) else {
                throw OfficialStatusCapabilityError.unknownItem
            }
            return file.url
        }
        let candidate = control.lastFile ?? control.recordings(limit: 1).first?.url
        return candidate
    }

    static func target(_ name: String) throws -> ScreenRecordingTarget {
        switch name {
        case "display": return .display(nil)
        case "window": return .window
        case "area": return .area
        default: throw OfficialStatusCapabilityError.invalidArguments("target must be display, window or area")
        }
    }

    // MARK: Payloads

    @MainActor
    func status() async -> JSONValue {
        let date = now()
        var fields: [String: JSONValue] = [:]
        let supported = control.isSupported
        fields["supported"] = .bool(supported)
        fields["note"] = supported ? .null : .string(control.unsupportedNote)
        fields["countdown"] = .number(Double(control.countdownRemaining))
        fields["target"] = .string(control.targetSummary)
        fields["defaultTarget"] = .string(control.defaultTarget)
        let options = control.options
        fields["options"] = .object([
            "systemAudio": .bool(options.systemAudio), "microphone": .bool(options.microphone),
            "cursor": .bool(options.showsCursor), "countdown": .bool(options.countdown)
        ])

        let elapsed = control.elapsed(at: date)
        fields["elapsedSeconds"] = .number(elapsed.rounded(.down))
        fields["elapsedText"] = .string(ScreenRecordingFormat.elapsed(elapsed))
        fields["startedAt"] = .null
        fields["error"] = .null

        var mode = "idle"
        switch control.state {
        case .idle: mode = "idle"
        case .preparing: mode = "preparing"
        case .recording(let startedAt):
            mode = "recording"
            fields["startedAt"] = .number(startedAt.timeIntervalSince1970.rounded(.down))
        case .finishing: mode = "finishing"
        case .finished: mode = "finished"
        case .failed(let message):
            mode = "failed"
            fields["error"] = .string(message)
        }

        let lastURL = control.lastFile ?? control.recordings(limit: 1).first?.url
        var last: JSONValue = .null
        var lastDate: Date?
        if let lastURL, let file = await control.details(of: lastURL) {
            lastDate = file.date
            last = Self.fileJSON(file)
        }
        fields["last"] = last
        if mode == "finished" {
            let fresh = lastDate.map { date.timeIntervalSince($0) < Self.finishedWindow } ?? false
            if !fresh || dismissed == control.lastFile { mode = "idle" }
        }
        fields["state"] = .string(supported || mode == "recording" || mode == "finishing" ? mode : "unavailable")
        return .object(fields)
    }

    @MainActor
    private func recent(limit: Int) -> JSONValue {
        .object(["recordings": .array(control.recordings(limit: limit).map { file in
            .object([
                "id": .string(file.name),
                "title": .string(file.url.deletingPathExtension().lastPathComponent),
                "detail": .string("\(Self.dateText(file.date)) · \(ScreenRecordingFormat.fileSize(file.bytes))"),
                "bytes": .number(Double(file.bytes))
            ])
        })])
    }

    static func fileJSON(_ file: ScreenRecordingFile) -> JSONValue {
        let seconds = file.duration ?? 0
        return .object([
            "name": .string(file.url.deletingPathExtension().lastPathComponent),
            "fileName": .string(file.name),
            "durationSeconds": .number(seconds.rounded(.down)),
            "durationText": .string(file.duration == nil ? "–" : ScreenRecordingFormat.elapsed(seconds)),
            "bytes": .number(Double(file.bytes)),
            "sizeText": .string(ScreenRecordingFormat.fileSize(file.bytes)),
            "dateText": .string(dateText(file.date))
        ])
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.autoupdatingCurrent
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    // MARK: Events

    @MainActor
    private func stateChanged() {
        updateTick()
        emitChanged()
    }

    @MainActor
    private func emitChanged() {
        Task { @MainActor [weak self] in
            guard let self, observing else { return }
            relay.emit(Self.name, "changed", await status())
        }
    }

    /// The one-second tick runs only while a recording is under way and the capability is started.
    @MainActor
    private func updateTick() {
        let recording = observing && control.state.isRecording
        if recording, tickTask == nil {
            let interval = tickInterval
            tickTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(interval))
                    guard !Task.isCancelled, let self, self.control.state.isRecording else { break }
                    self.emitChanged()
                }
                if !Task.isCancelled { self?.tickTask = nil }
            }
        } else if !recording, let task = tickTask {
            task.cancel()
            tickTask = nil
        }
    }
}
