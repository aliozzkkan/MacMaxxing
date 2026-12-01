import MacMaxxingCore
import AppKit
import AVFoundation
import CoreMedia
@preconcurrency import ScreenCaptureKit

/// Picks the capture pipeline for this macOS version. There is exactly one: `SCStream` + `SCRecordingOutput`.
enum ScreenRecorderEngineFactory {
    /// How long `stop()` waits for the movie to be finalized before giving up.
    static let finalizeTimeout: TimeInterval = 6
    static var isSupported: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    @MainActor
    static func makeEngine() -> any ScreenRecordingEngine {
        if #available(macOS 15.0, *) { return SCKRecordingEngine() }
        return UnsupportedRecordingEngine()
    }

    static var unsupportedNote: String { L10n.tr("Ekran kaydı için macOS 15 gerekir") }
}

@MainActor
final class UnsupportedRecordingEngine: ScreenRecordingEngine {
    var onUnexpectedStop: (@MainActor (Error?) -> Void)?
    func start(_ request: ScreenRecordingRequest) async throws {
        throw ScreenRecordingError(message: ScreenRecorderEngineFactory.unsupportedNote)
    }
    func stop() async throws {}
}

/// One-shot signal with an async wait; safe to signal before or after waiting.
private final class FinishGate: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var continuation: CheckedContinuation<Void, Never>?

    func signal() {
        lock.lock()
        done = true
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume()
    }

    func wait() async {
        await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
            lock.lock()
            if done {
                lock.unlock()
                next.resume()
            } else {
                continuation = next
                lock.unlock()
            }
        }
    }
}

@available(macOS 15.0, *)
private final class RecordingDelegate: NSObject, SCRecordingOutputDelegate, SCStreamDelegate, @unchecked Sendable {
    let gate = FinishGate()
    private let lock = NSLock()
    private var stopping = false
    var onFailure: (@Sendable (Error?) -> Void)?

    func beginStopping() {
        lock.lock(); stopping = true; lock.unlock()
    }

    private var isStopping: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopping
    }

    func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) { gate.signal() }

    func recordingOutput(_ recordingOutput: SCRecordingOutput, didFailWithError error: Error) {
        gate.signal()
        if !isStopping { onFailure?(error) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        gate.signal()
        if !isStopping { onFailure?(error) }
    }
}

@available(macOS 15.0, *)
@MainActor
final class SCKRecordingEngine: ScreenRecordingEngine {
    var onUnexpectedStop: (@MainActor (Error?) -> Void)?
    private var stream: SCStream?
    private var output: SCRecordingOutput?
    private var delegate: RecordingDelegate?

    func start(_ request: ScreenRecordingRequest) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let configuration = SCStreamConfiguration()
        let filter: SCContentFilter
        var pointSize = CGSize.zero
        var scale = request.scale

        // MacMaxxing's own windows (pill, HUD, island, result card) never appear in the movie.
        let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        func displayFilter(_ id: UInt32) throws -> (SCContentFilter, SCDisplay) {
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw ScreenRecordingError(message: L10n.tr("Ekran bulunamadı."))
            }
            return (SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: []), display)
        }

        switch request.target {
        case .display(let id):
            let (value, display) = try displayFilter(id)
            filter = value
            pointSize = CGSize(width: display.width, height: display.height)
        case .area(let id, let rect):
            let (value, _) = try displayFilter(id)
            filter = value
            configuration.sourceRect = rect
            pointSize = rect.size
        case .window(let object, _):
            guard let picked = object as? SCContentFilter else {
                throw ScreenRecordingError(message: L10n.tr("Pencere seçimi geçersiz."))
            }
            filter = picked
            pointSize = picked.contentRect.size
            scale = CGFloat(picked.pointPixelScale)
        }

        let options = request.options
        if options.quality == .medium { scale = 1 }
        let size = ScreenRecordingGeometry.evenPixelSize(width: pointSize.width, height: pointSize.height, scale: scale)
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = options.showsCursor
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(options.framesPerSecond))
        configuration.queueDepth = 6
        configuration.capturesAudio = options.systemAudio
        configuration.excludesCurrentProcessAudio = true
        configuration.captureMicrophone = options.microphone

        let recording = SCRecordingOutputConfiguration()
        recording.outputURL = request.outputURL
        recording.outputFileType = .mov
        recording.videoCodecType = options.quality == .high ? .hevc : .h264

        let delegate = RecordingDelegate()
        delegate.onFailure = { [weak self] error in
            Task { @MainActor in self?.onUnexpectedStop?(error) }
        }
        let stream = SCStream(filter: filter, configuration: configuration, delegate: delegate)
        let output = SCRecordingOutput(configuration: recording, delegate: delegate)
        try stream.addRecordingOutput(output)
        self.stream = stream
        self.output = output
        self.delegate = delegate
        do {
            try await stream.startCapture()
        } catch {
            teardown()
            throw error
        }
    }

    func stop() async throws {
        guard let stream, let output, let delegate else { return }
        delegate.beginStopping()
        // Removing the output makes ScreenCaptureKit finalize the movie, then report it finished.
        let gate = delegate.gate
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(ScreenRecorderEngineFactory.finalizeTimeout))
            gate.signal()
        }
        try? stream.removeRecordingOutput(output)
        await gate.wait()
        watchdog.cancel()
        defer { teardown() }
        try? await stream.stopCapture()
    }

    private func teardown() {
        stream = nil
        output = nil
        delegate = nil
    }
}
