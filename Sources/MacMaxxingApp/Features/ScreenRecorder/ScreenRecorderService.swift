import MacMaxxingCore
import AppKit
import Combine
import Foundation

/// The capture pipeline behind the service. The real one wraps ScreenCaptureKit; tests use a fake.
@MainActor
protocol ScreenRecordingEngine: AnyObject {
    /// Called when the capture ends without `stop()` (display unplugged, system stopped the stream).
    var onUnexpectedStop: (@MainActor (Error?) -> Void)? { get set }
    func start(_ request: ScreenRecordingRequest) async throws
    /// Finishes the file. Must leave a playable movie at `request.outputURL`.
    func stop() async throws
}

/// Turns a user-facing target into something recordable (pointer lookup, window picker, area overlay).
@MainActor
protocol ScreenRecordingTargetSelecting: AnyObject {
    /// `nil` means the user cancelled.
    func resolve(_ target: ScreenRecordingTarget) async throws -> ResolvedRecordingTarget?
    func cancelSelection()
    func scale(for target: ResolvedRecordingTarget) -> CGFloat
}

/// Single entry point for screen recording: state machine, files, live activity.
/// `ScreenRecorderService.shared` is also what a widget capability drives (start/stop/state/elapsed/last file).
@MainActor
final class ScreenRecorderService: ObservableObject {
    static let liveActivityID = "screen-recorder"
    static let liveActivityPriority = 55
    static let countdownSeconds = 3

    static let shared = ScreenRecorderService()

    @Published private(set) var state: ScreenRecorderState = .idle
    @Published private(set) var lastFile: URL?
    @Published private(set) var targetSummary = ""
    /// Seconds left while the pre-roll countdown runs, otherwise 0.
    @Published private(set) var countdownRemaining = 0

    var outputDirectory: URL = ScreenRecordingFileNamer.defaultDirectory
    var liveActivities: LiveActivityCenter
    var onFinished: (@MainActor (URL) -> Void)?
    var onPermissionDenied: @MainActor () -> Void = { ScreenRecorderAlerts.presentPermissionDenied() }
    var onFailure: @MainActor (String) -> Void = { ScreenRecorderAlerts.presentFailure($0) }

    private let engine: any ScreenRecordingEngine
    private let selector: any ScreenRecordingTargetSelecting
    private let permissionGranted: () -> Bool
    private let sleep: (TimeInterval) async throws -> Void
    private let now: () -> Date
    private let fileManager: FileManager
    private var startTask: Task<Void, Never>?
    /// Bumped by every start and every cancel; a run whose number is stale must not reset a newer one.
    private var runGeneration = 0
    private var activeRequest: ScreenRecordingRequest?

    init(engine: (any ScreenRecordingEngine)? = nil,
         selector: (any ScreenRecordingTargetSelecting)? = nil,
         liveActivities: LiveActivityCenter? = nil,
         permissionGranted: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() },
         sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         now: @escaping () -> Date = Date.init,
         fileManager: FileManager = .default) {
        self.engine = engine ?? ScreenRecorderEngineFactory.makeEngine()
        self.selector = selector ?? SystemRecordingTargetSelector()
        self.liveActivities = liveActivities ?? .shared
        self.permissionGranted = permissionGranted
        self.sleep = sleep
        self.now = now
        self.fileManager = fileManager
        self.engine.onUnexpectedStop = { [weak self] error in
            guard let self else { return }
            Task { await self.handleUnexpectedStop(error) }
        }
    }

    static var isSupported: Bool { ScreenRecorderEngineFactory.isSupported }

    var isRecording: Bool { state.isRecording }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        if case .recording(let startedAt) = state { return max(0, date.timeIntervalSince(startedAt)) }
        return 0
    }

    // MARK: Start

    /// Starts a recording; the returned task completes once recording is under way (or failed / cancelled).
    @discardableResult
    func start(_ target: ScreenRecordingTarget, options: ScreenRecordingOptions) -> Task<Void, Never> {
        guard !state.isBusy else { return Task {} }
        state = .preparing
        runGeneration += 1
        let generation = runGeneration
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.run(target, options: options, generation: generation)
        }
        startTask = task
        return task
    }

    private func run(_ target: ScreenRecordingTarget, options: ScreenRecordingOptions, generation: Int) async {
        guard permissionGranted() else {
            state = .failed(ScreenRecordingError.permissionDenied.message)
            onPermissionDenied()
            return
        }
        let resolved: ResolvedRecordingTarget
        do {
            guard let value = try await selector.resolve(target), !Task.isCancelled else { return reset(ifGeneration: generation) }
            resolved = value
        } catch {
            return fail(error)
        }
        targetSummary = resolved.summary
        if options.countdown {
            for remaining in stride(from: Self.countdownSeconds, to: 0, by: -1) {
                countdownRemaining = remaining
                postCountdown(remaining)
                do { try await sleep(1) } catch { return reset(ifGeneration: generation) }
                if Task.isCancelled { return reset(ifGeneration: generation) }
            }
            countdownRemaining = 0
        }
        do {
            try fileManager.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        } catch {
            return fail(error)
        }
        let url = ScreenRecordingFileNamer.uniqueURL(in: outputDirectory, date: now(), fileManager: fileManager)
        let request = ScreenRecordingRequest(target: resolved, options: options, outputURL: url,
                                             scale: selector.scale(for: resolved))
        do {
            try await engine.start(request)
        } catch {
            return fail(error)
        }
        if Task.isCancelled {
            try? await engine.stop()
            try? fileManager.removeItem(at: url)
            return reset(ifGeneration: generation)
        }
        activeRequest = request
        let started = now()
        state = .recording(startedAt: started)
        postRecordingActivity(since: started, request: request)
    }

    // MARK: Stop / cancel

    func stop() {
        guard state.isRecording else { return }
        Task { await stopAndWait() }
    }

    /// Finishes the file and returns once the state is `finished` or `failed`.
    func stopAndWait() async {
        guard state.isRecording else { return }
        await finish(discard: false, error: nil)
    }

    /// Cancels a pending start or discards a running recording.
    func cancel() {
        switch state {
        case .preparing:
            startTask?.cancel()
            selector.cancelSelection()
            runGeneration += 1
            reset()
        case .recording:
            Task { await finish(discard: true, error: nil) }
        default:
            break
        }
    }

    private func handleUnexpectedStop(_ error: Error?) async {
        guard state.isRecording else { return }
        await finish(discard: false, error: error)
    }

    private func finish(discard: Bool, error: Error?) async {
        guard let request = activeRequest, state.isRecording else { return }
        state = .finishing
        liveActivities.end(id: Self.liveActivityID)
        var stopError: Error? = error
        do { try await engine.stop() } catch { stopError = stopError ?? error }
        activeRequest = nil
        let url = request.outputURL
        if discard {
            try? fileManager.removeItem(at: url)
            state = .idle
            return
        }
        let size = (try? fileManager.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0
        if size > 0 {
            lastFile = url
            state = .finished(url)
            onFinished?(url)
            if let stopError { onFailure(L10n.tr("Kayıt beklenmedik şekilde durdu, o ana kadarki bölüm kaydedildi: \(stopError.localizedDescription)")) }
        } else {
            try? fileManager.removeItem(at: url)
            fail(stopError ?? ScreenRecordingError(message: L10n.tr("Kayıt dosyası oluşturulamadı.")))
        }
    }

    private func reset(ifGeneration generation: Int) {
        guard generation == runGeneration else { return }
        reset()
    }

    private func reset() {
        countdownRemaining = 0
        liveActivities.end(id: Self.liveActivityID)
        state = .idle
    }

    private func fail(_ error: Error) {
        countdownRemaining = 0
        liveActivities.end(id: Self.liveActivityID)
        if Self.isPermissionError(error) {
            state = .failed(ScreenRecordingError.permissionDenied.message)
            onPermissionDenied()
        } else {
            state = .failed(error.localizedDescription)
            onFailure(error.localizedDescription)
        }
    }

    /// `SCStreamError.userDeclined` (-3801) means the Screen Recording permission is missing.
    static func isPermissionError(_ error: Error) -> Bool {
        let ns = error as NSError
        return ns.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain" && ns.code == -3801
            || (error as? ScreenRecordingError) == .permissionDenied
    }

    // MARK: Live activity

    private func audioDescription(_ options: ScreenRecordingOptions) -> String {
        var sources: [String] = []
        if options.systemAudio { sources.append(L10n.tr("Sistem sesi")) }
        if options.microphone { sources.append(L10n.tr("Mikrofon")) }
        return sources.isEmpty ? L10n.tr("Ses yok") : sources.joined(separator: " + ")
    }

    private func postCountdown(_ remaining: Int) {
        liveActivities.post(LiveActivity(
            id: Self.liveActivityID, kind: .recording, priority: Self.liveActivityPriority,
            leading: .symbol("circle.fill"), trailing: .text("\(remaining)"), tint: .red,
            accessibilityLabel: L10n.tr("Ekran kaydı \(remaining) saniye sonra başlayacak"), expiresAt: nil,
            detailLines: [targetSummary],
            tapAction: { [weak self] in self?.cancel() }))
    }

    private func postRecordingActivity(since start: Date, request: ScreenRecordingRequest) {
        liveActivities.post(LiveActivity(
            id: Self.liveActivityID, kind: .recording, priority: Self.liveActivityPriority,
            leading: .symbol("circle.fill"), trailing: .elapsed(since: start), tint: .red,
            accessibilityLabel: L10n.tr("Ekran kaydı sürüyor. Durdurmak için dokunun."), expiresAt: nil,
            detailLines: [request.target.summary, audioDescription(request.options)],
            tapAction: { [weak self] in self?.stop() }))
    }
}
